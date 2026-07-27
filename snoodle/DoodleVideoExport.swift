// DoodleVideoExport.swift
// Timelapse video export for Skadoodle.
//
// Video structure:
//   1. Drawing revealed stroke by stroke, stamps fade in — length proportional to content
//   2. 2-second hold on finished doodle
//   3. Outro: dark overlay fades in, branding appears centered (icon · Skadoodle · skadoodle.nyc · date)
//   4. Branding shrinks and slides to a small footer at the bottom, holds there

import AVFoundation
import AVKit
import Combine
import CoreImage
import Metal
import SwiftUI

// MARK: - Content Duration Budget
//
// Shared by VideoTimelineView (live "Pauses + Draw = Total" estimate shown while editing)
// and DoodleTimelapseExporter (the actual export) so the number the user sees before
// exporting always matches what they get — one formula, two call sites, never two
// competing guesses that can drift apart.

/// Result of resolving a user's target content duration (draw reveal + chapter pauses +
/// stamp fades) against what's actually on the timeline.
struct ContentDurationBudget {
    let drawFrames: Int              // frames allocated to the stroke-reveal phase itself
    let pauseFrames: Int             // sum of all chapter-break hold frames
    let stampFrames: Int             // sum of all stamp fade-in frames (fadeSteps × stamp count)
    let resolvedTotalSeconds: Double // the actual total content length this will produce
    let wasBumped: Bool              // true if pauses+stamps alone forced the target higher
    let wasCapped: Bool              // true if there wasn't enough drawn content to fill the target

    /// Draw-phase seconds folded together with stamp fade-in seconds — the "Draw" half of
    /// the two-part breakdown shown to the user (Pauses + Draw = Total). Stamps are real but
    /// negligible individually (0.27s each); showing them as a third bucket would clutter a
    /// number nobody's actually trying to tune separately from the draw reveal.
    var displayDrawSeconds: Double { Double(drawFrames + stampFrames) / 30.0 }
    var pauseSeconds: Double { Double(pauseFrames) / 30.0 }
}

/// fps is fixed at 30 throughout this file (see `fps` in buildVideo) — passed explicitly
/// here rather than hardcoded so the one formula stays honest about what it depends on.
///
/// totalPoints matters because a point-by-point reveal has a real physical ceiling: you
/// can't show fewer than 1 new point per frame, so a sparse doodle (few points) can never
/// be stretched past totalPoints frames of honest reveal, no matter how long a target is
/// requested — there's nothing more granular left to subdivide once every point already
/// has its own frame. Below that ceiling, the draw phase is capped at what's actually
/// achievable and `wasCapped` is set, the same spirit as `wasBumped` but the other direction
/// (too little content, rather than too many pauses).
func computeContentDurationBudget(
    targetSeconds: Double?,
    chapterBreaks: [ChapterBreak],
    stampCount: Int,
    totalPoints: Int,
    fadeStepsPerStamp: Int = 8,
    fps: Int = 30,
    legacyDrawFrames: Int = 300,
    minDrawFrames: Int = 30   // never let the actual reveal collapse below ~1s, even if bumped
) -> ContentDurationBudget {
    let pauseFrames = chapterBreaks.reduce(0) { $0 + max(1, Int($1.holdDuration * Double(fps))) }
    let stampFrames = stampCount * fadeStepsPerStamp

    guard let targetSeconds else {
        // No target set — legacy behavior, fixed ~300-frame draw budget regardless of
        // pauses/stamps. Total is just whatever falls out, same as before this feature existed.
        // Deliberately NOT content-capped here — sparse doodles have always naturally finished
        // faster than 300 frames under the legacy floor-of-3 formula, and that's unchanged.
        let totalFrames = legacyDrawFrames + pauseFrames + stampFrames
        return ContentDurationBudget(
            drawFrames: legacyDrawFrames, pauseFrames: pauseFrames, stampFrames: stampFrames,
            resolvedTotalSeconds: Double(totalFrames) / Double(fps), wasBumped: false, wasCapped: false
        )
    }

    let targetFrames = Int((targetSeconds * Double(fps)).rounded())
    let neededMinimum = pauseFrames + stampFrames + minDrawFrames
    if targetFrames < neededMinimum {
        // Pauses (+ stamps) alone already eat more than what was asked for — auto-bump the
        // target up to fit rather than error out or silently clamp something unexpected.
        return ContentDurationBudget(
            drawFrames: minDrawFrames, pauseFrames: pauseFrames, stampFrames: stampFrames,
            resolvedTotalSeconds: Double(neededMinimum) / Double(fps), wasBumped: true, wasCapped: false
        )
    }

    let requestedDrawFrames = targetFrames - pauseFrames - stampFrames
    // Real ceiling from the content itself: can't reveal slower than 1 point/frame.
    let maxAchievableDrawFrames = max(minDrawFrames, totalPoints)
    if requestedDrawFrames > maxAchievableDrawFrames {
        let actualTotalFrames = maxAchievableDrawFrames + pauseFrames + stampFrames
        return ContentDurationBudget(
            drawFrames: maxAchievableDrawFrames, pauseFrames: pauseFrames, stampFrames: stampFrames,
            resolvedTotalSeconds: Double(actualTotalFrames) / Double(fps), wasBumped: false, wasCapped: true
        )
    }
    return ContentDurationBudget(
        drawFrames: requestedDrawFrames, pauseFrames: pauseFrames, stampFrames: stampFrames,
        resolvedTotalSeconds: targetSeconds, wasBumped: false, wasCapped: false
    )
}

// MARK: - Timelapse Exporter

@MainActor
final class DoodleTimelapseExporter: ObservableObject {
    @Published var isExporting = false
    @Published var progress: Double = 0      // 0.0 → 1.0 while exporting

    private var cancelled = false

