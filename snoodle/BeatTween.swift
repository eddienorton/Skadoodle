// BeatTween.swift
//
// First concrete step toward the Beat/animated-doodle system described in
// Skadoodle_Animation_Spec.md. Deliberately small and isolated — it does
// not touch DrawScreen.swift, VoiceCommandManager.swift, or the doodle file
// format. It answers one question: can we tween a PlacedStamp between two
// states and render it through the *existing* renderCanvasWithStamps
// pipeline with zero changes to that pipeline?
//
// Nothing here is wired into the real app yet. BeatTweenDebugView is a
// stand-alone SwiftUI view you can drop into a Preview or push onto a nav
// stack temporarily to see it move.

import SwiftUI

// MARK: - StampBeatState
//
// NOTE: this is intentionally NOT named "StampTransform" — that name is
// already taken by the enum in StampTools.swift (the flipH/flipV/rotate90
// stamp-magic-menu actions). Reusing it caused an "invalid redeclaration"
// build error the first time around.

/// A snapshot of the subset of PlacedStamp's properties that can meaningfully
/// change between two Beats: position, size, rotation, opacity, and the two
/// flip flags. Everything else on PlacedStamp (emoji, images, text, shadow,
/// id, createdAt, ...) is identity across beats in v1 — only these values
/// are ever tweened.
struct StampBeatState {
    var position: CGPoint
    var size: CGFloat
    var rotation: Double
    var opacity: Double
    var flipX: Bool
    var flipY: Bool

    init(position: CGPoint, size: CGFloat, rotation: Double = 0, opacity: Double = 1.0, flipX: Bool = false, flipY: Bool = false) {
        self.position = position
        self.size = size
        self.rotation = rotation
        self.opacity = opacity
        self.flipX = flipX
        self.flipY = flipY
    }

    /// Captures "where this stamp is right now" — used to record either end
    /// of a tween straight off a live PlacedStamp.
    init(from stamp: PlacedStamp) {
        self.position = stamp.position
        self.size = stamp.size
        self.rotation = stamp.rotation
        self.opacity = stamp.opacity
        self.flipX = stamp.flipX
        self.flipY = stamp.flipY
    }

    /// Linear-interpolates position, size, and opacity. Rotation takes the
    /// *shortest angular path* — a stamp animated from 350° to 10° turns
    /// through 20°, not the long way around through 340° — via a delta
    /// normalized into (-180°, 180°] before scaling by progress. flipX/flipY
    /// are discrete (a stamp is either mirrored or it isn't, there's no
    /// in-between), so they snap to the target value at the halfway point
    /// rather than blending.
    static func interpolate(from: StampBeatState, to: StampBeatState, progress: Double) -> StampBeatState {
        let t = min(max(progress, 0), 1)

        let x = from.position.x + (to.position.x - from.position.x) * t
        let y = from.position.y + (to.position.y - from.position.y) * t
        let size = from.size + (to.size - from.size) * t
        let opacity = from.opacity + (to.opacity - from.opacity) * t

        var delta = to.rotation - from.rotation
        while delta > 180 { delta -= 360 }
        while delta <= -180 { delta += 360 }
        let rotation = from.rotation + delta * t

        let flipX = t < 0.5 ? from.flipX : to.flipX
        let flipY = t < 0.5 ? from.flipY : to.flipY

        return StampBeatState(position: CGPoint(x: x, y: y), size: size, rotation: rotation, opacity: opacity, flipX: flipX, flipY: flipY)
    }
}

extension PlacedStamp {
    /// Returns a copy of this stamp with its animatable properties replaced
    /// by `transform`. Everything non-animatable carries over unchanged.
    /// This is the bridge between the tween math above and the existing
    /// rendering pipeline: build a tweened PlacedStamp for each animated
    /// stamp, drop it into the same array you'd normally hand to
    /// renderCanvasWithStamps, and rendering itself needs zero changes.
    func applyingTransform(_ transform: StampBeatState) -> PlacedStamp {
        var result = self
        result.position = transform.position
        result.size = transform.size
        result.rotation = transform.rotation
        result.opacity = transform.opacity
        result.flipX = transform.flipX
        result.flipY = transform.flipY
        return result
    }
}