    // Metal-backed CIContext shared across all frames — avoids per-frame GPU context setup
    private static let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull()])
        }
        return CIContext(options: [.useSoftwareRenderer: false])
    }()

    func cancel() { cancelled = true }

    func export(
        document: SkadoodleDocument,
        pointSize: CGSize,      // canvas dimensions in points
        pixelSize: CGSize,      // video resolution (points × screen scale)
        date: Date,             // doodle creation date for the outro card
        completion: @escaping (URL?) -> Void
    ) {
        guard !isExporting else { return }
        isExporting = true
        progress = 0
        cancelled = false

        Task { [weak self] in
            guard let self else { return }
            let url = await self.buildVideo(
                document: document,
                pointSize: pointSize,
                pixelSize: pixelSize,
                date: date
            )
            self.progress = url != nil ? 1 : 0
            self.isExporting = false
            completion(url)
        }
    }

    // MARK: - State Model

    private struct TimelapseState {
        var drawingLayers: [DrawingLayer]
        var stamps: [PlacedStamp]
        var layerOrder: [LayerEntry]
    }

    // MARK: - State Builder

    private func buildStates(document: SkadoodleDocument) -> [TimelapseState] {
        let totalPoints = document.drawingLayers.flatMap { $0.lines }.reduce(0) { $0 + $1.points.count }
        let pointsPerFrame = max(3, totalPoints / 300)   // ~300 render steps for drawing
        let fadeSteps = 8

        // ── 1. Flatten all strokes and stamps into a sorted timeline ──────────
        // Stroke timestamps: set at commit time in DrawingEngine (new files).
        // Old files: timestamp == epoch → stable sort preserves layer/insertion order.
        struct StrokeEntry { let line: DrawingLine; let layerId: UUID }
        enum Event {
            case stroke(StrokeEntry)
            case stamp(PlacedStamp)
            case chapter(ChapterBreak)
            case reorder(LayerOrderChange)
            var timestamp: Date {
                switch self {
                case .stroke(let s):   return s.line.timestamp
                case .stamp(let p):    return p.createdAt
                case .chapter(let c):  return c.timestamp
                case .reorder(let r):  return r.timestamp
                }
            }
        }

        var events: [Event] = []
        for layer in document.drawingLayers {
            for line in layer.lines { events.append(.stroke(StrokeEntry(line: line, layerId: layer.id))) }
        }
        for stamp in document.placedStamps { events.append(.stamp(stamp)) }
        for cb in document.chapterBreaks   { events.append(.chapter(cb)) }
        for rc in document.layerOrderChanges { events.append(.reorder(rc)) }
        events.sort { $0.timestamp < $1.timestamp }   // stable: equal timestamps keep insertion order

        // ── 2. Z-order: starts as document.layerOrder, updated by reorder events ──
        var zLayerOrder = document.layerOrder

        // Track accumulated lines per layer and stamps that have finished fading in
        var layerLines: [UUID: [DrawingLine]] = [:]
        var doneStamps: [PlacedStamp] = []

        // Build a renderable snapshot from current accumulated state.
        // overrideLines: substitute for layerLines while drawing a partial stroke.
        // fadingStamp:   in-progress stamp (not yet in doneStamps).
        func makeState(
            overrideLines: [UUID: [DrawingLine]]? = nil,
            fadingStamp: PlacedStamp? = nil
        ) -> TimelapseState {
            let ll = overrideLines ?? layerLines
            let layers: [DrawingLayer] = document.drawingLayers.compactMap { tmpl in
                guard let lines = ll[tmpl.id] else { return nil }
                return DrawingLayer(id: tmpl.id, lines: lines, opacity: tmpl.opacity, createdAt: tmpl.createdAt)
            }
            var stamps = doneStamps
            if let fs = fadingStamp { stamps.append(fs) }
            let activeIds   = Set(ll.keys)
            let doneIds     = Set(doneStamps.map { $0.id })
            let fadingId    = fadingStamp?.id
            let order = zLayerOrder.filter { entry in
                switch entry {
                case .drawing(let id): return activeIds.contains(id)
                case .stamp(let id):   return id == fadingId || doneIds.contains(id)
                }
            }
            return TimelapseState(drawingLayers: layers, stamps: stamps, layerOrder: order)
        }

        // ── 3. Process each event into frames ────────────────────────────────
        var states: [TimelapseState] = []

        for event in events {
            switch event {

            case .stroke(let entry):
                let line = entry.line
                let layerId = entry.layerId
                guard !line.points.isEmpty else {
                    layerLines[layerId, default: []].append(line)
                    continue
                }
                // Reveal this stroke point-by-point (chunked for ~300 total frames)
                var cursor = 0
                while cursor < line.points.count {
                    let end = min(cursor + pointsPerFrame, line.points.count)
                    var partial = line
                    partial.points = Array(line.points[0..<end])
                    partial.widths = Array(line.widths.prefix(end))
                    var tempLines = layerLines
                    tempLines[layerId, default: []].append(partial)
                    states.append(makeState(overrideLines: tempLines))
                    cursor = end
                }
                layerLines[layerId, default: []].append(line)

            case .stamp(let stamp):
                // Fade stamp in over fadeSteps frames
                for step in 1...fadeSteps {
                    var faded = stamp
                    faded.opacity = (Double(step) / Double(fadeSteps)) * stamp.opacity
                    states.append(makeState(fadingStamp: faded))
                }
                doneStamps.append(stamp)

            case .chapter(let cb):
                // Hold on current frame for the chapter break duration
                let holdFrameCount = max(1, Int(cb.holdDuration * 30))
                let holdState = makeState()
                for _ in 0..<holdFrameCount { states.append(holdState) }

            case .reorder(let rc):
                // User reordered layers — update z-order and emit one frame showing the new arrangement
                zLayerOrder = rc.layerOrder
                states.append(makeState())
            }
        }

        return states
    }

    // MARK: - Smoothstep (ease in-out)

    private func smoothstep(_ t: Double) -> Double {
        let c = max(0, min(1, t))
        return c * c * (3 - 2 * c)
    }

    // MARK: - Video Builder

    private func buildVideo(
        document: SkadoodleDocument,
        pointSize: CGSize,
        pixelSize: CGSize,
        date: Date
    ) async -> URL? {

        // Yield immediately so SwiftUI can render isExporting=true before we start blocking work
        await Task.yield()

        // ── Build sorted event list (same logic as buildStates) ──────────────
        let totalPoints = document.drawingLayers.flatMap { $0.lines }.reduce(0) { $0 + $1.points.count }
        let fadeSteps = 8
        // Resolve the draw-phase frame budget from the user's target content duration (if
        // set) minus chapter-break pauses and stamp fades — see computeContentDurationBudget
        // above. nil target → legacy fixed ~300-frame budget, unchanged from before.
        let durationBudget = computeContentDurationBudget(
            targetSeconds: document.targetContentDurationSeconds,
            chapterBreaks: document.chapterBreaks,
            stampCount: document.placedStamps.count,
            totalPoints: totalPoints,
            fadeStepsPerStamp: fadeSteps
        )
        // Floor of 3 is the legacy convention (never reveal slower than 3 pts/frame) — keeps
        // nil-target behavior byte-for-byte unchanged.
        let pointsPerFrame = max(3, totalPoints / max(1, durationBudget.drawFrames))

        // Target-driven mode needs exact frame-count precision (the whole point is landing on
        // a chosen duration), which plain integer pointsPerFrame can't deliver: flooring the
        // rate to an Int, then chunking each stroke independently by that fixed Int step,
        // systematically OVERSHOOTS the target — every stroke's last partial chunk rounds up
        // to complete that stroke, and that per-stroke rounding waste compounds across however
        // many strokes exist. Worse the smaller pointsPerFrame gets (i.e. worse at longer
        // targets or sparser content) — exactly the "20s → 29s, 60s → 1:43" pattern reported.
        // Fixed with a shared fractional accumulator (the standard error-diffusion / Bresenham
        // technique) that carries the lost remainder forward across every stroke boundary,
        // so the aggregate frame count across the WHOLE reveal converges to the true target
        // instead of drifting. Legacy/nil-target mode is untouched — it never promised exact
        // timing (always documented as "approximately 300 render steps"), so it keeps the
        // original simple Int-step chunking exactly as before this fix.
        let hasTarget = document.targetContentDurationSeconds != nil
        let pointsPerFrameF = Double(totalPoints) / Double(max(1, durationBudget.drawFrames))
        var pointsPerFrameCarry: Double = 0
        func nextChunkEnd(_ cursor: Int, _ total: Int) -> Int {
            guard hasTarget else { return min(cursor + pointsPerFrame, total) }
            pointsPerFrameCarry += pointsPerFrameF
            let step = max(1, Int(pointsPerFrameCarry.rounded(.down)))
            let end = min(cursor + step, total)
            // Decrement the carry by what was ACTUALLY consumed (end - cursor), not the raw
            // `step` — when a stroke's last chunk is short (step would overshoot the stroke's
            // own remaining points, so `end` gets clamped below cursor+step), charging the
            // full `step` overspends the ledger for points that were never really consumed.
            // That overspend is lost forever (never refunded to a later stroke), so the carry
            // depletes faster than real progress warrants, and MORE calls than intended end up
            // being needed to reveal totalPoints — the exact residual overshoot Eddie caught
            // (10s target → 22s actual, 90s → 1:40): smaller than the original bug, but same
            // root shape, worse at small targets where pointsPerFrameF (and therefore step) is
            // large, since a clamped tail wastes more carry per occurrence at a higher rate.
            pointsPerFrameCarry -= Double(end - cursor)
            return end
        }

        struct StrokeEntry { let line: DrawingLine; let layerId: UUID }
        enum Event {
            case stroke(StrokeEntry)
            case stamp(PlacedStamp)
            case chapter(ChapterBreak)
            case reorder(LayerOrderChange)
            var timestamp: Date {
                switch self {
                case .stroke(let s):   return s.line.timestamp
                case .stamp(let p):    return p.createdAt
                case .chapter(let c):  return c.timestamp
                case .reorder(let r):  return r.timestamp
                }
            }
        }

        var events: [Event] = []
        for layer in document.drawingLayers {
            for line in layer.lines { events.append(.stroke(StrokeEntry(line: line, layerId: layer.id))) }
        }
        for stamp in document.placedStamps { events.append(.stamp(stamp)) }
        for cb in document.chapterBreaks   { events.append(.chapter(cb)) }
        for rc in document.layerOrderChanges { events.append(.reorder(rc)) }
        events.sort { $0.timestamp < $1.timestamp }

        // ── Estimate content frame count for progress tracking ───────────────
        // (exact count may differ slightly; only used for progress denominator)
        var estimatedContentFrames = 0
        for event in events {
            switch event {
            case .stroke(let entry):
                guard !entry.line.points.isEmpty else { continue }
                estimatedContentFrames += max(1, Int(ceil(Double(entry.line.points.count) / Double(pointsPerFrame))))
            case .stamp:
                estimatedContentFrames += fadeSteps
            case .chapter(let cb):
                estimatedContentFrames += max(1, Int(cb.holdDuration * 30))
            case .reorder:
                estimatedContentFrames += 1   // one frame to show the new arrangement
            }
        }
        guard estimatedContentFrames > 0 else { return nil }

        // Frame counts
        let holdFrames      = 60    // 2s hold on finished doodle
        let dissolveFrames  = 24    // 0.8s fade in dark overlay + branding
        let brandHoldFrames = 45    // 1.5s branding at full size
        let shrinkFrames    = 36    // 1.2s branding shrinks to footer
        let footerFrames    = 30    // 1s footer hold
        let outroFrames     = dissolveFrames + brandHoldFrames + shrinkFrames + footerFrames
        let totalFrames     = estimatedContentFrames + holdFrames + outroFrames

        // ── Canvas / bg ──────────────────────────────────────────────────────
        let canvasUIColor: UIColor = {
            if let rgba = document.canvasColorRGBA {
                return UIColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
            }
            let fb: [UIColor] = [.white, .black, UIColor(white: 0.95, alpha: 1)]
            return fb[min(document.canvasColorIndex, fb.count - 1)]
        }()
        // Video frames are opaque MP4 — a semi-transparent canvas color would composite
        // over the black CVPixelBuffer default, making the canvas appear dark/black.
        // Pre-composite over white once here to match the live canvas appearance
        // (canvas color painted over the white app background).
        let opaqueCanvasColor: UIColor = {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            canvasUIColor.getRed(&r, green: &g, blue: &b, alpha: &a)
            guard a < 1.0 else { return canvasUIColor }
            return UIColor(red: a*r + (1-a), green: a*g + (1-a), blue: a*b + (1-a), alpha: 1.0)
        }()
        let bgImage  = document.backgroundImageData.flatMap { UIImage(data: $0) }
        let bgOffset = CGSize(width: document.backgroundOffsetX, height: document.backgroundOffsetY)

        // ── AVAssetWriter ────────────────────────────────────────────────────
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("skadoodle_timelapse_\(UUID().uuidString).mp4")
        guard let writer = try? AVAssetWriter(outputURL: tempURL, fileType: .mp4) else { return nil }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(pixelSize.width),
            AVVideoHeightKey: Int(pixelSize.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000],
            // Tag the encoded stream as sRGB so the H.264 encoder doesn't apply a
            // blind RGB→YCbCr conversion that shifts colors lighter than the source.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let bufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(pixelSize.width),
            kCVPixelBufferHeightKey as String: Int(pixelSize.height),
            // Match the sRGB color space tag on the video stream so the encoder
            // treats source pixels as sRGB (not untagged, which gets treated as BT.601).
            kCVImageBufferColorPrimariesKey as String: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey as String: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey as String: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: bufferAttrs
        )
        guard writer.canAdd(writerInput) else { return nil }
        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let pool = adaptor.pixelBufferPool   // reuse pre-allocated buffers; nil-safe fallback in pixelBuffer()
        let fps: Int32 = 30

        func append(_ buffer: CVPixelBuffer, at frame: Int) async {
            while !writerInput.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
        }

        // ── Image format for opaque compositing ──────────────────────────────
        let imgFormat = UIGraphicsImageRendererFormat.preferred()
        imgFormat.scale = currentScreenScale()
        imgFormat.opaque = true

        // ── Initialize runningComposite: blank canvas + background ───────────
        var runningComposite = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { ctx in
            opaqueCanvasColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: pointSize))
            if let bgImg = bgImage {
                let effectiveImg = applyBgEffectsForExport(
                    to: bgImg,
                    bgOpacity: document.bgOpacity,
                    bgBlur: document.bgBlur,
                    bgBrightness: document.bgBrightness,
                    bgSaturation: document.bgSaturation
                )
                // Cover-scale to match live canvas and gallery render (renderCanvasWithStamps).
                let imgW = effectiveImg.size.width, imgH = effectiveImg.size.height
                if imgW > 0 && imgH > 0 {
                    let scale = max(pointSize.width / imgW, pointSize.height / imgH)
                    let drawW = imgW * scale, drawH = imgH * scale
                    let x = (pointSize.width - drawW) / 2 + bgOffset.width
                    let y = (pointSize.height - drawH) / 2 + bgOffset.height
                    effectiveImg.draw(in: CGRect(x: x, y: y, width: drawW, height: drawH))
                }
            }
        }

        // ── Z-order: starts as document.layerOrder, updated by reorder events ──
        var zLayerOrder = document.layerOrder

        // Accumulated drawing state
        var layerLines: [UUID: [DrawingLine]] = [:]
        var doneStamps: [PlacedStamp] = []

        // bgBaseImage: the canvas + processed background with no drawing or stamps.
        // runningComposite at this point is exactly that (initialized above).
        // Used as the "paint" for eraser delta frames — reveals background in stroked area.
        let bgBaseImage = runningComposite

        // Transparent-background format for eraser deltas
        let eraserDeltaFormat = UIGraphicsImageRendererFormat.preferred()
        eraserDeltaFormat.scale = currentScreenScale()
        eraserDeltaFormat.opaque = false

        // Full re-render of accumulated state in current zLayerOrder.
        // overrideLines: substitute layerLines for partial-stroke animation in the fallback path.
        // Called for reorder events and for strokes on non-topmost layers.
        func rebuildComposite(overrideLines: [UUID: [DrawingLine]]? = nil) -> UIImage {
            let ll = overrideLines ?? layerLines
            let layers: [DrawingLayer] = document.drawingLayers.compactMap { tmpl in
                guard let lines = ll[tmpl.id] else { return nil }
                return DrawingLayer(id: tmpl.id, lines: lines, opacity: tmpl.opacity, createdAt: tmpl.createdAt)
            }
            let activeIds = Set(ll.keys)
            let doneIds   = Set(doneStamps.map { $0.id })
            let order = zLayerOrder.filter { entry in
                switch entry {
                case .drawing(let id): return activeIds.contains(id)
                case .stamp(let id):   return doneIds.contains(id)
                }
            }
            return renderCanvasWithStamps(
                drawingLayers: layers,
                stamps: doneStamps,
                layerOrder: order,
                size: pointSize,
                canvasColor: opaqueCanvasColor,
                backgroundImage: bgImage,
                backgroundOffset: bgOffset,
                bgOpacity: document.bgOpacity,
                bgBlur: document.bgBlur,
                bgBrightness: document.bgBrightness,
                bgSaturation: document.bgSaturation
            )
        }

        // Returns true if there is any already-drawn content (layer or stamp) above layerId
        // in document.layerOrder — the one true FINAL arrangement, not the mutable
        // zLayerOrder. Same root cause/fix as the .stamp case's hasContentAboveInFinalOrder
        // further down: zLayerOrder only updates when a .reorder event actually fires, seeded
        // from whichever historical LayerOrderChange snapshot was most recently replayed — a
        // layer created/placed between two reorders (e.g. a new drawing layer started right
        // after a stamp was placed) frequently isn't listed in zLayerOrder yet at the moment
        // its own strokes are drawn, so checking against it can silently drop already-placed
        // content (like that stamp) out of the below/above split entirely — it vanishes from
        // the video until a later reorder event happens to rebuild things correctly. Confirmed
        // via a real report: a stamp placed right before a fresh stroke disappeared the moment
        // drawing began, then reappeared once an actual Layers-panel reorder fired later.
        // document.layerOrder is stable and never changes mid-export, so cross-referencing it
        // against what's already been drawn (layerLines/doneStamps) is correct regardless of
        // which historical reorder snapshot zLayerOrder happens to be sitting on right now.
        func hasContentAbove(layerId: UUID) -> Bool {
            guard let layerIdx = document.layerOrder.firstIndex(where: { $0.id == layerId }) else { return false }
            let doneIds = Set(doneStamps.map { $0.id })
            for entry in document.layerOrder[(layerIdx + 1)...] {
                switch entry {
                case .drawing(let id): if layerLines[id] != nil { return true }
                case .stamp(let id):   if doneIds.contains(id)  { return true }
                }
            }
            return false
        }

        // ── Phase 1: Content ─────────────────────────────────────────────────

        var frameIndex = 0
        var holdBuffer: CVPixelBuffer? = nil

        for event in events {
            if cancelled { writer.cancelWriting(); try? FileManager.default.removeItem(at: tempURL); return nil }

            switch event {

            case .stroke(let entry):
                let line = entry.line
                let layerId = entry.layerId

                guard !line.points.isEmpty else {
                    // Zero-length stroke: accumulate without emitting a frame
                    layerLines[layerId, default: []].append(line)
                    continue
                }

                let needsFull = hasContentAbove(layerId: layerId)

                if needsFull {
                    // Optimized z-order–correct path — O(all_layers) setup, O(1) per chunk:
                    //
                    // 1. Pre-render belowComp (opaque) and aboveComp (transparent) once per stroke.
                    // 2. Pre-render prevLayerImg (all accumulated strokes for this layer) once per stroke.
                    // 3. Per chunk:
                    //    • Regular stroke: composite belowComp + prevLayerImg + partialDelta + aboveComp
                    //    • Eraser: punch the partial eraser path as a .destinationOut mask into
                    //      prevLayerImg → holeyImg; composite belowComp + holeyImg + aboveComp.
                    //      Holes in holeyImg are transparent → belowComp shows through (correct reveal).

                    // Split against document.layerOrder (stable, final), not zLayerOrder —
                    // same reasoning as hasContentAbove above.
                    guard let layerIdxInOrder = document.layerOrder.firstIndex(where: { $0.id == layerId }),
                          let layerTmpl = document.drawingLayers.first(where: { $0.id == layerId }) else {
                        layerLines[layerId, default: []].append(line); continue
                    }

                    let belowEntries = Array(document.layerOrder[0..<layerIdxInOrder])
                    let aboveEntries = Array(document.layerOrder[(layerIdxInOrder + 1)...])
                    let doneIds = Set(doneStamps.map { $0.id })

                    func splitLayers(_ entries: [LayerEntry]) -> [DrawingLayer] {
                        entries.compactMap { e -> DrawingLayer? in
                            guard case .drawing(let id) = e,
                                  let lines = layerLines[id],
                                  let tmpl  = document.drawingLayers.first(where: { $0.id == id })
                            else { return nil }
                            return DrawingLayer(id: id, lines: lines, opacity: tmpl.opacity, createdAt: tmpl.createdAt)
                        }
                    }
                    func splitStamps(_ entries: [LayerEntry]) -> [PlacedStamp] {
                        doneStamps.filter { s in entries.contains(where: { $0.id == s.id }) }
                    }
                    func splitOrder(_ entries: [LayerEntry]) -> [LayerEntry] {
                        entries.filter { e in
                            switch e {
                            case .drawing(let id): return layerLines[id] != nil
                            case .stamp(let id):   return doneIds.contains(id)
                            }
                        }
                    }

                    // Below: opaque — canvas + bg + all content below this layer
                    let belowComp = renderCanvasWithStamps(
                        drawingLayers: splitLayers(belowEntries), stamps: splitStamps(belowEntries),
                        layerOrder: splitOrder(belowEntries), size: pointSize,
                        canvasColor: opaqueCanvasColor, backgroundImage: bgImage,
                        backgroundOffset: bgOffset,
                        bgOpacity: document.bgOpacity, bgBlur: document.bgBlur,
                        bgBrightness: document.bgBrightness, bgSaturation: document.bgSaturation
                    )
                    // Above: transparent — all content above this layer
                    let aboveComp = renderCanvasWithStamps(
                        drawingLayers: splitLayers(aboveEntries), stamps: splitStamps(aboveEntries),
                        layerOrder: splitOrder(aboveEntries), size: pointSize,
                        canvasColor: .clear, backgroundImage: nil, backgroundOffset: .zero,
                        bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                    )

                    // prevLayerImg: all previously accumulated strokes in this layer, transparent bg.
                    // Pre-rendered once — per chunk only adds the small delta on top.
                    let prevLines = layerLines[layerId, default: []]
                    let prevLayerImg: UIImage = {
                        guard !prevLines.isEmpty else {
                            return UIGraphicsImageRenderer(size: pointSize, format: eraserDeltaFormat).image { _ in }
                        }
                        let prevLayer = DrawingLayer(id: layerId, lines: prevLines,
                                                     opacity: layerTmpl.opacity, createdAt: layerTmpl.createdAt)
                        return renderCanvasWithStamps(
                            drawingLayers: [prevLayer], stamps: [], layerOrder: [.drawing(layerId)],
                            size: pointSize, canvasColor: .clear, backgroundImage: nil,
                            backgroundOffset: .zero,
                            bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                        )
                    }()

                    let eraserWidth = line.lineWidth
                    var cursor = 0
                    while cursor < line.points.count {
                        let end = nextChunkEnd(cursor, line.points.count)

                        let composited: UIImage
                        if line.isEraser {
                            // Build an opaque mask for the partial eraser path (points[0..<end]).
                            // .destinationOut will punch transparent holes into prevLayerImg at the
                            // eraser shape — holes then show belowComp when composited below.
                            let partialPts = Array(line.points[0..<end])
                            let eraserMask = UIGraphicsImageRenderer(size: pointSize, format: eraserDeltaFormat).image { ctx in
                                let cgCtx = ctx.cgContext
                                UIColor.black.setFill()
                                if partialPts.count == 1 {
                                    let pt = partialPts[0]; let r = eraserWidth / 2
                                    cgCtx.addEllipse(in: CGRect(x: pt.x - r, y: pt.y - r,
                                                                 width: eraserWidth, height: eraserWidth))
                                    cgCtx.fillPath()
                                } else {
                                    cgCtx.move(to: partialPts[0])
                                    for pt in partialPts.dropFirst() { cgCtx.addLine(to: pt) }
                                    cgCtx.setLineWidth(eraserWidth)
                                    cgCtx.setLineCap(.round)
                                    cgCtx.setLineJoin(.round)
                                    cgCtx.replacePathWithStrokedPath()
                                    cgCtx.fillPath()
                                }
                            }
                            let holeyImg = UIGraphicsImageRenderer(size: pointSize, format: eraserDeltaFormat).image { _ in
                                prevLayerImg.draw(at: .zero)
                                eraserMask.draw(at: .zero, blendMode: .destinationOut, alpha: 1.0)
                            }
                            composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                                belowComp.draw(at: .zero)
                                holeyImg.draw(at: .zero)
                                aboveComp.draw(at: .zero)
                            }
                        } else {
                            // Render only the growing partial stroke on transparent bg — O(1).
                            var partial = line
                            partial.points = Array(line.points[0..<end])
                            partial.widths = Array(line.widths.prefix(end))
                            let partialLayer = DrawingLayer(id: layerId, lines: [partial],
                                                            opacity: layerTmpl.opacity, createdAt: layerTmpl.createdAt)
                            let partialDelta = renderCanvasWithStamps(
                                drawingLayers: [partialLayer], stamps: [], layerOrder: [.drawing(layerId)],
                                size: pointSize, canvasColor: .clear, backgroundImage: nil,
                                backgroundOffset: .zero,
                                bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                            )
                            composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                                belowComp.draw(at: .zero)
                                prevLayerImg.draw(at: .zero)
                                partialDelta.draw(at: .zero)
                                aboveComp.draw(at: .zero)
                            }
                        }

                        runningComposite = composited
                        guard let buf = pixelBuffer(from: composited, pixelSize: pixelSize, pool: pool) else {
                            cursor = end; continue
                        }
                        holdBuffer = buf
                        await append(buf, at: frameIndex)
                        frameIndex += 1
                        cursor = end

                        if frameIndex % 50 == 0 {
                            progress = Double(frameIndex) / Double(totalFrames)
                            await Task.yield()
                        }
                    }
                    layerLines[layerId, default: []].append(line)

                } else if line.isEraser {
                    // Fast incremental eraser delta: O(1) per chunk.
                    // Clips stroke path, paints bgBaseImage pixels inside → composites onto runningComposite.
                    let eraserWidth = line.lineWidth
                    var cursor = 0
                    while cursor < line.points.count {
                        let end = nextChunkEnd(cursor, line.points.count)
                        let segStart = cursor == 0 ? 0 : cursor - 1
                        let segPoints = Array(line.points[segStart..<end])

                        let eraserDelta = UIGraphicsImageRenderer(size: pointSize, format: eraserDeltaFormat).image { ctx in
                            guard !segPoints.isEmpty else { return }
                            let cgCtx = ctx.cgContext
                            cgCtx.saveGState()
                            if segPoints.count == 1 {
                                let pt = segPoints[0]
                                let r = eraserWidth / 2
                                cgCtx.addEllipse(in: CGRect(x: pt.x - r, y: pt.y - r,
                                                             width: eraserWidth, height: eraserWidth))
                                cgCtx.clip()
                            } else {
                                cgCtx.move(to: segPoints[0])
                                for pt in segPoints.dropFirst() { cgCtx.addLine(to: pt) }
                                cgCtx.setLineWidth(eraserWidth)
                                cgCtx.setLineCap(.round)
                                cgCtx.setLineJoin(.round)
                                cgCtx.replacePathWithStrokedPath()
                                cgCtx.clip()
                            }
                            bgBaseImage.draw(at: .zero)
                            cgCtx.restoreGState()
                        }
                        let composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                            runningComposite.draw(at: .zero)
                            eraserDelta.draw(at: .zero)
                        }
                        runningComposite = composited
                        guard let buf = pixelBuffer(from: composited, pixelSize: pixelSize, pool: pool) else {
                            cursor = end; continue
                        }
                        holdBuffer = buf
                        await append(buf, at: frameIndex)
                        frameIndex += 1
                        cursor = end

                        if frameIndex % 50 == 0 {
                            progress = Double(frameIndex) / Double(totalFrames)
                            await Task.yield()
                        }
                    }
                    layerLines[layerId, default: []].append(line)

                } else {
                    // Fast incremental stroke delta: render only this partial stroke, composite on top.
                    let layerOpacity   = document.drawingLayers.first(where: { $0.id == layerId })?.opacity   ?? 1.0
                    let layerCreatedAt = document.drawingLayers.first(where: { $0.id == layerId })?.createdAt ?? Date()
                    // Fixed base for this stroke's whole reveal — captured once, before any chunks are
                    // drawn. Each chunk's deltaImg re-renders the FULL stroke-so-far (points[0..<end]),
                    // already correctly opacity'd via `deltaLayer`. Compositing that against a base that
                    // keeps mutating (the old `runningComposite.draw` below) would re-stack the same
                    // opacity-blended pixels on top of themselves every chunk, converging toward full
                    // opacity for any layer with opacity < 1 — exactly the "opacity ignored for drawing
                    // layers" bug (stamps don't hit this since they're a single one-shot composite).
                    // Compositing against this fixed snapshot instead means each frame replaces the
                    // stroke-so-far exactly once, matching the already-correct `needsFull` branch above.
                    let baseBeforeStroke = runningComposite
                    var cursor = 0
                    while cursor < line.points.count {
                        let end = nextChunkEnd(cursor, line.points.count)
                        var partial = line
                        partial.points = Array(line.points[0..<end])
                        partial.widths = Array(line.widths.prefix(end))

                        let deltaLayer = DrawingLayer(id: layerId, lines: [partial],
                                                      opacity: layerOpacity, createdAt: layerCreatedAt)
                        let deltaImg = renderCanvasWithStamps(
                            drawingLayers: [deltaLayer], stamps: [],
                            layerOrder: [.drawing(layerId)],
                            size: pointSize, canvasColor: UIColor.clear,
                            backgroundImage: nil, backgroundOffset: .zero,
                            bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                        )
                        let composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                            baseBeforeStroke.draw(at: .zero)
                            deltaImg.draw(at: .zero)
                        }
                        runningComposite = composited
                        guard let buf = pixelBuffer(from: composited, pixelSize: pixelSize, pool: pool) else {
                            cursor = end; continue
                        }
                        holdBuffer = buf
                        await append(buf, at: frameIndex)
                        frameIndex += 1
                        cursor = end

                        if frameIndex % 50 == 0 {
                            progress = Double(frameIndex) / Double(totalFrames)
                            await Task.yield()
                        }
                    }
                    layerLines[layerId, default: []].append(line)
                }

            case .stamp(let stamp):
                // Pre-render stamp at its authored opacity on a transparent background — O(1)
                let stampDelta = renderCanvasWithStamps(
                    drawingLayers: [],
                    stamps: [stamp],
                    layerOrder: [.stamp(stamp.id)],
                    size: pointSize,
                    canvasColor: UIColor.clear,
                    backgroundImage: nil,
                    backgroundOffset: .zero,
                    bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                )

                // Fast path (the overwhelmingly common case — a newly placed stamp is
                // topmost, nothing already-visible sits above it): fade straight onto
                // runningComposite, exactly as before this fix.
                //
                // Slow path (the stamp is destined to sit BEHIND already-visible
                // content): the fast path is wrong here — it just paints on top of
                // whatever's already composited regardless of the stamp's real
                // position. Same below/above split technique the .stroke case above
                // already uses for strokes on a non-topmost layer: render everything
                // below the stamp's position (opaque) and everything above it
                // (transparent) once, then sandwich the fading stamp between them.
                //
                // Deliberately checked against document.layerOrder (the one true FINAL
                // arrangement) instead of the mutable zLayerOrder used elsewhere in this
                // function. Confirmed via diagnostic logging during development: zLayerOrder
                // only updates when a .reorder event actually fires, and it's initialized
                // from whichever historical LayerOrderChange snapshot was recorded — most
                // stamps get created BETWEEN two reorder events (or before the one that
                // finally repositions everything), so at the moment they're placed,
                // zLayerOrder frequently doesn't list them at all yet, and hasContentAbove
                // falls back to the fast path almost every time even when the stamp's real
                // destination clearly already has content drawn above it. document.layerOrder
                // is stable and never changes mid-export, so cross-referencing it against
                // what's already been drawn (layerLines/doneStamps) correctly answers "will
                // there be already-drawn content above this stamp" regardless of which
                // historical reorder snapshot zLayerOrder happens to be sitting on right now.
                func hasContentAboveInFinalOrder(id: UUID) -> Bool {
                    guard let idx = document.layerOrder.firstIndex(where: { $0.id == id }) else { return false }
                    let doneIds = Set(doneStamps.map { $0.id })
                    for entry in document.layerOrder[(idx + 1)...] {
                        switch entry {
                        case .drawing(let did): if layerLines[did] != nil { return true }
                        case .stamp(let sid):   if doneIds.contains(sid)  { return true }
                        }
                    }
                    return false
                }
                let stampNeedsFull = hasContentAboveInFinalOrder(id: stamp.id)

                var belowComp: UIImage? = nil
                var aboveComp: UIImage? = nil
                if stampNeedsFull, let stampIdx = document.layerOrder.firstIndex(where: { $0.id == stamp.id }) {
                    let belowEntries = Array(document.layerOrder[0..<stampIdx])
                    let aboveEntries = Array(document.layerOrder[(stampIdx + 1)...])
                    let doneIds = Set(doneStamps.map { $0.id })
                    func splitLayers(_ entries: [LayerEntry]) -> [DrawingLayer] {
                        entries.compactMap { e -> DrawingLayer? in
                            guard case .drawing(let id) = e,
                                  let lines = layerLines[id],
                                  let tmpl  = document.drawingLayers.first(where: { $0.id == id })
                            else { return nil }
                            return DrawingLayer(id: id, lines: lines, opacity: tmpl.opacity, createdAt: tmpl.createdAt)
                        }
                    }
                    func splitStamps(_ entries: [LayerEntry]) -> [PlacedStamp] {
                        doneStamps.filter { s in entries.contains(where: { $0.id == s.id }) }
                    }
                    func splitOrder(_ entries: [LayerEntry]) -> [LayerEntry] {
                        entries.filter { e in
                            switch e {
                            case .drawing(let id): return layerLines[id] != nil
                            case .stamp(let id):   return doneIds.contains(id)
                            }
                        }
                    }
                    belowComp = renderCanvasWithStamps(
                        drawingLayers: splitLayers(belowEntries), stamps: splitStamps(belowEntries),
                        layerOrder: splitOrder(belowEntries), size: pointSize,
                        canvasColor: opaqueCanvasColor, backgroundImage: bgImage, backgroundOffset: bgOffset,
                        bgOpacity: document.bgOpacity, bgBlur: document.bgBlur,
                        bgBrightness: document.bgBrightness, bgSaturation: document.bgSaturation
                    )
                    aboveComp = renderCanvasWithStamps(
                        drawingLayers: splitLayers(aboveEntries), stamps: splitStamps(aboveEntries),
                        layerOrder: splitOrder(aboveEntries), size: pointSize,
                        canvasColor: .clear, backgroundImage: nil, backgroundOffset: .zero,
                        bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0
                    )
                }

                // Fade in over fadeSteps frames by compositing at increasing alpha
                for step in 1...fadeSteps {
                    if cancelled { break }
                    let stepAlpha = CGFloat(step) / CGFloat(fadeSteps)
                    let composited: UIImage
                    if let belowComp, let aboveComp {
                        composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                            belowComp.draw(at: .zero)
                            stampDelta.draw(at: .zero, blendMode: .normal, alpha: stepAlpha)
                            aboveComp.draw(at: .zero)
                        }
                    } else {
                        composited = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                            runningComposite.draw(at: .zero)
                            stampDelta.draw(at: .zero, blendMode: .normal, alpha: stepAlpha)
                        }
                    }
                    guard let buf = pixelBuffer(from: composited, pixelSize: pixelSize, pool: pool) else { continue }
                    holdBuffer = buf
                    await append(buf, at: frameIndex)
                    frameIndex += 1
                }

                // Bake the stamp into runningComposite so it's correct going forward, not
                // just during the fade animation. Fast path: paint on top, same as before.
                // Slow path: composite from the SAME belowComp/aboveComp already built above
                // (both derived from document.layerOrder) — deliberately NOT rebuildComposite(),
                // which relies on the mutable zLayerOrder. That would be wrong here for the
                // same reason explained above: zLayerOrder frequently doesn't list this stamp
                // yet at this point in the timeline, so filtering through it would silently
                // drop the stamp out of the composite entirely rather than just mis-position
                // it — a worse bug (the stamp vanishing until a later reorder event happens to
                // reintroduce it) than the one this fix exists to solve.
                if stampNeedsFull, let belowComp, let aboveComp {
                    doneStamps.append(stamp)
                    runningComposite = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                        belowComp.draw(at: .zero)
                        stampDelta.draw(at: .zero, blendMode: .normal, alpha: 1.0)
                        aboveComp.draw(at: .zero)
                    }
                } else {
                    runningComposite = UIGraphicsImageRenderer(size: pointSize, format: imgFormat).image { _ in
                        runningComposite.draw(at: .zero)
                        stampDelta.draw(at: .zero, blendMode: .normal, alpha: 1.0)
                    }
                    doneStamps.append(stamp)
                }

            case .chapter(let cb):
                // Hold on current composite for the chapter break duration — reuse same pixel buffer
                let holdFrameCount = max(1, Int(cb.holdDuration * 30))
                guard let buf = pixelBuffer(from: runningComposite, pixelSize: pixelSize, pool: pool) else { continue }
                holdBuffer = buf
                for _ in 0..<holdFrameCount {
                    if cancelled { break }
                    await append(buf, at: frameIndex)
                    frameIndex += 1
                }

            case .reorder(let rc):
                // User reordered layers — update z-order and rebuild the composite so all
                // subsequent frames render content in the new arrangement.
                zLayerOrder = rc.layerOrder
                runningComposite = rebuildComposite()
                guard let buf = pixelBuffer(from: runningComposite, pixelSize: pixelSize, pool: pool) else { continue }
                holdBuffer = buf
                await append(buf, at: frameIndex)
                frameIndex += 1
            }

            // Yield for stamps/chapter/reorder events (strokes yield inside their own loop above)
            if frameIndex % 50 == 0 {
                progress = Double(frameIndex) / Double(totalFrames)
                await Task.yield()
            }
        }

        let contentFrames = frameIndex

        guard contentFrames > 0 else {
            writerInput.markAsFinished()
            await writer.finishWriting()
            return nil
        }

        // ── Phase 2: Hold ────────────────────────────────────────────────────

        if let holdBuf = holdBuffer {
            for h in 0..<holdFrames {
                if cancelled { break }
                await append(holdBuf, at: frameIndex + h)
                if h % 60 == 0 {
                    progress = Double(frameIndex + h) / Double(totalFrames)
                    await Task.yield()
                }
            }
        }
        frameIndex += holdFrames

        // ── Phase 3: Outro ───────────────────────────────────────────────────

        // runningComposite IS the final doodle — use it directly as the outro base image
        let baseImage = runningComposite

        // Footer target: centered horizontally, near the bottom
        let footerY = pointSize.height * 0.42    // offset from center to place near bottom

        for o in 0..<outroFrames {
            if cancelled { break }

            let absFrame = frameIndex + o

            let (darkAlpha, cardScale, cardY): (Double, CGFloat, CGFloat) = {
                if o < dissolveFrames {
                    // Fade in dark overlay and branding
                    let t = smoothstep(Double(o) / Double(dissolveFrames))
                    return (t, 1.0, 0)
                } else if o < dissolveFrames + brandHoldFrames {
                    // Full-size branding, centered
                    return (1.0, 1.0, 0)
                } else if o < dissolveFrames + brandHoldFrames + shrinkFrames {
                    // Shrink + slide to footer
                    let t = smoothstep(Double(o - dissolveFrames - brandHoldFrames) / Double(shrinkFrames))
                    let scale = CGFloat(1.0 - 0.72 * t)        // 1.0 → 0.28
                    let yOff  = CGFloat(t) * footerY
                    return (1.0, scale, yOff)
                } else {
                    // Footer hold: zoom up slightly after landing (pop effect)
                    let zoomFrames = 15
                    let localF = o - (dissolveFrames + brandHoldFrames + shrinkFrames)
                    if localF < zoomFrames {
                        let t = smoothstep(Double(localF) / Double(zoomFrames))
                        let scale = CGFloat(0.28 + 0.16 * t)    // 0.28 → 0.44
                        return (1.0, scale, footerY)
                    } else {
                        return (1.0, 0.44, footerY)
                    }
                }
            }()

            let view = OutroFrameView(
                baseImage: baseImage,
                darkAlpha: darkAlpha,
                cardScale: cardScale,
                cardYOffset: cardY,
                date: date,
                size: pointSize
            )
            .frame(width: pointSize.width, height: pointSize.height)
            .clipped()

            let renderer = ImageRenderer(content: view)
            renderer.scale = currentScreenScale()
            renderer.proposedSize = ProposedViewSize(width: pointSize.width, height: pointSize.height)

            guard let img = renderer.uiImage,
                  let buf = pixelBuffer(from: img, pixelSize: pixelSize, pool: pool) else { continue }

            await append(buf, at: absFrame)
            if o % 100 == 0 {
                progress = Double(absFrame) / Double(totalFrames)
                await Task.yield()
            }
        }

        // ── Finalize ─────────────────────────────────────────────────────────

        writerInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { return nil }
        return tempURL
    }

    // MARK: - Pixel Buffer

    private func pixelBuffer(from image: UIImage, pixelSize: CGSize, pool: CVPixelBufferPool? = nil) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { return nil }
        } else {
            let attrs: [CFString: Any] = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            ]
            guard CVPixelBufferCreate(
                kCFAllocatorDefault,
                Int(pixelSize.width), Int(pixelSize.height),
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &buffer
            ) == kCVReturnSuccess, let buffer else { return nil }
        }

        guard let buffer else { return nil }
        guard let cgImage = image.cgImage else { return nil }

        let ci = CIImage(cgImage: cgImage)
        Self.ciContext.render(ci, to: buffer, bounds: CGRect(origin: .zero, size: pixelSize),
                              colorSpace: cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB())
        return buffer
    }
}