// MARK: - Beat

/// One numbered beat (frame) in an animated doodle, per Skadoodle_Animation_Spec.md §3.
///
/// v2 model — replaced the original delta/accumulate design after real testing surfaced a
/// fundamental problem with it (see CLAUDE.md for the full walkthrough): under the old
/// design, a frame's content wasn't self-contained — it was derived by walking backward
/// through history looking for "when was this stamp introduced," which meant deleting an
/// earlier frame could silently delete a stamp from every later frame too, even ones that
/// still visibly showed it. Confusing, and the opposite of "the user should not be
/// surprised."
///
/// Now: stampStates is this beat's COMPLETE, SELF-CONTAINED membership — a stamp id present
/// as a key here IS present in this beat, with exactly this transform; an id NOT present
/// simply isn't shown in this beat, full stop. No history walk, no inheritance, no
/// "introduced at" bookkeeping. Presence and appearance/disappearance are the exact same
/// operation (add or remove a dictionary entry), symmetric in both directions, and deleting
/// a whole beat can never affect any other beat's content, because nothing was ever anchored
/// to it — only referenced by it. A stamp's actual identity (emoji/image/text/etc, as
/// opposed to its per-beat transform) lives once in a shared registry — see
/// DrawScreen.swift's stampRegistry and SkadoodleDocument.stamps(atBeat:) below.
///
/// Lines/layerOrder are not on this model yet — still on the older, simpler
/// createdBeatIndex/"visible from beat N onward" scheme (DrawingLine.createdBeatIndex),
/// which is monotonic (no reappearing after disappearing) but hasn't caused the same
/// deletion confusion since line deletion isn't built at all yet. Unifying lines onto this
/// same per-frame model is a real, deliberately deferred follow-up — it needs DrawingLine to
/// gain a stable id first (it doesn't have one today).
struct Beat: Identifiable {
    var id: UUID = UUID()
    var duration: Double = 1.0   // seconds; v1 uses the default everywhere, no editing UI yet
    var stampStates: [UUID: StampBeatState] = [:]
}

extension SkadoodleDocument {
    /// Resolves the final [PlacedStamp] array as of a given beat index — the persisted-doc
    /// equivalent of DrawScreen.swift's live resolvedStamps(forBeat:), which has the fuller
    /// explanation of the v2 per-frame model this implements.
    ///
    /// !beats.isEmpty guard: an un-forked doodle returns `placedStamps` completely
    /// unchanged — the same zero-regression guarantee as always, a doodle that never grows
    /// past Beat 0 is indistinguishable from today's doodle, same array, same identity.
    ///
    /// Once forked, `placedStamps` changes role: it's no longer "Beat 0's contents," it's
    /// the identity REGISTRY — every stamp's unchanging identity (emoji/image/etc), for
    /// every stamp that has ever appeared in any beat. Frame 0's own actual presence/state
    /// lives in the new `frame0States` field; beatIndex>0 reads beats[beatIndex-1].stampStates
    /// the same way. Either way, resolution is a direct lookup — no walking, no merging.
    func stamps(atBeat beatIndex: Int) -> [PlacedStamp] {
        guard !beats.isEmpty else { return placedStamps }

        let registry = Dictionary(uniqueKeysWithValues: placedStamps.map { ($0.id, $0) })
        let states: [UUID: StampBeatState]
        if beatIndex <= 0 {
            states = frame0States
        } else {
            let i = beatIndex - 1
            states = beats.indices.contains(i) ? beats[i].stampStates : [:]
        }

        return states.compactMap { id, state -> PlacedStamp? in
            guard let identity = registry[id] else { return nil }
            return identity.applyingTransform(state)
        }
    }
}

// MARK: - Beat playback (live, in-app — not the video export)