// MARK: - Outro Frame View

private struct OutroFrameView: View {
    let baseImage: UIImage
    let darkAlpha: Double       // 0 = doodle only, 1 = full dark overlay
    let cardScale: CGFloat      // 1 = full size, ~0.28 = small footer
    let cardYOffset: CGFloat    // 0 = centered, positive = toward bottom
    let date: Date
    let size: CGSize

    var body: some View {
        ZStack {
            // Final doodle as background
            Image(uiImage: baseImage)
                .resizable()
                .frame(width: size.width, height: size.height)

            // Dark overlay fades in
            Color.black.opacity(darkAlpha * 0.65)
                .frame(width: size.width, height: size.height)

            // Branding card
            VStack(spacing: 10) {
                appIconView
                Text("Skadoodle")
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text("skadoodle.nyc")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.92))
                Text(formattedDate)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(.white.opacity(0.5))
            }
            .opacity(darkAlpha)
            .scaleEffect(cardScale)
            .offset(y: cardYOffset)
        }
    }

    @ViewBuilder
    private var appIconView: some View {
        if let icon = appIcon() {
            Image(uiImage: icon)
                .resizable()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        }
    }

    private func appIcon() -> UIImage? {
        // Try common asset names first
        if let img = UIImage(named: "AppIcon") { return img }
        // Fall back to reading from bundle info
        guard let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
              let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
              let files = primary["CFBundleIconFiles"] as? [String],
              let last = files.last else { return nil }
        return UIImage(named: last)
    }

    private var formattedDate: String {
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .none
        return fmt.string(from: date)
    }
}

// MARK: - Screen helpers (UIScreen.main deprecated in iOS 16)

func currentScreenScale() -> CGFloat {
    UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first?.screen.scale ?? 2.0
}

private func currentScreenBounds() -> CGRect {
    UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first?.screen.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844)
}

// MARK: - Shared export params helper

private func exportParams(for entry: SnoodleEntry) -> (document: SkadoodleDocument, pointSize: CGSize, pixelSize: CGSize)? {
    guard entry.hasSkadoodleFile,
          let data = try? Data(contentsOf: entry.skadoodleURL),
          let document = try? JSONDecoder().decode(SkadoodleDocument.self, from: data)
    else { return nil }

    let scale = currentScreenScale()
    let screenBounds = currentScreenBounds()
    let pointSize: CGSize = {
        if let img = UIImage(data: entry.imageData) {
            return CGSize(width: img.size.width / scale, height: img.size.height / scale)
        }
        return screenBounds.size
    }()
    let pixelSize = CGSize(width: pointSize.width * scale, height: pointSize.height * scale)
    return (document, pointSize, pixelSize)
}

// MARK: - Timelapse Button (detail view — exports to share sheet)

/// Drop-in button for SnoodleDetailView's action bar.
/// Disabled (dimmed) for pre-v2.2 doodles that have no .skadoodle file.
struct TimelapseButton: View {
    let entry: SnoodleEntry
    @StateObject private var exporter = DoodleTimelapseExporter()