/// One beat's resolved stamp state, precomputed by the caller (DrawScreen, via
/// resolvedStamps(forBeat:)) so BeatPlaybackView never needs to reach back into
/// DrawScreen's private beat-resolution logic — it only ever interpolates between two
/// already-known, already-correct states. Lines are handled separately (see
/// BeatPlaybackView.currentLayers()) by reading DrawingLine.createdBeatIndex directly off
/// the real drawingLayers array, rather than diffing per-frame filtered copies — simpler
/// and correct even in the edge case where someone switches back to an earlier beat and
/// draws more (those lines land later in the array than a later beat's lines, so a simple
/// "new lines are whatever's appended after" diff would be wrong; matching by
/// createdBeatIndex directly isn't).
struct BeatPlaybackFrame {
    var stamps: [PlacedStamp]
}

/// Live, in-app playback of a Beat sequence — NOT the video/timelapse export
/// (DoodleVideoExport.swift), a completely separate mechanism. This walks the real beat
/// sequence transition by transition, tweening stamps via StampBeatState.interpolate and
/// progressively revealing each beat's new strokes, rendered live on screen so you watch it
/// happen in the app. Deliberately self-contained and read-only: takes plain snapshots of
/// everything it needs at init time and never touches DrawScreen's live @State, so playback
/// can't leave the actual doodle in a half-modified state no matter how it ends (finished,
/// dismissed early, whatever).
struct BeatPlaybackView: View {
    let frames: [BeatPlaybackFrame]       // count == transitionDurations.count + 1
    let transitionDurations: [Double]     // transitionDurations[i] = seconds to animate frames[i] -> frames[i+1]
    let drawingLayers: [DrawingLayer]     // the real, unfiltered layers — see BeatPlaybackFrame's note above
    let layerOrder: [LayerEntry]
    let canvasSize: CGSize
    let canvasColor: Color
    let backgroundImage: UIImage?
    let backgroundOffset: CGSize
    // Added when this stopped being a .sheet and became an inline overlay directly on the
    // real canvas (see beatsBar/DrawScreen.body — no more modal to hide behind): without
    // these, a hidden layer/stamp would incorrectly reappear during playback (the render
    // loop below never checked hiddenLayerIds before), and any background blur/brightness/
    // saturation/opacity the user had dialed in would silently vanish the instant playback
    // started, since none of it was ever passed in.
    let hiddenLayerIds: Set<UUID>
    let bgOpacity: Double
    let bgBlur: Double  // matches DrawScreen's own @AppStorage bgBlur type exactly
    let bgBrightness: Double
    let bgSaturation: Double
    // Reports which beat the live editable canvas should land on once playback stops —
    // replaces @Environment(\.dismiss), which only works for a real modal presentation.
    // Called both by the Done button and by tapping the canvas itself (see
    // stopAndHandOffToEditing()) — Eddie's own framing: tap to stop, whatever was mid-tween
    // "jumps to its keyframe position." The explicit Play/Pause button deliberately does NOT
    // go through this — it just pauses in place, staying in the playback view, resumable;
    // only a canvas tap or Done actually hands control back to editing.
    let onStop: (Int) -> Void
    // Reports discrete beat-boundary events only (once per transition, NOT once per tick) so
    // DrawScreen's beat strip can crossfade its highlight in sync with the canvas tween.
    // Deliberately NOT a continuous @Binding to transitionIndex/progress — that was tried
    // first and caused real, confirmed lag ("each step is about a second pause") once beat
    // count got into the 20-40 range: binding progress directly into DrawScreen's own @State
    // meant every one of the 30 ticks/sec mutated state owned by DrawScreen itself, forcing
    // SwiftUI to re-diff DrawScreen's entire body — including every thumbnail in the beat
    // strip — 30 times a second, which scales badly with beat count. Reporting only once per
    // transition (a handful of calls total, not 30/sec × seconds-of-playback) and letting
    // DrawScreen apply the new highlighted beat inside its own withAnimation(...) block gets
    // the same visual crossfade from SwiftUI's real animation/render system instead, which is
    // interpolated cheaply without re-invoking body on every frame. transitionIndex/progress
    // stay private @State here exactly as before this attempt — this view's own tick loop
    // never touches DrawScreen's state directly.
    let onTransitionStart: (_ targetBeat: Int, _ duration: Double) -> Void

    @State private var transitionIndex: Int
    @State private var progress: Double = 0
    @State private var isPlaying: Bool = false
    @State private var timer: Timer? = nil

    /// Custom init only to seed transitionIndex's starting value from `startBeat` — every
    /// other property is a plain passthrough, same as the compiler-generated memberwise init
    /// would do. Added so playback can start from whichever beat is currently selected (or
    /// whichever thumbnail was just tapped mid-playback — see DrawScreen's
    /// retargetPlayback(to:)) instead of always beginning at frames[0]. Eddie: "if you tap a
    /// frame it should show that frame and play from there." Clamped to a valid frames index;
    /// if it lands on the very last beat (nothing left to animate into), play()'s existing
    /// `guard !atEnd else { restart(); return }` already handles that gracefully by starting
    /// over from the top rather than doing nothing.
    init(frames: [BeatPlaybackFrame], transitionDurations: [Double], drawingLayers: [DrawingLayer],
         layerOrder: [LayerEntry], canvasSize: CGSize, canvasColor: Color, backgroundImage: UIImage?,
         backgroundOffset: CGSize, hiddenLayerIds: Set<UUID>, bgOpacity: Double, bgBlur: Double,
         bgBrightness: Double, bgSaturation: Double, onStop: @escaping (Int) -> Void,
         onTransitionStart: @escaping (_ targetBeat: Int, _ duration: Double) -> Void, startBeat: Int) {
        self.frames = frames
        self.transitionDurations = transitionDurations
        self.drawingLayers = drawingLayers
        self.layerOrder = layerOrder
        self.canvasSize = canvasSize
        self.canvasColor = canvasColor
        self.backgroundImage = backgroundImage
        self.backgroundOffset = backgroundOffset
        self.hiddenLayerIds = hiddenLayerIds
        self.bgOpacity = bgOpacity
        self.bgBlur = bgBlur
        self.bgBrightness = bgBrightness
        self.bgSaturation = bgSaturation
        self.onStop = onStop
        self.onTransitionStart = onTransitionStart
        _transitionIndex = State(initialValue: min(max(startBeat, 0), max(frames.count - 1, 0)))
    }

    private let frameInterval: Double = 1.0 / 30.0

    private var atEnd: Bool { transitionIndex >= frames.count - 1 }

    private func currentStamps() -> [PlacedStamp] {
        guard !atEnd, frames.indices.contains(transitionIndex + 1) else {
            return frames.last?.stamps ?? []
        }
        let from = frames[transitionIndex].stamps
        let to = frames[transitionIndex + 1].stamps
        var toStatesById: [UUID: StampBeatState] = [:]
        for s in to { toStatesById[s.id] = StampBeatState(from: s) }
        return from.map { stamp in
            guard let toState = toStatesById[stamp.id] else { return stamp }
            let fromState = StampBeatState(from: stamp)
            let tween = StampBeatState.interpolate(from: fromState, to: toState, progress: progress)
            return stamp.applyingTransform(tween)
        }
    }

    /// The beat index currently being animated INTO (1-based against `frames`, matching
    /// DrawingLine.createdBeatIndex's own numbering). While at rest at the very end, this is
    /// frames.count - 1 — the last beat — so its own lines still resolve to "fully revealed"
    /// via the `created < targetBeat` branch below once progress is pinned at 1.0.
    private var targetBeatIndex: Int { min(transitionIndex + 1, frames.count - 1) }

    private func currentLayers() -> [DrawingLayer] {
        let target = targetBeatIndex
        return drawingLayers.map { layer in
            var result = layer
            result.lines = layer.lines.compactMap { line -> DrawingLine? in
                guard let created = line.createdBeatIndex else { return line }  // no beat tag — always visible
                if created < target { return line }   // already fully revealed by an earlier transition
                if created > target { return nil }     // belongs to a beat we haven't reached yet
                // created == target: this is the beat currently animating in — reveal progressively
                guard !line.points.isEmpty else { return line }
                let revealCount = max(1, Int((Double(line.points.count) * progress).rounded(.up)))
                var partial = line
                partial.points = Array(line.points.prefix(revealCount))
                partial.widths = Array(line.widths.prefix(min(revealCount, line.widths.count)))
                return partial
            }
            return result
        }
    }