    var body: some View {
        if exporter.isExporting {
            Button(action: { exporter.cancel() }) {
                ZStack {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.8)
                        .tint(.white.opacity(0.6))
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(.white.opacity(0.5))
                        .offset(x: 9, y: -9)
                }
                .frame(width: 28, height: 28)
            }
        } else {
            Button(action: startExport) {
                Image(systemName: "film")
                    .font(.system(size: 22))
                    .foregroundColor(entry.hasSkadoodleFile ? .white.opacity(0.8) : .white.opacity(0.2))
            }
            .disabled(!entry.hasSkadoodleFile)
        }
    }

    private func startExport() {
        guard let p = exportParams(for: entry) else { return }
        exporter.export(document: p.document, pointSize: p.pointSize, pixelSize: p.pixelSize, date: entry.timestamp) { url in
            guard let url else { return }
            presentVideoShareSheet(url: url)
        }
    }
}

// MARK: - Tile Play Badge (gallery grid — exports then plays inline)

/// Small play badge for SnoodleTile bottom-right corner.
/// Only rendered when entry.hasSkadoodleFile. Tap → generate → full-screen player.
struct TilePlayBadge: View {
    let entry: SnoodleEntry
    @StateObject private var exporter = DoodleTimelapseExporter()
    @State private var exportedURL: URL? = nil
    @State private var showPlayer = false