    private func tick() {
        guard !atEnd else { stop(); return }
        let duration = max(transitionDurations[safe: transitionIndex] ?? 1.0, 0.05)
        progress += frameInterval / duration
        if progress >= 1.0 {
            progress = 0
            transitionIndex += 1
            if atEnd {
                progress = 1.0   // pin so the final beat's own lines resolve to fully revealed
                stop()
            } else {
                // A new transition just began (frames[transitionIndex] -> frames[transitionIndex+1])
                // — tell DrawScreen once, not on every tick. See onTransitionStart's own comment.
                onTransitionStart(targetBeatIndex, max(transitionDurations[safe: transitionIndex] ?? 1.0, 0.05))
            }
        }
    }

    private func play() {
        guard !atEnd else { restart(); return }
        guard timer == nil else { return }
        isPlaying = true
        // The very first transition (frames[0] -> frames[1]) begins immediately, so report it
        // right away rather than waiting for tick() to catch a boundary crossing — otherwise
        // the strip highlight would sit frozen on beat 0 for the entire first transition.
        onTransitionStart(targetBeatIndex, max(transitionDurations[safe: transitionIndex] ?? 1.0, 0.05))
        timer = Timer.scheduledTimer(withTimeInterval: frameInterval, repeats: true) { _ in
            tick()
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        isPlaying = false
    }

    private func restart() {
        stop()
        transitionIndex = 0
        progress = 0
        play()
    }

    /// Which beat to land the live editable canvas on if playback stops right now —
    /// whichever side of the current transition is closer. At rest at the very end this
    /// already resolves correctly with no special case: progress is pinned to 1.0 there (see
    /// tick()), so the >= 0.5 branch below picks targetBeatIndex, which is already the last
    /// beat.
    private var nearestBeatIndex: Int {
        progress < 0.5 ? transitionIndex : targetBeatIndex
    }

    private func stopAndHandOffToEditing() {
        stop()
        onStop(nearestBeatIndex)
    }

    /// Sized and positioned to land exactly where the real canvas sits (DrawScreen passes
    /// the same canvasSize it uses everywhere else, and this is now inserted as a sibling
    /// inside the same GeometryReader the real canvas content renders in — see beatsBar/
    /// DrawScreen.body). No outer padding here, unlike the old .sheet version — that padding
    /// existed to breathe inside a modal's own chrome, which no longer applies; the real
    /// canvas already has its own padding applied one level up, and duplicating it here would
    /// throw off the pixel alignment the whole point of this change depends on.
    ///
    /// The old Play/Pause/Restart/Done row used to float in a capsule pinned to the bottom of
    /// the canvas. Removed — Eddie: "can we get rid of the play buttons popup and just use the
    /// play button in the frame row area." All playback control now lives in DrawScreen's
    /// beatsBar: the same Play button toggles to Stop (calling DrawScreen's
    /// stopPlaybackForToolInteraction(), same "snap to nearest beat" logic this view's own
    /// Done button used to trigger via onStop), and tapping a beat thumbnail mid-playback
    /// retargets this view entirely (DrawScreen bumps playbackGeneration, which is keyed into
    /// this view's .id(...) at the call site, forcing a clean rebuild starting from the newly
    /// tapped beat — see retargetPlayback(to:) and the startBeat init parameter above). Tapping
    /// the canvas itself still stops playback and hands off to editing, unchanged.
    var body: some View {
        ZStack {
            canvasColor
            if let bg = backgroundImage {
                Image(uiImage: bg)
                    .resizable()
                    .scaledToFill()
                    .offset(backgroundOffset)
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    .clipped()
                    .blur(radius: bgBlur, opaque: true)
                    .brightness(bgBrightness)
                    .saturation(bgSaturation)
                    .opacity(bgOpacity)
            }
            let stamps = currentStamps()
            let layers = currentLayers()
            ForEach(layerOrder) { entry in
                switch entry {
                case .drawing(let layerId):
                    if !hiddenLayerIds.contains(layerId),
                       let layer = layers.first(where: { $0.id == layerId }) {
                        Canvas { context, _ in
                            for line in layer.lines {
                                renderLine(line, in: &context, canvasColor: canvasColor)
                            }
                        }
                        .opacity(layer.opacity)
                    }
                case .stamp(let stampId):
                    if !hiddenLayerIds.contains(stampId),
                       let stamp = stamps.first(where: { $0.id == stampId }) {
                        beatPlaybackStampView(stamp)
                    }
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .contentShape(Rectangle())
        .onTapGesture { stopAndHandOffToEditing() }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.25), lineWidth: 1))
        .onAppear { play() }
        .onDisappear { stop() }
    }

    @ViewBuilder
    private func beatPlaybackStampView(_ stamp: PlacedStamp) -> some View {
        Group {
            if let img = stamp.inlineImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: stamp.displayWidth, height: stamp.displayHeight)
            } else if let customId = stamp.customImageId,
                      let customStamp = CustomStampManager.shared.stamps.first(where: { $0.id == customId }),
                      let img = customStamp.image {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: stamp.displayWidth, height: stamp.displayHeight)
            } else if let text = stamp.stampText {
                Text(text)
                    .font(renderFontFor(stamp: stamp))
                    .foregroundColor(stamp.textColor)
                    .frame(width: stamp.displayWidth, height: stamp.displayHeight)
            } else {
                Text(stamp.emoji)
                    .font(.system(size: stamp.size))
            }
        }
        .scaleEffect(x: stamp.flipX ? -1 : 1, y: stamp.flipY ? -1 : 1)
        .rotationEffect(.degrees(stamp.rotation))
        .opacity(stamp.opacity)
        .position(stamp.position)
    }
}