    var body: some View {
        Group {
            if exporter.isExporting {
                // Full-width progress bar along the bottom edge of the tile
                ProgressView(value: exporter.progress)
                    .progressViewStyle(.linear)
                    .tint(.white)
                    .frame(height: 3)
                    .background(Color.black.opacity(0.25))
                    .clipShape(Capsule())
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .animation(.linear(duration: 0.1), value: exporter.progress)
            } else {
                // Play circle pinned to trailing edge
                HStack {
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(.black.opacity(0.55))
                            .frame(width: 30, height: 30)
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .offset(x: 1)
                    }
                    .padding(6)
                }
                .onTapGesture { startExport() }
            }
        }
        .fullScreenCover(isPresented: $showPlayer, onDismiss: cleanup) {
            if let url = exportedURL {
                VideoPlayerView(url: url)
                    .ignoresSafeArea()
            }
        }
    }

    private func startExport() {
        guard !exporter.isExporting, let p = exportParams(for: entry) else { return }
        exporter.export(document: p.document, pointSize: p.pointSize, pixelSize: p.pixelSize, date: entry.timestamp) { url in
            guard let url else { return }
            exportedURL = url
            showPlayer = true
        }
    }

    private func cleanup() {
        if let url = exportedURL {
            try? FileManager.default.removeItem(at: url)
            exportedURL = nil
        }
    }
}