// subscript(safe:) used in tick() above (transitionDurations[safe: transitionIndex]) is
// already defined as a plain `extension Array` in DrawScreen.swift — reused here rather
// than redeclared, since both files compile into the same module.

// MARK: - Debug view

/// Proves the tween out end-to-end: two hardcoded beats for a single stamp,
/// a slider standing in for "current beat progress", and the interpolated
/// result rendered through the real renderCanvasWithStamps — the same
/// function StampCanvas and DoodleVideoExport already use. No timeline UI,
/// no scrubber in the real app; the slider here is only a debug stand-in
/// for "what does frame N of this beat look like."
struct BeatTweenDebugView: View {
    private let canvasSize = CGSize(width: 320, height: 320)

    // Beat A: stamp starts lower-left, small, unrotated.
    private let beatA = StampBeatState(position: CGPoint(x: 90, y: 230), size: 70, rotation: 0)
    // Beat B: stamp ends upper-right, larger, rotated a full turn plus a bit —
    // exercises the shortest-path rotation normalization.
    private let beatB = StampBeatState(position: CGPoint(x: 230, y: 90), size: 110, rotation: 200)

    @State private var progress: Double = 0

    private var baseStamp: PlacedStamp {
        PlacedStamp(emoji: "🙂", position: beatA.position, size: beatA.size)
    }

    private var renderedImage: UIImage {
        let tween = StampBeatState.interpolate(from: beatA, to: beatB, progress: progress)
        let stamp = baseStamp.applyingTransform(tween)
        return renderCanvasWithStamps(lines: [], stamps: [stamp], size: canvasSize, canvasColor: .white)
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Beat Tween Debug")
                .font(.headline)

            Image(uiImage: renderedImage)
                .resizable()
                .frame(width: canvasSize.width, height: canvasSize.height)
                .border(Color.gray.opacity(0.3))

            Slider(value: $progress, in: 0...1)
                .padding(.horizontal)

            Text(String(format: "progress: %.2f", progress))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
    }
}

#Preview {
    BeatTweenDebugView()
}