// MARK: - Video Player (full-screen AVPlayerViewController + share button)

struct VideoPlayerView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> VideoPlayerContainerVC {
        VideoPlayerContainerVC(url: url)
    }

    func updateUIViewController(_ uiViewController: VideoPlayerContainerVC, context: Context) {}
}

/// Wraps AVPlayerViewController as a child so we can add our own share button
/// as a sibling view on top — something AVPlayerViewController itself doesn't support on iOS.
class VideoPlayerContainerVC: UIViewController {
    private let url: URL
    private let playerVC = AVPlayerViewController()

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        // Embed AVPlayerViewController as a child
        addChild(playerVC)
        playerVC.view.frame = view.bounds
        playerVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)

        playerVC.player = AVPlayer(url: url)
        playerVC.showsPlaybackControls = true
        playerVC.player?.play()

        // Share button — sits on top of the player view in the container's own view layer
        let btn = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        btn.setImage(UIImage(systemName: "square.and.arrow.up", withConfiguration: cfg), for: .normal)
        btn.tintColor = .white
        btn.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        btn.layer.cornerRadius = 14
        btn.layer.masksToBounds = true
        btn.addTarget(self, action: #selector(shareTapped), for: .touchUpInside)
        btn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(btn)

        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 44),
            btn.heightAnchor.constraint(equalToConstant: 44),
            btn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            btn.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        ])
    }

    @objc private func shareTapped() {
        let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        av.popoverPresentationController?.sourceView = view
        av.popoverPresentationController?.sourceRect = CGRect(
            x: view.bounds.maxX - 56, y: (view.window?.safeAreaInsets.top ?? 0) + 8,
            width: 44, height: 44)
        present(av, animated: true)
    }
}

// MARK: - Share sheet

private func presentVideoShareSheet(url: URL) {
    guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
          let root = windowScene.windows.first?.rootViewController else { return }
    var top = root
    while let presented = top.presentedViewController { top = presented }

    let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    av.completionWithItemsHandler = { _, _, _, _ in
        try? FileManager.default.removeItem(at: url)
    }
    if let popover = av.popoverPresentationController {
        popover.sourceView = top.view
        popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        popover.permittedArrowDirections = []
    }
    top.present(av, animated: true)
}
