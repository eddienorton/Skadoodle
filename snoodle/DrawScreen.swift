//
//  DrawScreen.swift
//  snoodle
//

import SwiftUI
import Foundation
import FirebaseFirestore
import FirebaseStorage
import Combine
import Photos
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Background History Manager
class BackgroundPhotoHistory: ObservableObject {
    static let shared = BackgroundPhotoHistory()
    private let fullKey = "canvasBgHistoryFull"
    private let thumbKey = "canvasBgHistoryThumbs"
    private let idKey = "canvasBgHistoryIds"
    private let maxCount = 20
    @Published var thumbnails: [UIImage] = []
    @Published var fullImages: [UIImage] = []

    init() { load() }

    /// Add with optional asset localIdentifier for reliable dedup.
    /// Heavy work (JPEG encode, UserDefaults write) runs off the main thread.
    func add(_ image: UIImage, assetId: String? = nil) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let full = self.resized(image, maxDim: 1600)
            let thumb = self.resized(image, maxDim: 200)
            let fullData = full.jpegData(compressionQuality: 0.85) ?? Data()
            let thumbData = thumb.jpegData(compressionQuality: 0.8) ?? Data()
            let idValue = assetId ?? ""

            var existingFull = self.loadRaw(key: self.fullKey)
            var existingThumbs = self.loadRaw(key: self.thumbKey)
            var existingIds = self.loadIds()

            // Dedup: if we have an assetId, match on that; otherwise exact data match
            let dupeIdx: [Int]
            if !idValue.isEmpty {
                dupeIdx = existingIds.indices.filter { existingIds[$0] == idValue }
            } else {
                dupeIdx = existingThumbs.indices.filter { existingThumbs[$0] == thumbData }
            }
            for i in dupeIdx.reversed() {
                if i < existingFull.count { existingFull.remove(at: i) }
                if i < existingThumbs.count { existingThumbs.remove(at: i) }
                if i < existingIds.count { existingIds.remove(at: i) }
            }

            existingFull.insert(fullData, at: 0)
            existingThumbs.insert(thumbData, at: 0)
            existingIds.insert(idValue, at: 0)

            if existingFull.count > maxCount {
                existingFull = Array(existingFull.prefix(maxCount))
                existingThumbs = Array(existingThumbs.prefix(maxCount))
                existingIds = Array(existingIds.prefix(maxCount))
            }

            self.save(existingFull, key: self.fullKey)
            self.save(existingThumbs, key: self.thumbKey)
            UserDefaults.standard.set(existingIds, forKey: self.idKey)
            DispatchQueue.main.async { self.load() }
        }
    }

    func moveToTop(at index: Int) {
        guard index < fullImages.count, index < thumbnails.count else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var existingFull = self.loadRaw(key: self.fullKey)
            var existingThumbs = self.loadRaw(key: self.thumbKey)
            var existingIds = self.loadIds()
            guard index < existingFull.count else { return }
            let full = existingFull.remove(at: index)
            let thumb = existingThumbs.remove(at: index)
            let id = existingIds.count > index ? existingIds.remove(at: index) : ""
            existingFull.insert(full, at: 0)
            existingThumbs.insert(thumb, at: 0)
            existingIds.insert(id, at: 0)
            self.save(existingFull, key: self.fullKey)
            self.save(existingThumbs, key: self.thumbKey)
            UserDefaults.standard.set(existingIds, forKey: self.idKey)
            DispatchQueue.main.async { self.load() }
        }
    }

    func remove(at index: Int) {
        guard index < thumbnails.count else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var existingFull = self.loadRaw(key: self.fullKey)
            var existingThumbs = self.loadRaw(key: self.thumbKey)
            var existingIds = self.loadIds()
            if index < existingFull.count { existingFull.remove(at: index) }
            if index < existingThumbs.count { existingThumbs.remove(at: index) }
            if index < existingIds.count { existingIds.remove(at: index) }
            self.save(existingFull, key: self.fullKey)
            self.save(existingThumbs, key: self.thumbKey)
            UserDefaults.standard.set(existingIds, forKey: self.idKey)
            DispatchQueue.main.async { self.load() }
        }
    }

    func fullImage(at index: Int) -> UIImage? {
        index < fullImages.count ? fullImages[index] : thumbnails[safe: index]
    }

    private func resized(_ image: UIImage, maxDim: CGFloat) -> UIImage {
        let scale = min(maxDim / image.size.width, maxDim / image.size.height, 1.0)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private func loadIds() -> [String] {
        UserDefaults.standard.stringArray(forKey: idKey) ?? []
    }

    private func loadRaw(key: String) -> [Data] {
        guard let encoded = UserDefaults.standard.data(forKey: key),
              let strings = try? JSONDecoder().decode([String].self, from: encoded) else { return [] }
        return strings.compactMap { Data(base64Encoded: $0) }
    }

    private func save(_ items: [Data], key: String) {
        if let encoded = try? JSONEncoder().encode(items.map { $0.base64EncodedString() }) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    private func load() {
        thumbnails = loadRaw(key: thumbKey).compactMap { UIImage(data: $0) }
        fullImages = loadRaw(key: fullKey).compactMap { UIImage(data: $0) }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Subject Extraction (free function — safe to call from Task.detached)

func extractBgSubject(from image: UIImage) -> UIImage? {
    guard #available(iOS 17.0, *) else { return nil }
    guard let cgImage = image.cgImage else { return nil }
    let handler = VNImageRequestHandler(cgImage: cgImage)
    let request = VNGenerateForegroundInstanceMaskRequest()
    do { try handler.perform([request]) } catch { return nil }
    guard let observation = request.results?.first else { return nil }
    do {
        let maskBuffer = try observation.generateScaledMaskForImage(
            forInstances: observation.allInstances, from: handler)
        let originalCI = CIImage(cgImage: cgImage)
        let maskCI = CIImage(cvPixelBuffer: maskBuffer)
        guard let blendFilter = CIFilter(name: "CIBlendWithMask") else { return nil }
        blendFilter.setValue(originalCI, forKey: kCIInputImageKey)
        blendFilter.setValue(
            CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
                .cropped(to: originalCI.extent),
            forKey: kCIInputBackgroundImageKey)
        blendFilter.setValue(maskCI, forKey: kCIInputMaskImageKey)
        guard let output = blendFilter.outputImage else { return nil }
        let context = CIContext()
        guard let outCG = context.createCGImage(output, from: originalCI.extent) else { return nil }
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    } catch { return nil }
}

// MARK: - Extraction state (ObservableObject so @Published triggers reliable re-renders)

@MainActor
class ExtractionModel: ObservableObject {
    @Published var extractedSubject: UIImage? = nil
    @Published var isExtracting: Bool = false
    @Published var extractionFailed: Bool = false

    func start(for image: UIImage) async {
        guard !isExtracting, extractedSubject == nil else { return }
        isExtracting = true
        extractionFailed = false
        let img = image
        let result = await Task.detached(priority: .userInitiated) {
            extractBgSubject(from: img)
        }.value
        extractedSubject = result
        extractionFailed = result == nil
        isExtracting = false
    }
}

// MARK: - Background Editor

struct BackgroundEditorView: View {
    let backgroundImage: UIImage?
    let canvasColor: Color
    @Binding var bgOpacity: Double
    @Binding var bgBlur: Double
    @Binding var bgBrightness: Double
    @Binding var bgSaturation: Double
    @Binding var backgroundOffset: CGSize
    // Live, bound to DrawScreen's own @State so a pinch-zoom commit (gesture .onEnded)
    // updates the real canvas behind this sheet immediately — same mechanism backgroundOffset
    // already uses for drag commits. No artificial "must fill the canvas" floor: zooming out
    // smaller than the viewing area is allowed, matching drag's existing freedom to leave
    // part of the area empty/canvas-colored.
    @Binding var backgroundZoom: CGFloat
    var showCancel: Bool = false
    let lines: [DrawingLine]
    let stamps: [PlacedStamp]
    let canvasSize: CGSize
    var onExtractionResult: ((UIImage?) -> Void)? = nil
    var onCancel: () -> Void
    var onDone: (UIImage?) -> Void

    @State private var canvasSnapshot: UIImage? = nil
    @AppStorage("bgExtractionEnabled") private var extractionEnabled: Bool = false
    @StateObject private var extraction = ExtractionModel()
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var livePinchScale: CGFloat = 1.0

    var body: some View {
        VStack(spacing: 0) {

            // MARK: Preview [+ side toggle on iPad]
            HStack(alignment: .center, spacing: 16) {

                // Full doodle preview
                GeometryReader { geo in
                    let pad: CGFloat = 16
                    let availW = geo.size.width - pad * 2
                    let availH = geo.size.height - pad * 2
                    ZStack {
                        // Canvas background color
                        canvasColor

                        // Background image with live effects + drag/pinch interaction
                        if let bgImg = backgroundImage {
                            let imgW = bgImg.size.width, imgH = bgImg.size.height
                            let coverScale = imgW > 0 && imgH > 0 ? max(availW / imgW, availH / imgH) : 1
                            let previewScale = canvasSize.width > 0 ? availW / canvasSize.width : 1
                            let liveZoom = backgroundZoom * livePinchScale
                            let displayOffsetX = backgroundOffset.width * previewScale + dragTranslation.width
                            let displayOffsetY = backgroundOffset.height * previewScale + dragTranslation.height
                            Image(uiImage: bgImg)
                                .resizable()
                                .frame(width: imgW * coverScale * liveZoom, height: imgH * coverScale * liveZoom)
                                .offset(x: displayOffsetX, y: displayOffsetY)
                                .frame(width: availW, height: availH, alignment: .center)
                                .clipped()
                                .blur(radius: bgBlur, opaque: true)
                                .brightness(bgBrightness)
                                .saturation(bgSaturation)
                                .opacity(bgOpacity)
                        }

                        // Extracted subject layer — sits above effects, no modifiers applied
                        if extractionEnabled, let subject = extraction.extractedSubject {
                            let imgW = subject.size.width, imgH = subject.size.height
                            let scale = imgW > 0 && imgH > 0 ? max(availW / imgW, availH / imgH) : 1
                            Image(uiImage: subject)
                                .resizable()
                                .frame(width: imgW * scale, height: imgH * scale)
                                .frame(width: availW, height: availH, alignment: .center)
                                .clipped()
                                .allowsHitTesting(false)
                        }

                        // Static canvas snapshot (strokes + stamps)
                        if let snap = canvasSnapshot {
                            Image(uiImage: snap)
                                .resizable()
                                .scaledToFit()
                                .frame(width: availW, height: availH)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(width: availW, height: availH)
                    .gesture(
                        SimultaneousGesture(
                            DragGesture(minimumDistance: 5)
                                .updating($dragTranslation) { value, state, _ in state = value.translation }
                                .onEnded { value in
                                    let ps = canvasSize.width > 0 ? availW / canvasSize.width : 1
                                    backgroundOffset.width  += value.translation.width  / ps
                                    backgroundOffset.height += value.translation.height / ps
                                },
                            MagnificationGesture()
                                .updating($livePinchScale) { value, state, _ in state = value }
                                .onEnded { val in
                                    // No "must fill the canvas" floor — per direct instruction,
                                    // zooming out smaller than the viewing area is allowed, same
                                    // freedom drag already has. Only a tiny safety floor (0.05)
                                    // to keep the image from collapsing to zero/negative size.
                                    backgroundZoom = max(0.05, backgroundZoom * val)
                                }
                        )
                    )
                    .cornerRadius(12)
                    .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 4)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    .onAppear { renderSnapshot(size: CGSize(width: availW, height: availH)) }
                }
                .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 280 : .infinity)
                .frame(maxHeight: UIDevice.current.userInterfaceIdiom == .pad ? 260 : .infinity)

                // Extract Objects toggle — iPad only, sits beside the preview
                if UIDevice.current.userInterfaceIdiom == .pad {
                    if #available(iOS 17.0, *) {
                        VStack(spacing: 12) {
                            Image(systemName: "person.and.background.dotted")
                                .font(.system(size: 22))
                                .foregroundColor(.secondary)
                            Text("Extract\nObjects")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            if extraction.isExtracting {
                                ProgressView().scaleEffect(0.75)
                            }
                            Toggle("", isOn: $extractionEnabled)
                                .labelsHidden()
                                .tint(.purple)
                                .disabled(extraction.extractionFailed)
                                .onChange(of: extractionEnabled) { _, enabled in
                                    if enabled, let img = backgroundImage {
                                        Task { await extraction.start(for: img) }
                                    }
                                }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, UIDevice.current.userInterfaceIdiom == .pad ? 20 : 0)
            .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 16 : 0)

            // MARK: Sliders + (iPhone: toggle row / iPad: reset button)
            ScrollView {
                VStack(spacing: 18) {

                    Group {
                        effectSlider(label: "Opacity", icon: "circle.lefthalf.filled",
                                     value: $bgOpacity, range: 0.05...1, displayPercent: true)

                        effectSlider(label: "Blur", icon: "aqi.low",
                                     value: $bgBlur, range: 0...20, displayPercent: false)

                        effectSlider(label: "Brightness", icon: "sun.max",
                                     value: $bgBrightness, range: -0.5...0.5, displayPercent: false)

                        effectSlider(label: "Saturation", icon: "drop.halffull",
                                     value: $bgSaturation,
                                     range: 0...1, displayPercent: true)
                    }
                    .disabled(extractionEnabled && extraction.isExtracting)
                    .opacity(extractionEnabled && extraction.isExtracting ? 0.4 : 1.0)

                    if UIDevice.current.userInterfaceIdiom == .pad {
                        // iPad: Reset button below sliders
                        HStack {
                            Spacer()
                            Button("Reset") {
                                bgOpacity = 1.0; bgBlur = 0.0; bgBrightness = 0.0; bgSaturation = 1.0
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                        }
                    } else {
                        // iPhone: full toggle + reset row (unchanged)
                        if #available(iOS 17.0, *) {
                            Divider()
                            HStack {
                                Image(systemName: "person.and.background.dotted")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                                    .frame(width: 18)
                                Text("Extract Objects")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.secondary)
                                if extraction.isExtracting {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                        .padding(.leading, 4)
                                }
                                Toggle("", isOn: $extractionEnabled)
                                    .labelsHidden()
                                    .tint(.purple)
                                    .fixedSize()
                                    .padding(.leading, 6)
                                    .disabled(extraction.extractionFailed)
                                    .onChange(of: extractionEnabled) { _, enabled in
                                        if enabled, let img = backgroundImage {
                                            Task { await extraction.start(for: img) }
                                        }
                                    }
                                Spacer()
                                Button("Reset") {
                                    bgOpacity = 1.0; bgBlur = 0.0; bgBrightness = 0.0; bgSaturation = 1.0
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 20)
            }
            .frame(maxHeight: UIDevice.current.userInterfaceIdiom == .pad ? .infinity : 340)
        }
        .navigationTitle("Effects")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Cancel", role: .cancel) { onCancel() }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Done") {
                    onExtractionResult?(extractionEnabled ? extraction.extractedSubject : nil)
                    let baked = bakeBgTransform()
                    onDone(baked)
                }
                .fontWeight(.semibold)
            }
        }
        .task(id: backgroundImage != nil) {
            guard extractionEnabled, let img = backgroundImage else { return }
            await extraction.start(for: img)
        }
    }

    @ViewBuilder
    func effectSlider(label: String, icon: String, value: Binding<Double>, range: ClosedRange<Double>, displayPercent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(width: 18)
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(displayPercent
                     ? "\(Int(value.wrappedValue * 100))%"
                     : String(format: "%.1f", value.wrappedValue))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
            Slider(value: value, in: range)
                .tint(.purple)
        }
    }

    /// Bakes the current zoom + offset into a canvas-sized UIImage.
    /// Returns nil if the image is nil or transform is identity (no-op).
    func bakeBgTransform() -> UIImage? {
        guard let img = backgroundImage, (backgroundZoom != 1.0 || backgroundOffset != .zero) else { return nil }
        let cW = canvasSize.width, cH = canvasSize.height
        guard cW > 0, cH > 0 else { return nil }
        let imgW = img.size.width, imgH = img.size.height
        guard imgW > 0, imgH > 0 else { return nil }
        let baseScale = max(cW / imgW, cH / imgH)
        let totalScale = baseScale * backgroundZoom
        let drawW = imgW * totalScale, drawH = imgH * totalScale
        let x = (cW - drawW) / 2 + backgroundOffset.width
        let y = (cH - drawH) / 2 + backgroundOffset.height
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: cW, height: cH))
        let baked = renderer.image { _ in
            img.draw(in: CGRect(x: x, y: y, width: drawW, height: drawH))
        }
        // UIGraphicsImageRenderer(size:) with no explicit format defaults to the device's
        // screen scale (2x/3x), not 1x — so the baked image's real pixel buffer is
        // canvasSize(points) × deviceScale, not canvasSize(points) itself. Every other
        // background-image entry point in the app (ImagePickerCallback, BackgroundPhotoHistory,
        // restoreSkadoodleData's safety net) caps to 1600px on the longest side; this bake path
        // was the one place that convention was skipped, so zooming/panning in the Effects
        // screen before tapping Done silently re-inflated an already-capped background back up
        // to full device-scale resolution. Downsample the same way as everywhere else.
        return baked.downsampled(toMaxDimension: 1600)
    }

    func renderSnapshot(size: CGSize) {
        let capturedLines = lines
        let capturedStamps = stamps
        let capturedSize = canvasSize
        DispatchQueue.global(qos: .userInitiated).async {
            let snap = renderCanvasWithStamps(
                lines: capturedLines, stamps: capturedStamps, size: capturedSize,
                canvasColor: .clear, backgroundImage: nil
            )
            DispatchQueue.main.async { canvasSnapshot = snap }
        }
    }

}

struct CanvasColorPickerView: View {
    let currentColor: Color
    let onSelectColor: (Color) -> Void
    var onPickPhoto: (() -> Void)? = nil
    var onPreviewPhoto: ((UIImage) -> Void)? = nil
    var onGoToEffects: ((Int) -> Void)? = nil
    var onApply: ((Int) -> Void)? = nil
    var onPickerCancel: (() -> Void)? = nil
    var onExtractStamps: ((UIImage) -> Void)? = nil
    var onUseAsStamp: ((UIImage) -> Void)? = nil
    var initialHistoryIndex: Int? = nil
    @Environment(\.dismiss) var dismiss
    @State private var selectedColor: Color
    @State private var wipSelectedIndex: Int? = nil
    @State private var recentColors: [Color] = RecentCanvasColors.load()
    @State private var showColorPicker = false
    @State private var pickerColor: Color = .white
    @ObservedObject private var history = BackgroundPhotoHistory.shared

    init(currentColor: Color, onSelectColor: @escaping (Color) -> Void, onPickPhoto: (() -> Void)? = nil,
         onPreviewPhoto: ((UIImage) -> Void)? = nil, onGoToEffects: ((Int) -> Void)? = nil,
         onApply: ((Int) -> Void)? = nil, onPickerCancel: (() -> Void)? = nil,
         onExtractStamps: ((UIImage) -> Void)? = nil, onUseAsStamp: ((UIImage) -> Void)? = nil,
         initialHistoryIndex: Int? = nil) {
        self.currentColor = currentColor
        self.onSelectColor = onSelectColor
        self.onPickPhoto = onPickPhoto
        self.onPreviewPhoto = onPreviewPhoto
        self.onGoToEffects = onGoToEffects
        self.onApply = onApply
        self.onPickerCancel = onPickerCancel
        self.onExtractStamps = onExtractStamps
        self.onUseAsStamp = onUseAsStamp
        self.initialHistoryIndex = initialHistoryIndex
        _selectedColor = State(initialValue: currentColor)
        _wipSelectedIndex = State(initialValue: initialHistoryIndex)
    }


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {

                    // MARK: Color row (top)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            Button {
                                pickerColor = selectedColor
                                showColorPicker = true
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(UIColor.secondarySystemBackground))
                                        .frame(width: 42, height: 42)
                                        .overlay(Circle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(.primary)
                                }
                            }
                            .colorPickerSheet(isPresented: $showColorPicker, color: $pickerColor) { newColor in
                                recentColors = RecentCanvasColors.add(newColor)
                                selectedColor = newColor
                                onSelectColor(newColor)
                                dismiss()
                            }
                            ForEach(recentColors, id: \.self) { color in
                                ColorSwatchView(color: color, size: 42,
                                                isSelected: color.isApproximatelyEqual(to: selectedColor))
                                    .shadow(color: .black.opacity(0.1), radius: 3)
                                    .onTapGesture {
                                        selectedColor = color
                                        onSelectColor(color)
                                        dismiss()
                                    }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                    }

                    Divider().padding(.horizontal, 20).padding(.bottom, 8)

                    let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                    ScrollViewReader { proxy in
                    LazyVGrid(columns: cols, spacing: 10) {
                        // Plus cell — browse camera roll
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                onPickPhoto?()
                            }
                        } label: {
                            GeometryReader { geo in
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.purple.opacity(0.08))
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.purple.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [4]))
                                    Image(systemName: "plus")
                                        .font(.system(size: 28))
                                        .foregroundColor(.purple)
                                }
                                .frame(width: geo.size.width, height: geo.size.width)
                            }
                            .aspectRatio(1, contentMode: .fit)
                        }

                        // Recent background thumbnails — tap goes straight to Effects
                        ForEach(history.thumbnails.indices, id: \.self) { i in
                            GeometryReader { geo in
                                Button {
                                    let img = history.fullImage(at: i) ?? history.thumbnails[i]
                                    onPreviewPhoto?(img)
                                    onGoToEffects?(i)
                                } label: {
                                    Image(uiImage: history.thumbnails[i])
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geo.size.width, height: geo.size.width)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(Color.gray.opacity(0.2), lineWidth: 0.5)
                                        )
                                }
                                .contextMenu {
                                    Button {
                                        let img = history.fullImage(at: i) ?? history.thumbnails[i]
                                        onUseAsStamp?(img)
                                    } label: {
                                        Label("Use as Stamp", systemImage: "rectangle.stack.badge.plus")
                                    }
                                    Button {
                                        let img = history.fullImage(at: i) ?? history.thumbnails[i]
                                        onExtractStamps?(img)
                                    } label: {
                                        Label("Extract Objects", systemImage: "wand.and.stars")
                                    }
                                    Button("Remove", role: .destructive) {
                                        history.remove(at: i)
                                    }
                                }
                            }
                            .aspectRatio(1, contentMode: .fit)
                            .id(i)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .onAppear {
                        if let idx = initialHistoryIndex {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                    } // ScrollViewReader
                }
        }
        .navigationTitle("Background")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Cancel") {
                    onPickerCancel?()
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Pen Studio

/// Groups PenType cases into a handful of tabs so the picker can keep growing
/// without re-tuning grid column counts / card sizes every time a pen is
/// added (see the old 6-column-grid comment history in PenStudioSheet for how
/// much churn that caused — a new pen just gets appended to its category's
/// array now, no layout math involved).
///
/// There used to be a 4th "Dual Tone" category with its own dedicated
/// sub-picker UI — removed. Whether a pen needs a second color turned out to
/// be an orthogonal property (see PenType.usesSecondColor), not a visual
/// category: several of the old Dual Tone sub-styles are visually just as
/// much "Pattern" or "Basic" pens as anything already living there (Confetti/
/// Splatter already proved this — both use colorB internally while filed
/// under Pattern the whole time). Categories are purely about the kind of
/// mark now; color count shows up as a contextual second-color row in the
/// sheet whenever the selected pen needs one, regardless of tab.
enum PenCategory: Hashable {
    case basic, paint, pattern

    var displayName: String {
        switch self {
        case .basic:    return "Basic"
        case .paint:    return "Paint"
        case .pattern:  return "Pattern"
        }
    }

    var icon: String {
        switch self {
        case .basic:    return "pencil"
        case .paint:    return "paintpalette"
        case .pattern:  return "square.grid.2x2"
        }
    }
}

struct CategoryTabChip: View {
    let category: PenCategory
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: category.icon).font(.system(size: 13))
            Text(category.displayName).font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(isSelected ? Color.purple : Color(UIColor.secondarySystemBackground))
        .foregroundColor(isSelected ? .white : .primary)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(isSelected ? Color.clear : Color.gray.opacity(0.25), lineWidth: 1)
        )
    }
}

struct PenStudioSheet: View {
    @Binding var penType: PenType
    @Binding var colorB: Color
    // Read-only — the preview should reflect whatever the canvas's actual
    // current pen color is, but Pen Studio has no reason to ever change it
    // itself, so this is a plain value, not a Binding.
    let currentColor: Color
    @Environment(\.dismiss) var dismiss

    @State private var recentColors: [Color] = RecentColors.load()
    @State private var recentColorsB: [Color] = RecentColors.load()
    @State private var showColorBPicker = false
    @State private var selectedCategory: PenCategory = .basic

    // Pens grouped by category — see PenCategory's doc comment above for why,
    // and for why the former Dual Tone styles are redistributed here rather
    // than living in their own tab. Adding a new pen is just appending it to
    // the right array here; no grid/column math to re-tune. categoryOrder
    // controls tab display order (dictionaries have no stable order of
    // their own).
    private let penCategories: [PenCategory: [PenType]] = [
        .basic:   [.pencil, .ink, .marker, .chalk, .calligraphy, .neon,
                   .gradient, .alternating, .reactive, .rainbow],
        .paint:   [.brush, .watercolor, .spray, .airbrush, .smoke,
                   .split, .trim, .tube],
        // Ordered by most-often-used per direct instruction. Bubble and Stars
        // weren't in that list — appended at the end rather than dropped, so
        // neither pen disappears from the picker; move them wherever they
        // should actually rank whenever that's decided.
        .pattern: [.braid, .hairy, .thorns, .vine, .ladder, .chain,
                   .splatter, .confetti, .hearts, .sparkle, .dotted, .dashed,
                   .bubble, .stars]
    ]
    private let categoryOrder: [PenCategory] = [.basic, .paint, .pattern]
    // Stable anchor tagged on an invisible leading spacer in the pen-card
    // row, so switching to a tab where the selected pen ISN'T present can
    // explicitly reset the row back to its start — otherwise the ScrollView
    // just keeps whatever raw scroll offset was left over from the
    // previously-viewed tab (nothing resets it on its own), which read as
    // "the new tab scrolled to the same spot the old one was on" even
    // though nothing in it is actually selected.
    private let penRowStartID = "penRowStart"

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {

                    // MARK: Category tabs
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(categoryOrder, id: \.self) { cat in
                                CategoryTabChip(category: cat, isSelected: selectedCategory == cat)
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.2)) { selectedCategory = cat }
                                    }
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // MARK: Selected category content — same card grid for every
                    // tab now; there's no longer a special-cased Dual Tone branch.
                    // Wrapped in its own ScrollViewReader (mirrors the pen-color
                    // row's own scroll-to-start pattern below) so the currently
                    // selected pen scrolls into view instead of leaving it
                    // selected-but-invisible off to the right on reopen.
                    ScrollViewReader { penRowProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                // Invisible leading anchor — see penRowStartID's
                                // doc comment above for why this exists.
                                Color.clear.frame(width: 0, height: 0).id(penRowStartID)
                                ForEach(penCategories[selectedCategory] ?? [], id: \.displayName) { pen in
                                    PenTypeCard(pen: pen, isSelected: penType == pen)
                                        .id(pen.displayName)
                                        .onTapGesture {
                                            penType = pen
                                            UserDefaults.standard.set(pen.displayName.lowercased(), forKey: "lastPenTypeName")
                                        }
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 4)
                        }
                        // A single .task(id:) replaces the previous separate
                        // .onAppear + .onChange(of: selectedCategory) pair —
                        // those two each independently deferred their own
                        // scrollTo via DispatchQueue.main.async, and could
                        // both end up queued (row's own onAppear firing before
                        // the sheet's outer .onAppear has corrected
                        // selectedCategory, then onChange firing again a
                        // moment later once it does). Two scrollTo calls
                        // landing close together — one aimed at a not-yet-
                        // correct target — could cut the real scroll short,
                        // which is what left Stars (last card in a long row)
                        // only partway into view instead of fully revealed.
                        // .task(id: selectedCategory) runs once on first
                        // appearance AND automatically cancels + restarts
                        // whenever selectedCategory changes — so there's only
                        // ever one in-flight scroll attempt at a time, never
                        // two racing. The short sleep gives SwiftUI a moment
                        // to finish laying out this category's cards (and to
                        // let a fast follow-up category change cancel this
                        // attempt via Task.isCancelled) before scrollPenRow
                        // reads the CURRENT selectedCategory/penType and
                        // scrolls — not a stale snapshot from whenever the
                        // task started.
                        .task(id: selectedCategory) {
                            // 0.5s clears the sheet's own presentation-slide-up
                            // transition (a standard iOS sheet present animation runs
                            // ~0.3-0.35s) before scrollTo runs — at the original 0.08s,
                            // scrollTo was landing mid-transition, before the
                            // ScrollView's real on-screen geometry had settled, and
                            // silently doing nothing visible even though it was firing
                            // with the correct target (confirmed via temporary
                            // [penscroll] diagnostic logging, since removed). Paired
                            // with the withAnimation(.none) wrap in scrollPenRow.
                            try? await Task.sleep(nanoseconds: 500_000_000) // 0.5s
                            guard !Task.isCancelled else { return }
                            scrollPenRow(penRowProxy)
                        }
                    }

                    // MARK: Second color — contextual, not a category. Shows up
                    // under any pen (in any tab) that actually uses colorB, per
                    // PenType.usesSecondColor. This is what replaces the old
                    // dedicated Dual Tone sub-picker.
                    if penType.usesSecondColor {
                        secondColorContent
                    }

                    // Live preview
                    PenPreviewStrip(penType: penType, color: currentColor, colorB: colorB)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 32)
                }
                .padding(.top, 20)
            }
            .navigationTitle("Pen Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                // Land on whichever tab the current pen actually belongs to,
                // not always Basic — reopening Pen Studio on, say, Watercolor
                // should show the Texture tab already selected.
                selectedCategory = categoryFor(penType)
                // Ensure colorB appears selected in the recent list —
                // it may not be there if it was loaded from the legacy index key
                // or set before the RecentColors system existed.
                if !recentColorsB.contains(where: { $0.isApproximatelyEqual(to: colorB) }) {
                    recentColorsB = RecentColors.add(colorB)
                }
            }
        }
        // Content is shorter now than the old multi-row grid in every case —
        // even when the second-color row is showing, since the grid itself no
        // longer sits above a separate sub-picker. Estimated, not yet confirmed
        // on a real device (see standing caveat elsewhere in this file's
        // history) — worth a real look to see if either detent needs nudging.
        // Keyed on the selected pen needing a second color now, not on which
        // category tab is active — the old Dual Tone tab no longer exists, but
        // a pen using colorB (in any tab) still needs the taller detent.
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad
            ? [.height(penType.usesSecondColor ? 480 : 400), .large]
            : (penType.usesSecondColor ? [.fraction(0.62), .large] : [.fraction(0.52), .large]))
        .frame(minHeight: UIDevice.current.userInterfaceIdiom == .pad ? (penType.usesSecondColor ? 480 : 400) : 0)
        .animation(.easeInOut(duration: 0.2), value: selectedCategory)
        .animation(.easeInOut(duration: 0.2), value: penType.usesSecondColor)
    }

    @ViewBuilder
    private var secondColorContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Second Color")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    Button { showColorBPicker = true } label: {
                        ZStack {
                            Circle().fill(Color(UIColor.secondarySystemBackground))
                                .frame(width: 36, height: 36)
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 24))
                                .foregroundColor(.blue)
                        }
                    }
                    .colorPickerSheet(isPresented: $showColorBPicker, color: $colorB) { picked in
                        recentColorsB = RecentColors.add(picked)
                        colorB = picked
                        saveColorB(picked)
                    }
                    ForEach(recentColorsB, id: \.self) { color in
                        ColorSwatchView(color: color, size: 36,
                                        isSelected: colorB.isApproximatelyEqual(to: color),
                                        selectionColor: .purple)
                            .shadow(color: .black.opacity(0.08), radius: 2)
                            .onTapGesture {
                                // No reorder on select — same reasoning as colorCircle above.
                                // Reorders only when actually used to draw (onStrokeCommitted).
                                colorB = color
                                saveColorB(color)
                            }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func saveColorB(_ color: Color) {
        if let uic = UIColor(color) as UIColor? {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            uic.getRed(&r, green: &g, blue: &b, alpha: &a)
            UserDefaults.standard.set([Double(r), Double(g), Double(b), Double(a)], forKey: "dualToneColorB_rgba")
        }
    }

    private func categoryFor(_ pen: PenType) -> PenCategory {
        for cat in categoryOrder {
            if let pens = penCategories[cat], pens.contains(pen) {
                return cat
            }
        }
        return .basic
    }

    /// Centers the currently selected pen if it belongs to whichever tab is
    /// showing right now — otherwise resets the row back to its start. The
    /// "else reset" half is what a plain scrollTo-the-selected-pen alone was
    /// missing: without it, switching to a tab that doesn't contain the
    /// selected pen just leaves the ScrollView sitting at whatever offset the
    /// PREVIOUS tab happened to be scrolled to, which read as the new tab
    /// scrolling to "the same spot" even though nothing in it is selected.
    private func scrollPenRow(_ proxy: ScrollViewProxy) {
        let inCategory = (penCategories[selectedCategory] ?? []).contains(penType)
        // withAnimation(.none) deliberately wraps both scrollTo calls — the
        // sheet's own `.animation(.easeInOut(duration: 0.2), value:
        // selectedCategory)` modifier (declared on PenStudioSheet's root)
        // ambiently wraps ANY state-driven change made while it's active,
        // including a ScrollViewReader's scrollTo — same failure class
        // already solved once in this codebase for StampMagicMenu's first-
        // drag-after-open freeze ("inherited SwiftUI animation context...
        // fixed with withAnimation(.none)"). Forcing .none here removes
        // scrollTo from that ambient transaction so it can't be silently
        // absorbed/cancelled by a competing animation. Confirmed working on
        // device together with the 0.5s task delay above.
        withAnimation(.none) {
            if inCategory {
                proxy.scrollTo(penType.displayName, anchor: .center)
            } else {
                proxy.scrollTo(penRowStartID, anchor: .leading)
            }
        }
    }
}

struct PenTypeCard: View {
    let pen: PenType
    let isSelected: Bool

    // Sized for a per-category horizontal scroll row (was a fixed 6-column
    // grid holding all pens at once) — only ~4-5 cards are visible at a
    // time now, so there's room to size up rather than keep shrinking icon/
    // label every time a pen is added. Fixed width keeps cards a consistent
    // size regardless of label length ("Watercolor"/"Calligraphy" vs "Ink").
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? Color.purple.opacity(0.12) : Color(UIColor.secondarySystemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(isSelected ? Color.purple : Color.clear, lineWidth: 2)
                    )
                    .frame(width: 72, height: 72)

                Image(systemName: pen.icon)
                    .font(.system(size: 28, weight: .light))
                    .foregroundColor(isSelected ? .purple : .primary)
            }
            Text(pen.displayName)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? .purple : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: 78)
    }
}


struct PenPreviewStrip: View {
    let penType: PenType
    let color: Color
    let colorB: Color

    private func previewLine(in size: CGSize) -> DrawingLine {
        let w = size.width, h = size.height
        let points = stride(from: 0.0, through: 1.0, by: 0.03).map { t in
            CGPoint(x: w * (0.08 + 0.84 * t),
                    y: h * (0.5 + 0.28 * sin(t * .pi * 2)))
        }
        return DrawingLine(
            points: Array(points),
            widths: (0..<points.count).map { _ in CGFloat(12) },
            color: color,
            lineWidth: 12,
            isEraser: false,
            penType: penType,
            colorB: colorB,
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Preview")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)

            GeometryReader { geo in
                Canvas { context, size in
                    let line = previewLine(in: size)
                    renderLine(line, in: &context, canvasColor: .white)
                }
                .background(Color(UIColor.systemBackground))
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.2), lineWidth: 1))
                .frame(height: geo.size.height)
            }
            .frame(height: 72)
        }
    }
}

// MARK: - Draw Screen

/// Wraps ImagePickerView with a callback instead of a binding, for canvas background use
struct ImagePickerCallback: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
    @Environment(\.dismiss) var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .photoLibrary
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ImagePickerCallback
        init(_ parent: ImagePickerCallback) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                // Cap to the same 1600px-longest-side convention already used everywhere
                // else images enter this app (BackgroundPhotoHistory's own recents cache,
                // stamp extraction) — this was the one place a fresh photo-library image
                // skipped that cap and got embedded/JPEG-encoded at native camera
                // resolution (often 3000-4000px+), needlessly bloating both live memory
                // use and .skadoodle file size for no visible quality benefit at the
                // canvas's actual on-screen size.
                parent.onPick(img.downsampled(toMaxDimension: 1600))
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Module-level stamp hit test (shared by canvas tap gesture and WindowPinchView)
private var _stampHitImageCache: [String: UIImage] = [:]

func stampHitTest(stamp: PlacedStamp, canvasPt: CGPoint) -> Bool {
    let halfDiag = hypot(stamp.displayWidth, stamp.displayHeight) / 2
    let dist = hypot(stamp.position.x - canvasPt.x, stamp.position.y - canvasPt.y)
    guard dist <= halfDiag else { return false }

    if stamp.isTextStamp && stamp.textBgColor == .clear {
        let dx = canvasPt.x - stamp.position.x
        let dy = canvasPt.y - stamp.position.y
        let angle = -stamp.rotation * .pi / 180
        let lx = dx * cos(angle) - dy * sin(angle) + stamp.displayWidth / 2
        let ly = dx * sin(angle) + dy * cos(angle) + stamp.displayHeight / 2
        return lx >= 0 && ly >= 0 && lx <= stamp.displayWidth && ly <= stamp.displayHeight
    }

    let hitImage: UIImage?
    if let inline = stamp.inlineImage {
        hitImage = inline
    } else if let customId = stamp.customImageId,
              let customStamp = CustomStampManager.shared.stamps.first(where: { $0.id == customId }) {
        hitImage = customStamp.image
    } else if let text = stamp.stampText {
        let hasBg = stamp.textBgColor != .clear
        let dw = stamp.displayWidth, dh = stamp.displayHeight
        let key = "txt_\(text.hashValue)_\(stamp.fontName ?? "system")_\(Int(dw))x\(Int(dh))_\(hasBg)"
        if let cached = _stampHitImageCache[key] {
            hitImage = cached
        } else {
            let fontSize = stamp.stampWidth > 0 ? stamp.size : fitTextFontSize(text: text, stampSize: dw, baseFontId: stamp.fontName)
            let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = hasBg
            let img = UIGraphicsImageRenderer(size: CGSize(width: dw, height: dh), format: fmt).image { _ in
                if hasBg {
                    UIColor(stamp.textBgColor).setFill()
                    UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: dw, height: dh), cornerRadius: 8).fill()
                }
                let font = TextStampFont.font(forId: stamp.fontName, style: stamp.fontStyle).withSize(fontSize)
                let nsAlign: NSTextAlignment = stamp.textAlignment == "left" ? .left : stamp.textAlignment == "right" ? .right : .center
                let para = NSMutableParagraphStyle(); para.alignment = nsAlign; para.lineBreakMode = .byClipping
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(stamp.textColor), .paragraphStyle: para]
                let str = text as NSString
                let br = str.boundingRect(with: CGSize(width: dw - 20, height: dh - 10),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
                str.draw(with: CGRect(x: 10, y: (dh - br.height) / 2, width: dw - 20, height: br.height),
                         options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            }
            _stampHitImageCache[key] = img; hitImage = img
        }
    } else {
        let key = "\(stamp.emoji)_\(Int(stamp.size))"
        if let cached = _stampHitImageCache[key] {
            hitImage = cached
        } else {
            let s = stamp.size
            let fmt = UIGraphicsImageRendererFormat(); fmt.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: fmt).image { _ in
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: s * 0.85)]
                let str = stamp.emoji as NSString
                let sz = str.size(withAttributes: attrs)
                str.draw(at: CGPoint(x: (s - sz.width) / 2, y: (s - sz.height) / 2), withAttributes: attrs)
            }
            _stampHitImageCache[key] = img; hitImage = img
        }
    }

    guard let img = hitImage, let cgImage = img.cgImage else { return true }

    let dx = canvasPt.x - stamp.position.x
    let dy = canvasPt.y - stamp.position.y
    let angle = -stamp.rotation * .pi / 180
    let lx = dx * cos(angle) - dy * sin(angle) + stamp.displayWidth / 2
    let ly = dx * sin(angle) + dy * cos(angle) + stamp.displayHeight / 2
    let imgW = CGFloat(cgImage.width), imgH = CGFloat(cgImage.height)
    let dw2 = stamp.displayWidth, dh2 = stamp.displayHeight
    let scale = min(dw2 / imgW, dh2 / imgH)
    let fitW = imgW * scale, fitH = imgH * scale
    let offX = (dw2 - fitW) / 2, offY = (dh2 - fitH) / 2
    guard lx >= offX, ly >= offY, lx < offX + fitW, ly < offY + fitH else { return false }
    let px = Int((lx - offX) / fitW * imgW)
    let pyUI = Int((ly - offY) / fitH * imgH)
    let pyCG = Int(imgH) - pyUI - 1
    guard px >= 0, pyCG >= 0, px < Int(imgW), pyCG < Int(imgH) else { return false }
    var pixel = [UInt8](repeating: 0, count: 4)
    guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
    ctx.draw(cgImage, in: CGRect(x: -CGFloat(px), y: -CGFloat(pyCG), width: imgW, height: imgH))
    return pixel[3] > 25
}

/// Run Vision instance segmentation on `image` and return each extracted object
/// paired with its origin in the source image's point coordinates.
/// Used by extractDrawingLayerAsStamp to position stamps at their original canvas location.
func extractObjectsWithOrigins(from image: UIImage) async -> [(image: UIImage, origin: CGPoint)] {
    let normalized = image.normalizedOrientation()
    guard let cgImage = normalized.cgImage else { return [] }
    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
        guard let result = request.results?.first else { return [] }
        var found: [(image: UIImage, origin: CGPoint)] = []
        for index in result.allInstances {
            let maskHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            guard let maskBuffer = try? result.generateScaledMaskForImage(
                    forInstances: IndexSet([index]), from: maskHandler) else { continue }
            let maskCI = CIImage(cvPixelBuffer: maskBuffer)
            let originalCI = CIImage(cgImage: cgImage)
            let filter = CIFilter.blendWithMask()
            filter.inputImage = originalCI
            filter.maskImage = maskCI
            filter.backgroundImage = CIImage.empty()
            guard let output = filter.outputImage else { continue }
            let ctx = CIContext()
            guard let rendered = ctx.createCGImage(output, from: output.extent) else { continue }
            let full = UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
            if let (cropped, origin) = full.croppedToContentWithOrigin() {
                found.append((image: cropped, origin: origin))
            }
        }
        return found
    } catch {
        return []
    }
}

/// Returns the topmost stamp hit at canvasPt, respecting visual z-order from layerOrder.
/// layerOrder is bottom-first (last = topmost), so we iterate reversed().
func topmostStampHit(at pt: CGPoint, layerOrder: [LayerEntry], stamps: [PlacedStamp]) -> PlacedStamp? {
    for entry in layerOrder.reversed() {
        guard case .stamp(let sid) = entry,
              let s = stamps.first(where: { $0.id == sid }) else { continue }
        if stampHitTest(stamp: s, canvasPt: pt) { return s }
    }
    return nil
}

struct LayerOpacitySheet: View {
    let targetId: UUID?
    @Binding var drawingLayers: [DrawingLayer]
    @Binding var placedStamps: [PlacedStamp]
    let pushSnapshot: () -> Void

    @State private var sliderValue: Double = 1.0
    @State private var snapshotPushed: Bool = false

    private var currentOpacity: Double {
        if let id = targetId {
            if let idx = drawingLayers.firstIndex(where: { $0.id == id }) {
                return drawingLayers[idx].opacity
            } else if let idx = placedStamps.firstIndex(where: { $0.id == id }) {
                return placedStamps[idx].opacity
            }
        }
        return 1.0
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Layer Opacity")
                .font(.headline)
                .padding(.top, 20)
            HStack {
                Text("0%").font(.caption).foregroundColor(.secondary)
                Slider(value: $sliderValue, in: 0...1) { editing in
                    if editing && !snapshotPushed {
                        pushSnapshot()
                        snapshotPushed = true
                    }
                }
                Text("100%").font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 24)
            Text("\(Int(sliderValue * 100))%")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
        }
        .onAppear {
            sliderValue = currentOpacity
            snapshotPushed = false
        }
        .onChange(of: sliderValue) { newVal in
            guard let id = targetId else { return }
            if let idx = drawingLayers.firstIndex(where: { $0.id == id }) {
                drawingLayers[idx].opacity = newVal
            } else if let idx = placedStamps.firstIndex(where: { $0.id == id }) {
                placedStamps[idx].opacity = newVal
            }
        }
    }
}

struct DrawScreen: View {
    @EnvironmentObject var store: SnoodleStore
    @Binding var isPresented: Bool
    @Binding var selectedTab: Int
    @Binding var entryToEdit: SnoodleEntry?
    // True only when this session was opened via TodayTab's "Open Canvas" — sets
    // the "Submit to Today's Challenge" toggle's default. See ContentView.
    @Binding var dailySubmitIntent: Bool

    // Drawing layers — new interleaved layer architecture.
    // The active layer is always the last .drawing entry in layerOrder.
    private static let _initialLayerId = UUID()
    @State private var drawingLayers: [DrawingLayer] = []
    @State private var layerOrder: [LayerEntry] = []
    @State private var currentLine: DrawingLine? = nil   // live preview during active stroke

    #if DEBUG
    // Live Apple Pencil pressure readout — for calibrating how much force the current pressure
    // curve actually needs. Fed by DrawingCanvas.onPencilPressureDebug (DrawingEngine.swift).
    // Session min/max persists for the life of this screen so light vs. hard presses can be
    // compared; tapping the HUD resets it. DEBUG-only, never compiles into a shipped build.
    @State private var debugPressure: CGFloat = 0
    @State private var debugWidthScale: CGFloat = 0
    @State private var debugSessionMin: CGFloat = 1
    @State private var debugSessionMax: CGFloat = 0
    #endif

    @State private var lineWidth: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "lastLineWidth") == 0 ? 4 : UserDefaults.standard.double(forKey: "lastLineWidth"))
    @State private var otherWidth: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "lastEraserWidth") == 0 ? 20 : UserDefaults.standard.double(forKey: "lastEraserWidth"))
    @State private var isEraser: Bool = false
    // v1 voice commands — experimental, see CLAUDE.md. Exact-word matching only.
    @StateObject private var voiceCommands = VoiceCommandManager()
    // v1 live face canvas — experimental, "draw live on your own face." Off
    // by default, same reasoning as voiceCommands: an opt-in toggle rather
    // than requesting the camera the instant DrawScreen opens. Now paints —
    // strokes/erasing hit-test into the live mesh and land in its UV space
    // (see LiveFaceCanvasView/LiveFaceCanvasPaint), not the flat canvas grid,
    // so ink rides along with the face as it moves. Stamps-on-mesh is a
    // deliberately separate, later problem — see LiveFaceCanvasPaint.swift's
    // header for why.
    @StateObject private var liveFaceCanvas = LiveFaceCanvasTracker()
    @State private var isLiveFaceCanvasEnabled = false
    /// Aug 16, second pass: Eddie's "suspend camera updating but let you draw
    /// on that static mesh" idea — freezes the tracked mesh's shape/pose so
    /// drawing doesn't mean chasing a moving face. Reset to false whenever
    /// face mode itself toggles off (see the face-mode button below), so
    /// re-entering face mode always starts live, not still frozen from last
    /// time. See LiveFaceCanvasView.isMeshFrozen for the actual mechanism.
    @State private var isFaceMeshFrozen = false
    /// Bumped by the Clear button while face mode is active — see that
    /// button below and LiveFaceCanvasView.clearToken/Coordinator.clearPaint().
    @State private var faceCanvasClearToken = 0
    /// Aug 16, stamps-on-mesh v1: set when the stamp picker (StampToolButton,
    /// below) is used while face mode is active — instead of placing a real
    /// PlacedStamp at canvas center like the flat canvas does (autoPlaceStamp),
    /// the picker just records what was picked and the NEXT tap on the mesh
    /// bakes it into the live paint texture there, the same way a pen stroke
    /// does. Exactly one of these two is ever set at a time (emoji vs. a
    /// custom/photo/doodle image) — see the onPlace closure at the
    /// StampToolButton call site. Cleared either by LiveFaceCanvasView after
    /// placing (Coordinator.onStampPlaced) or by the Cancel button on the
    /// "tap your face to place it" banner.
    @State private var pendingFaceStampEmoji: String? = nil
    @State private var pendingFaceStampImage: UIImage? = nil
    /// Aug 16, stamps-on-mesh sizing fix: Eddie — "we cant size them so they
    /// end up smal stamps on the mask." Every stamp was baking in at a
    /// hardcoded fraction of the texture (FaceLiveTexture.stampImage's
    /// sizeFraction default), no user control at all. This is a fraction of
    /// the full texture (same units stampImage already takes), adjustable
    /// via pinch on the preview in the pending-stamp banner below — persists
    /// across placements (like lineWidth/selectedStamp) rather than
    /// resetting each time, so picking a size once carries forward.
    @State private var pendingFaceStampSizeFraction: CGFloat = 0.30
    /// Live in-progress pinch delta on top of pendingFaceStampSizeFraction —
    /// see faceStampSizeGesture below. 1.0 = no change yet this gesture.
    @GestureState private var pendingFaceStampPinchDelta: CGFloat = 1.0

    /// Keeps a pinched stamp size from going invisibly small or comically
    /// larger than the mesh itself. 0.08 ≈ a small accent stamp, 0.7 ≈
    /// covers most of the face — both first guesses, worth tuning once seen
    /// next to a real face on device, same as every other size constant in
    /// this feature.
    private func clampedStampSizeFraction(_ raw: CGFloat) -> CGFloat {
        min(max(raw, 0.08), 0.7)
    }

    /// Pinch-to-resize for the pending face stamp preview. `.updating` drives
    /// the live preview size during the gesture (see livePreviewFraction
    /// above) without touching the persisted value; `.onEnded` is what
    /// actually commits the new size to pendingFaceStampSizeFraction, so it
    /// carries forward to the next stamp too, same as lineWidth does for pen
    /// strokes.
    private var faceStampSizeGesture: some Gesture {
        MagnificationGesture()
            .updating($pendingFaceStampPinchDelta) { value, state, _ in
                state = value
            }
            .onEnded { value in
                pendingFaceStampSizeFraction = clampedStampSizeFraction(pendingFaceStampSizeFraction * value)
            }
    }
    /// Currently-showing category readout (nil = none showing). Eddie's model: every
    /// categorized word is either a category title or one of its options — saying either one
    /// shows the SAME thing, that category's name plus its full option list, differing only in
    /// whether a specific option is highlighted (bare category word = none; a specific option
    /// = that one). See handleVoiceCommand's guard clause and voiceStatusStrip below.
    /// Deliberately no auto-dismiss timer: Eddie's explicit correction — "if i say tools im
    /// looking for a tool or i want to see all my options," so it needs to stay up for as
    /// long as he's actually reading it, not vanish on an arbitrary clock. Persists until
    /// superseded by a new categorized command (replaces it) or an uncategorized command fires
    /// (clears it, see the guard clause's else branch). An unrecognized utterance no longer
    /// touches this at all — per Eddie's later correction ("if its not recognized dont do
    /// anything... just leave the last thing there"), that instead shows a temporary overlay
    /// (see voiceUnrecognizedFlashText below) on TOP of whatever this is, then goes away on
    /// its own, restoring this underneath, unchanged.
    ///
    /// Defaults to showing Tools (not nil) — Eddie's ask: this whole tap-through menu is
    /// genuinely useful on its own, independent of the mic ever being turned on ("have that
    /// menu come up automatically, even if i dont hit the mic button"), so it should just
    /// always be there to browse/tap through from the moment the screen appears, coexisting
    /// with the app's regular buttons rather than requiring voice mode first.
    @State private var voiceMenuDisplay: (category: VoiceCommandManager.VoiceMenuCategory, categoryKey: String, highlightedToken: String?)? = {
        guard let tools = VoiceCommandManager.voiceMenuCategories["menuTools"] else { return nil }
        return (category: tools, categoryKey: "menuTools", highlightedToken: nil)
    }()
    /// Non-nil while a "heard but not recognized" flash is showing — captures what was heard
    /// at the moment it fired, since voiceCommands.lastHeardText keeps moving as new sessions
    /// start. Auto-clears after a few seconds (see the onChange below) — the ONLY timer-based
    /// auto-dismiss left in this system, deliberately, since Eddie's "no auto-dismiss" ruling
    /// was specifically about voiceMenuDisplay (an intentional, actively-read menu), not this
    /// (a passive, transient "that didn't register" notice).
    @State private var voiceUnrecognizedFlashText: String? = nil
    /// Stale-timer guard for the flash's dismiss — same pattern as VoiceCommandManager's own
    /// sessionToken, so an old dismiss timer can't clear a NEWER flash that started after it
    /// (e.g. two unrecognized utterances a couple seconds apart).
    @State private var voiceUnrecognizedFlashToken: Int = 0
    @State private var showLayersPanel: Bool = false
    @State private var userSelectedLayerId: UUID? = nil
    /// True only when the user has explicitly tapped a drawing layer chip in the panel.
    /// Cleared on stamp placement and canvas tap so the next draw creates a new layer above any top stamp.
    @State private var explicitLayerSelection: Bool = false
    /// Debounce task for periodic auto-save to current.skadoodle.
    @State private var autoSaveTask: Task<Void, Never>? = nil
    /// Tracks what the last committed stroke was, so pen↔eraser switches can auto-split layers.
    @State private var lastStrokeWasEraser: Bool = false
    /// When set, onBeforeDraw inserts the new drawing layer just above this stamp id
    /// instead of appending to the top of the stack.
    @State private var pendingInsertAboveStampId: UUID? = nil
    @State private var layersPanelOffset: CGSize = .zero
    @State private var layersPanelBaseOffset: CGSize = .zero
    @State private var chipSwipeOffsets: [UUID: CGFloat] = [:]
    @State private var hiddenLayerIds: Set<UUID> = []
    @State private var isExtractingLayer: Bool = false
    @State private var opacityTargetId: UUID? = nil
    @State private var showOpacitySheet: Bool = false
    @State private var isGeneratingCaption: Bool = false
    @State private var showRestoreAlert: Bool = false
    @State private var showLegacyImportBanner: Bool = false
    @State private var canvasSize: CGSize = CGSize(width: 300, height: 300)
    @State private var undoStack: [CanvasSnapshot] = []
    @State private var redoStack: [CanvasSnapshot] = []
    @AppStorage("lastPenColorIndex") private var selectedColorIndex: Int = 0
    @State private var recentColors: [Color] = RecentColors.load()
    // Bumped whenever recentColors reorders due to actual use (onStrokeCommitted) so the
    // pen-color ScrollView can auto-scroll back to the start — the promoted color(s) always
    // land within the first slot or two, but the row itself doesn't know to follow them there.
    @State private var colorRowScrollTrigger: Int = 0
    private let colorRowStartID = "penColorRowStart"
    @State private var showPenColorPicker = false
    @State private var penPickerColor: Color = .black
    @State private var selectedCanvasColor: Color = RecentCanvasColors.loadSelected()
    @State private var recentCanvasColors: [Color] = RecentCanvasColors.load()
    @State private var showCanvasColorPicker = false
    @State private var canvasColorPickerColor: Color = .white

    // Result card state
    @State private var showResultCard: Bool = false
    @State private var resultCaption: String = ""
    @State private var resultKeywords: [String] = []
    @State private var resultImage: UIImage? = nil
    @State private var isEditingCaption: Bool = false
    @State private var aiFailed: Bool = false
    @FocusState private var captionFocused: Bool

    // "WHAT IF?" experimental state — see CLAUDE.md for the product rationale.
    // Deliberately NOT persisted (no save/restore) and NOT wired into
    // handleDone/the result card: this is a standalone provocation loop that
    // sits alongside normal drawing, per the "don't redesign the drawing
    // screen" constraint this feature shipped under.
    @State private var showWhatIfCards: Bool = false
    @State private var isLoadingWhatIf: Bool = false
    @State private var whatIfSuggestions: [String] = []
    @State private var selectedWhatIfIdea: String? = nil

    var currentColor: Color { selectedColorIndex < recentColors.count ? recentColors[selectedColorIndex] : .black }
    var canvasColor: Color { selectedCanvasColor }

    // MARK: - Layer helpers

    /// ID of the topmost drawing layer (active layer for new strokes).
    var activeDrawingLayerId: UUID? {
        // If the user explicitly selected a drawing layer, use it (if still in layerOrder)
        if let selected = userSelectedLayerId,
           layerOrder.contains(where: { if case .drawing(let id) = $0 { return id == selected } else { return false } }) {
            return selected
        }
        // Default: topmost drawing layer
        for entry in layerOrder.reversed() {
            if case .drawing(let id) = entry { return id }
        }
        return nil
    }

    /// Index into drawingLayers[] of the active layer.
    var activeDrawingLayerIndex: Int {
        guard let id = activeDrawingLayerId else { return 0 }
        return drawingLayers.firstIndex(where: { $0.id == id }) ?? 0
    }

    /// All visible lines flattened (used for BackgroundEditorView preview). Respects hidden layers.
    var allDrawingLines: [DrawingLine] { drawingLayers.filter { !hiddenLayerIds.contains($0.id) }.flatMap { $0.lines } }

    /// The layer that should receive the live eraser preview.
    var eraserTargetLayerId: UUID? {
        guard isEraser, currentLine != nil else { return activeDrawingLayerId }
        return activeDrawingLayerId
    }

    /// Remove a stamp entry from layerOrder after deletion.
    /// Adjacent drawing layers are valid state and are intentionally left as-is.
    func removeStampFromLayerOrder(_ id: UUID) {
        layerOrder.removeAll { entry in
            if case .stamp(let sid) = entry { return sid == id }
            return false
        }
    }

    /// Merge consecutive drawing entries in layerOrder into one.
    /// Not called automatically — adjacent drawing layers are valid state.
    /// Available for an explicit user-facing "Merge Layers" action in the future.
    func consolidateDrawingLayers() {
        var newOrder: [LayerEntry] = []
        var i = 0
        while i < layerOrder.count {
            if case .drawing(let firstId) = layerOrder[i] {
                // Collect IDs of any subsequent consecutive drawing entries
                var j = i + 1
                var idsToMerge: [UUID] = []
                while j < layerOrder.count, case .drawing(let nextId) = layerOrder[j] {
                    idsToMerge.append(nextId)
                    j += 1
                }
                // Merge their lines into firstId, then remove them
                if !idsToMerge.isEmpty,
                   let intoIdx = drawingLayers.firstIndex(where: { $0.id == firstId }) {
                    for mergeId in idsToMerge {
                        if let fromIdx = drawingLayers.firstIndex(where: { $0.id == mergeId }) {
                            drawingLayers[intoIdx].lines.append(contentsOf: drawingLayers[fromIdx].lines)
                        }
                    }
                    let removeIds = Set(idsToMerge)
                    drawingLayers.removeAll { removeIds.contains($0.id) }
                }
                newOrder.append(.drawing(firstId))
                i = j
            } else {
                newOrder.append(layerOrder[i])
                i += 1
            }
        }
        layerOrder = newOrder
    }

    // MARK: - Layers Panel

    /// SwiftUI Canvas thumbnail for a drawing layer — uses renderLine so pen types and eraser display correctly.
    @ViewBuilder
    func drawingLayerCanvas(lines: [DrawingLine], chipW: CGFloat, chipH: CGFloat) -> some View {
        let cw = max(canvasSize.width, 1)
        Canvas { context, size in
            let scale = size.width / cw   // width-based only — preserves horizontal positions
            context.concatenate(CGAffineTransform(scaleX: scale, y: scale))
            for line in lines {
                renderLine(line, in: &context, canvasColor: .white)
            }
        }
        .background(Color.white)
        .frame(width: chipW, height: chipH)
        .clipped()
    }

    func canDeleteLayerEntry(_ entry: LayerEntry) -> Bool {
        // All layers are deletable — if no drawing layers remain, onBeforeDraw lazily creates one on first stroke
        return true
    }

    /// Ensures a drawing layer is always highlighted in the panel.
    /// Called whenever the panel opens or layers change. No-op if a stamp is selected.
    func ensureLayerSelection() {
        guard selectedStampId == nil else { return }
        let validSelection = userSelectedLayerId.flatMap { id in
            layerOrder.first { if case .drawing(let eid) = $0 { return eid == id } else { return false } }
        }
        if validSelection == nil {
            userSelectedLayerId = layerOrder.reversed().compactMap {
                if case .drawing(let id) = $0 { return id } else { return nil }
            }.first
        }
    }

    /// Select a stamp and set up the correct drawing context above it.
    /// - If the entry immediately above the stamp is a draw layer → activate that layer.
    /// - If the entry immediately above is another stamp (or stamp is at top) →
    ///   set pendingInsertAboveStampId so onBeforeDraw inserts a new layer right there.
    func activateStamp(id: UUID) {
        selectedStampId = id
        showStampMagicMenu = true
        pendingInsertAboveStampId = nil
        guard let stampIdx = layerOrder.firstIndex(where: { $0.id == id }) else { return }
        let nextIdx = stampIdx + 1
        if nextIdx < layerOrder.count, case .drawing(let drawId) = layerOrder[nextIdx] {
            // Draw layer immediately above — use it directly.
            userSelectedLayerId = drawId
        } else {
            // Stamp above (or top of stack) — signal onBeforeDraw to insert here.
            pendingInsertAboveStampId = id
        }
    }

    /// Record a layer reorder event for timelapse video playback.
    /// Call immediately after any user-initiated change to layerOrder.
    private func recordLayerOrderChange() {
        layerOrderChanges.append(LayerOrderChange(timestamp: Date(), layerOrder: layerOrder))
    }

    func moveLayerEntry(_ entry: LayerEntry, by delta: Int) {
        guard let idx = layerOrder.firstIndex(where: { $0.id == entry.id }) else { return }
        let newIdx = idx + delta
        guard newIdx >= 0 && newIdx < layerOrder.count else { return }
        pushUndoSnapshot()
        layerOrder.swapAt(idx, newIdx)
        recordLayerOrderChange()
    }

    func deleteLayerEntry(_ entry: LayerEntry) {
        pushUndoSnapshot()
        let wasSelected: Bool
        switch entry {
        case .drawing(let id): wasSelected = (userSelectedLayerId == id)
        case .stamp(let id): wasSelected = (selectedStampId == id)
        }
        // Capture where the deleted entry sat so, if it was the active selection,
        // we can select whatever now occupies (or is nearest to) that same spot —
        // regardless of whether that neighbor is a stamp or a drawing layer. Without
        // this, deleting the selected entry left the panel with nothing selected.
        let deletedIdx = layerOrder.firstIndex(where: { $0.id == entry.id })
        switch entry {
        case .drawing(let id):
            layerOrder.removeAll { if case .drawing(let eid) = $0 { return eid == id } else { return false } }
            drawingLayers.removeAll { $0.id == id }
        case .stamp(let id):
            placedStamps.removeAll { $0.id == id }
            removeStampFromLayerOrder(id)
            if selectedStampId == id { selectedStampId = nil; showStampMagicMenu = false }
        }
        chipSwipeOffsets[entry.id] = 0
        if wasSelected {
            selectedStampId = nil
            userSelectedLayerId = nil
            pendingInsertAboveStampId = nil
            if !layerOrder.isEmpty, let idx = deletedIdx {
                let newIdx = min(idx, layerOrder.count - 1)
                switch layerOrder[newIdx] {
                case .drawing(let did):
                    userSelectedLayerId = did
                    explicitLayerSelection = true
                case .stamp(let sid):
                    activateStamp(id: sid)
                }
            }
        }
    }

    @ViewBuilder
    func stampChipContent(id: UUID, chipW: CGFloat, chipH: CGFloat) -> some View {
        if let stamp = placedStamps.first(where: { $0.id == id }) {
            let scale = chipW / max(canvasSize.width, 1)
            let scaled: PlacedStamp = {
                var s = stamp
                s.position = CGPoint(x: stamp.position.x * scale, y: stamp.position.y * scale)
                s.size = stamp.size * scale
                if stamp.stampWidth  > 0 { s.stampWidth  = stamp.stampWidth  * scale }
                if stamp.stampHeight > 0 { s.stampHeight = stamp.stampHeight * scale }
                return s
            }()
            ZStack {
                Color.white
                StampRenderView(stamp: scaled)
            }
            .frame(width: chipW, height: chipH)
            .clipped()
        }
    }

    /// Pure-SwiftUI version of stampChipContent for use with ImageRenderer.
    /// ImageRenderer cannot render UIViewRepresentable (StampTextRenderView), so text stamps
    /// fall back to SwiftUI Text() — same rendering as renderCanvasWithStamps export path.
    @ViewBuilder
    func stampChipRenderable(id: UUID, chipW: CGFloat, chipH: CGFloat) -> some View {
        if let stamp = placedStamps.first(where: { $0.id == id }) {
            let scale = chipW / max(canvasSize.width, 1)
            let scaled: PlacedStamp = {
                var s = stamp
                s.position = CGPoint(x: stamp.position.x * scale, y: stamp.position.y * scale)
                s.size = stamp.size * scale
                if stamp.stampWidth  > 0 { s.stampWidth  = stamp.stampWidth  * scale }
                if stamp.stampHeight > 0 { s.stampHeight = stamp.stampHeight * scale }
                return s
            }()
            ZStack {
                Color.white
                Group {
                    if let img = scaled.inlineImage {
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(width: scaled.displayWidth, height: scaled.displayHeight)
                    } else if let customId = scaled.customImageId,
                              let cs = CustomStampManager.shared.stamps.first(where: { $0.id == customId }),
                              let img = cs.image {
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(width: scaled.displayWidth, height: scaled.displayHeight)
                    } else if let text = scaled.stampText {
                        Text(text)
                            .font(renderFontFor(stamp: scaled))
                            .foregroundColor(scaled.textColor)
                            .multilineTextAlignment(scaled.textAlignment == "left" ? .leading : scaled.textAlignment == "right" ? .trailing : .center)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: scaled.displayWidth)
                            .frame(height: scaled.displayHeight)
                            .clipped()
                            .background(scaled.textBgColor == .clear ? Color.clear : scaled.textBgColor)
                            .cornerRadius(scaled.textBgColor == .clear ? 0 : 8)
                            .shadow(color: scaled.shadowEnabled ? scaled.shadowColor : .clear,
                                    radius: scaled.shadowBlur * scale,
                                    x: scaled.shadowOffsetX * scale,
                                    y: scaled.shadowOffsetY * scale)
                    } else {
                        Text(scaled.emoji)
                            .font(.system(size: scaled.size * 0.80))
                            .frame(width: scaled.size, height: scaled.size)
                    }
                }
                .scaleEffect(x: scaled.flipX ? -1 : 1, y: scaled.flipY ? -1 : 1)
                .rotationEffect(.degrees(scaled.rotation))
                .opacity(scaled.opacity)
                .position(scaled.position)
            }
            .frame(width: chipW, height: chipH)
            .clipped()
        }
    }

    /// Pre-render layer and stamp thumbnails for the video timeline chip strip.
    /// Uses the same rendering as the layers panel — ImageRenderer at 2× scale for retina.
    @MainActor
    func generateTimelineThumbnails() -> [UUID: UIImage] {
        let chipW: CGFloat = 72
        let chipH: CGFloat = chipW   // square chips in the timeline
        var result: [UUID: UIImage] = [:]
        for layer in drawingLayers {
            let view = AnyView(drawingLayerCanvas(lines: layer.lines, chipW: chipW, chipH: chipH))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            if let img = renderer.uiImage { result[layer.id] = img }
        }
        for stamp in placedStamps {
            let view = AnyView(stampChipRenderable(id: stamp.id, chipW: chipW, chipH: chipH))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            if let img = renderer.uiImage { result[stamp.id] = img }
        }
        return result
    }

    @ViewBuilder
    func layerChipView(entry: LayerEntry) -> some View {
        let chipW: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 112 : 84
        // Maintain canvas aspect ratio, cap at 90pt so a few chips are always visible
        let chipH: CGFloat = chipW * max(canvasSize.height, 1) / max(canvasSize.width, 1)
        let isActive: Bool = {
            if case .drawing(let id) = entry { return id == userSelectedLayerId && selectedStampId == nil }
            if case .stamp(let id) = entry { return id == selectedStampId }
            return false
        }()

        let swipeOffset = chipSwipeOffsets[entry.id] ?? 0
        let deletable = canDeleteLayerEntry(entry)

        ZStack(alignment: .trailing) {
            // Red trash revealed behind chip when swiped left
            if deletable {
                Button {
                    deleteLayerEntry(entry)
                } label: {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .frame(width: 44, height: chipH)
                        .background(Color.red)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .opacity(swipeOffset < -8 ? 1 : 0)
            }

            // Chip content
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(UIColor.systemBackground))

                if case .drawing(let id) = entry,
                   let layer = drawingLayers.first(where: { $0.id == id }) {
                    if !layer.lines.isEmpty && layer.lines.allSatisfy({ $0.isEraser }) {
                        // Eraser-only layer — show eraser icon so user knows what it is
                        Image(systemName: "eraser.fill")
                            .font(.system(size: 22))
                            .foregroundColor(.gray.opacity(0.5))
                    } else {
                        drawingLayerCanvas(lines: layer.lines, chipW: chipW, chipH: chipH)
                    }
                } else if case .stamp(let id) = entry {
                    stampChipContent(id: id, chipW: chipW, chipH: chipH)
                }
            }
            .frame(width: chipW, height: chipH)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(isActive ? Color(UIColor.systemGray) : Color.clear, lineWidth: 2)
                .padding(2))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .stroke(isActive ? Color.yellow : Color.gray.opacity(0.3),
                        lineWidth: isActive ? 3.5 : 1))
            .offset(x: swipeOffset)
            .contentShape(Path(CGRect(x: 0, y: 0, width: max(0, chipW + swipeOffset), height: chipH)))
            .overlay(
                HSwipeView(
                    currentOffset: swipeOffset,
                    chipWidth: chipW,
                    onChanged: { newOffset in
                        guard deletable else { return }
                        chipSwipeOffsets[entry.id] = max(min(newOffset, 0), -54)
                    },
                    onEnded: { newOffset in
                        guard deletable else { return }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            // When already fully open, any rightward movement closes
                            if swipeOffset <= -40 {
                                chipSwipeOffsets[entry.id] = newOffset > -50 ? 0 : -54
                            } else {
                                chipSwipeOffsets[entry.id] = newOffset < -27 ? -54 : 0
                            }
                        }
                    }
                )
            )
            .onTapGesture {
                if swipeOffset != 0 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        chipSwipeOffsets[entry.id] = 0
                    }
                    return
                }
                if case .drawing(let id) = entry {
                    userSelectedLayerId = id
                    explicitLayerSelection = true
                    selectedStampId = nil
                    showStampMagicMenu = false
                } else if case .stamp(let id) = entry {
                    activateStamp(id: id)
                }
            }
            // ··· menu and hidden badge — all layer types
            .overlay(alignment: .topTrailing) {
                if case .stamp(let id) = entry {
                    HStack(spacing: 3) {
                        if hiddenLayerIds.contains(id) {
                            Image(systemName: "eye.slash.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .shadow(color: .black.opacity(0.6), radius: 1)
                        }
                        Menu {
                            Button {
                                if hiddenLayerIds.contains(id) {
                                    hiddenLayerIds.remove(id)
                                } else {
                                    hiddenLayerIds.insert(id)
                                    // Deselect hidden stamp — close magic menu
                                    if selectedStampId == id {
                                        selectedStampId = nil
                                        showStampMagicMenu = false
                                    }
                                }
                            } label: {
                                Label(hiddenLayerIds.contains(id) ? "Show Stamp" : "Hide Stamp",
                                      systemImage: hiddenLayerIds.contains(id) ? "eye" : "eye.slash")
                            }
                            Button {
                                opacityTargetId = id
                                showOpacitySheet = true
                            } label: {
                                Label("Opacity", systemImage: "circle.lefthalf.filled")
                            }
                            Button {
                                duplicateStamp(id: id)
                            } label: {
                                Label("Duplicate Stamp", systemImage: "plus.rectangle.on.rectangle")
                            }
                            Button(role: .destructive) {
                                deleteLayerEntry(entry)
                            } label: {
                                Label("Delete Stamp", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.primary.opacity(0.7))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.top, 3)
                    .padding(.trailing, 3)
                }
            }
            .overlay(alignment: .center) {
                if case .stamp(let id) = entry, hiddenLayerIds.contains(id) {
                    Color.white.opacity(0.55)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if case .drawing(let id) = entry {
                    HStack(spacing: 3) {
                        // Eye-slash badge when hidden
                        if hiddenLayerIds.contains(id) {
                            Image(systemName: "eye.slash.fill")
                                .font(.system(size: 9))
                                .foregroundColor(.white)
                                .shadow(color: .black.opacity(0.6), radius: 1)
                        }
                        // ··· menu
                        Menu {
                            Button {
                                if hiddenLayerIds.contains(id) {
                                    hiddenLayerIds.remove(id)
                                } else {
                                    hiddenLayerIds.insert(id)
                                    // Deselect hidden layer — move to topmost visible drawing layer
                                    if userSelectedLayerId == id {
                                        userSelectedLayerId = layerOrder.reversed().compactMap {
                                            if case .drawing(let lid) = $0, !hiddenLayerIds.contains(lid) { return lid }
                                            return nil
                                        }.first
                                    }
                                }
                            } label: {
                                Label(hiddenLayerIds.contains(id) ? "Show Layer" : "Hide Layer",
                                      systemImage: hiddenLayerIds.contains(id) ? "eye" : "eye.slash")
                            }
                            Button {
                                opacityTargetId = id
                                showOpacitySheet = true
                            } label: {
                                Label("Opacity", systemImage: "circle.lefthalf.filled")
                            }
                            Button {
                                duplicateDrawingLayer(layerId: id)
                            } label: {
                                Label("Duplicate Layer", systemImage: "plus.rectangle.on.rectangle")
                            }
                            Button {
                                extractDrawingLayerAsStamp(layerId: id)
                            } label: {
                                Label("Extract as Stamp", systemImage: "scissors")
                            }
                            .disabled(isExtractingLayer)
                            Button(role: .destructive) {
                                deleteLayerEntry(entry)
                            } label: {
                                Label("Delete Layer", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.primary.opacity(0.7))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.top, 3)
                    .padding(.trailing, 3)
                }
            }
            .overlay(alignment: .center) {
                if case .drawing(let id) = entry, hiddenLayerIds.contains(id) {
                    Color.white.opacity(0.55)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .allowsHitTesting(false)
                }
            }
            // Pencil badge — shows while a stroke is in progress on this layer
            .overlay(alignment: .bottomLeading) {
                if case .drawing(let id) = entry,
                   id == userSelectedLayerId,
                   currentLine != nil {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(3)
                        .background(Circle().fill(Color.blue.opacity(0.85)))
                        .padding(4)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: chipW, height: chipH)
    }

    @ViewBuilder
    var backgroundLayerChip: some View {
        let chipW: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 112 : 84
        let chipH: CGFloat = chipW * max(canvasSize.height, 1) / max(canvasSize.width, 1)
        ZStack {
            // Canvas color is always the base
            Rectangle().fill(canvasColor)
            // Background photo with all effects applied, matching the canvas
            if let bgImg = canvasBackgroundImage {
                Image(uiImage: bgImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: chipW, height: chipH)
                    .clipped()
                    .blur(radius: bgBlur * chipW / max(canvasSize.width, 1), opaque: true)
                    .brightness(bgBrightness)
                    .saturation(bgSaturation)
                    .opacity(bgOpacity)
            }
            // Label
            VStack {
                Spacer()
                Text("BG")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .padding(.bottom, 3)
            }
        }
        .frame(width: chipW, height: chipH)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .stroke(Color.gray.opacity(0.3), lineWidth: 1))
        .onTapGesture {
            bgNavPath = NavigationPath()
            saveBgStateForCancel()
            showCanvasBgSheet = true
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                Button {
                    extractAllLayersAsStamps()
                } label: {
                    Label("Extract All as Stamps", systemImage: "square.on.square.badge.person.crop")
                }
                .disabled(isExtractingLayer)

                if canvasBackgroundImage != nil {
                    Button {
                        // Jump straight to the Effects screen, skipping the photo
                        // picker — same standalone-presentation path already used
                        // by long-pressing the canvas color button. bgOpacity/Blur/
                        // Brightness/Saturation are already the live values for
                        // this background, so BackgroundEditorView opens pre-loaded
                        // with no extra wiring needed.
                        saveBgStateForCancel()
                        showBgEditor = true
                    } label: {
                        Label("Edit Background", systemImage: "slider.horizontal.3")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.7), radius: 1)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .padding(.top, 3)
            .padding(.trailing, 3)
        }
    }

    // UIKit pan recognizer for the layers panel header drag — bypasses SwiftUI gesture tree
    // so window-level recognizers (WindowPinchView) can't interleave with it.
    struct PanDragView: UIViewRepresentable {
        var onChanged: (CGSize) -> Void
        var onEnded: (CGSize) -> Void

        func makeUIView(context: Context) -> UIView {
            let v = UIView()
            v.backgroundColor = .clear
            let pan = UIPanGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.handle(_:)))
            pan.cancelsTouchesInView = true
            v.addGestureRecognizer(pan)
            return v
        }

        func updateUIView(_ uiView: UIView, context: Context) {
            context.coordinator.onChanged = onChanged
            context.coordinator.onEnded   = onEnded
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        class Coordinator: NSObject {
            var onChanged: ((CGSize) -> Void)?
            var onEnded:   ((CGSize) -> Void)?

            @objc func handle(_ g: UIPanGestureRecognizer) {
                let t = g.translation(in: g.view)
                let size = CGSize(width: t.x, height: t.y)
                switch g.state {
                case .changed:
                    onChanged?(size)
                case .ended, .cancelled:
                    onEnded?(size)
                    g.setTranslation(.zero, in: g.view)
                default: break
                }
            }
        }
    }

    // UIKit horizontal-only pan recognizer for chip swipe-to-delete.
    // The delegate refuses to begin if the gesture is predominantly vertical,
    // so vertical drags fall through to the ScrollView uninterrupted.
    struct HSwipeView: UIViewRepresentable {
        var currentOffset: CGFloat          // base offset captured at gesture start
        var chipWidth: CGFloat = 112        // full chip width (for hit-test pass-through calc)
        var onChanged: (CGFloat) -> Void    // new absolute offset during drag
        var onEnded:   (CGFloat) -> Void    // new absolute offset on release

        /// UIView subclass that passes touches through to the delete button
        /// when the chip is swiped open (touches land past the visible chip edge).
        class PassThroughView: UIView {
            var swipeOffset: CGFloat = 0
            var chipWidth: CGFloat = 112
            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                let visibleEdge = chipWidth + swipeOffset  // e.g. 112 + (-54) = 58
                if swipeOffset < -8 && point.x > visibleEdge {
                    return nil  // pass through to delete button below
                }
                return super.hitTest(point, with: event)
            }
        }

        func makeUIView(context: Context) -> PassThroughView {
            let v = PassThroughView()
            v.backgroundColor = .clear
            let pan = UIPanGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.handle(_:)))
            pan.delegate = context.coordinator
            v.addGestureRecognizer(pan)
            return v
        }

        func updateUIView(_ uiView: PassThroughView, context: Context) {
            uiView.swipeOffset = currentOffset
            uiView.chipWidth   = chipWidth
            context.coordinator.baseOffset = currentOffset
            context.coordinator.onChanged  = onChanged
            context.coordinator.onEnded    = onEnded
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        class Coordinator: NSObject, UIGestureRecognizerDelegate {
            var baseOffset: CGFloat = 0
            var startOffset: CGFloat = 0
            var onChanged: ((CGFloat) -> Void)?
            var onEnded:   ((CGFloat) -> Void)?

            func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
                guard let pan = g as? UIPanGestureRecognizer else { return true }
                let v = pan.velocity(in: pan.view)
                // Allow swipes up to ~60° from horizontal (2:1 h:v ratio is too strict — use 1:2)
                return abs(v.x) > abs(v.y) * 0.5
            }

            @objc func handle(_ g: UIPanGestureRecognizer) {
                let t = g.translation(in: g.view)
                switch g.state {
                case .began:
                    startOffset = baseOffset
                case .changed:
                    onChanged?(startOffset + t.x)
                case .ended, .cancelled:
                    onEnded?(startOffset + t.x)
                    g.setTranslation(.zero, in: g.view)
                default: break
                }
            }
        }
    }

    @ViewBuilder
    var layersPanelView: some View {
        if showLayersPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Layers")
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    // Add new drawing layer — right above the currently selected drawing
                    // layer, not always at the absolute top. Per direct request: doodles
                    // built layer-by-layer between existing content meant hitting "+"
                    // (always top) then long-press-dragging the new layer down to where
                    // it was actually needed, every single time. Falls back to the old
                    // top-of-stack behavior when nothing's selected (e.g. an empty canvas).
                    Button {
                        pushUndoSnapshot()
                        let newLayer = DrawingLayer()
                        drawingLayers.append(newLayer)
                        // A selected stamp takes priority over userSelectedLayerId here.
                        // activateStamp() repurposes userSelectedLayerId to point at the
                        // drawing layer *above* the tapped stamp (so drawing immediately
                        // after selecting a stamp lands in the right place) — or leaves it
                        // untouched/stale if another stamp sits above instead. Neither of
                        // those reflects "the entry the user just tapped" for insertion
                        // purposes, so a selected stamp's own index wins when one exists.
                        if let stampId = selectedStampId,
                           let stampIdx = layerOrder.firstIndex(where: { $0.id == stampId }) {
                            layerOrder.insert(.drawing(newLayer.id), at: stampIdx + 1)
                        } else if let selectedId = userSelectedLayerId,
                           let selIdx = layerOrder.firstIndex(where: { $0.id == selectedId }) {
                            layerOrder.insert(.drawing(newLayer.id), at: selIdx + 1)
                        } else {
                            layerOrder.append(.drawing(newLayer.id))
                        }
                        userSelectedLayerId = newLayer.id
                        // Mark this as an explicit, already-resolved selection so onBeforeDraw's
                        // lazy-layer-creation logic doesn't think another new layer is still
                        // needed on the very next stroke (it checks explicitLayerSelection when
                        // the stack's top entry is a stamp). Also clear any pending insert-above-
                        // stamp request left over from activateStamp() — it's now stale, since
                        // this button already did that insertion; leaving it set caused a second
                        // layer to be inserted at the same spot on the first stroke, with the
                        // stroke itself landing in that second (wrong, further-back) layer.
                        explicitLayerSelection = true
                        pendingInsertAboveStampId = nil
                        selectedStampId = nil
                        showStampMagicMenu = false
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundColor(.blue)
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showLayersPanel = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .background(
                    PanDragView(
                        onChanged: { t in
                            layersPanelOffset = CGSize(
                                width:  layersPanelBaseOffset.width  + t.width,
                                height: layersPanelBaseOffset.height + t.height
                            )
                        },
                        onEnded: { t in
                            layersPanelBaseOffset = CGSize(
                                width:  layersPanelBaseOffset.width  + t.width,
                                height: layersPanelBaseOffset.height + t.height
                            )
                        }
                    )
                )

                Divider()

                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(layerOrder.reversed())) { entry in
                            layerChipView(entry: entry)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                        }
                        .onMove { source, destination in
                            pushUndoSnapshot()
                            var reversed = Array(layerOrder.reversed())
                            let movedEntry = reversed[source.first!]
                            reversed.move(fromOffsets: source, toOffset: destination)
                            layerOrder = reversed.reversed()
                            recordLayerOrderChange()
                            switch movedEntry {
                            case .stamp(let id):
                                activateStamp(id: id)
                            case .drawing(let id):
                                userSelectedLayerId = id
                                explicitLayerSelection = true
                                selectedStampId = nil
                                showStampMagicMenu = false
                            }
                        }
                        backgroundLayerChip
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                            .moveDisabled(true)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, .constant(.active))
                    .frame(maxHeight: .infinity)
                    .onChange(of: selectedStampId) { _, newId in
                        if let id = newId {
                            withAnimation { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                    .onAppear { ensureLayerSelection() }
                }
            }
            .frame(width: UIDevice.current.userInterfaceIdiom == .pad ? 160 : 122)
            .frame(maxHeight: canvasSize.height - 48)
            .background(.thinMaterial)
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.2), radius: 10, x: -4, y: 0)
            .offset(layersPanelOffset)
            .animation(.none, value: layersPanelOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, 12)
            .padding(.top, 8)
            .transition(.opacity)
        }
    }

    /// True if all drawing layers are empty.
    var allLinesEmpty: Bool { drawingLayers.allSatisfy { $0.lines.isEmpty } }

    /// Extract all Vision objects from a drawing layer and place them as doodle stamps
    /// directly above the source layer in the layer order.
    func extractDrawingLayerAsStamp(layerId: UUID) {
        guard let layer = drawingLayers.first(where: { $0.id == layerId }),
              !layer.lines.isEmpty else { return }
        isExtractingLayer = true
        let lines = layer.lines
        let size = canvasSize
        Task {
            // Render this layer on white so Vision has good contrast
            let rendered = renderCanvas(lines: lines, size: size, canvasColor: .white)
            let objects = await extractObjectsWithOrigins(from: rendered)
            await MainActor.run {
                isExtractingLayer = false
                guard !objects.isEmpty else { return }
                pushUndoSnapshot()
                guard let sourceIdx = layerOrder.firstIndex(where: { $0.id == layerId }) else { return }
                var insertIdx = sourceIdx + 1
                for (img, origin) in objects {
                    guard let stamp = CustomStampManager.shared.addStamp(image: img, source: .doodle) else { continue }
                    // Center stamp at the object's original canvas position
                    let centerX = origin.x + img.size.width  / 2
                    let centerY = origin.y + img.size.height / 2
                    let stampSize = max(img.size.width, img.size.height)
                    var placed = PlacedStamp(emoji: "",
                                            position: CGPoint(x: centerX, y: centerY),
                                            size: stampSize)
                    placed.customImageId = stamp.id
                    placedStamps.append(placed)
                    layerOrder.insert(.stamp(placed.id), at: insertIdx)
                    insertIdx += 1
                    if let stampImg = stamp.image { scheduleSnugScan(for: placed.id, image: stampImg) }
                }
            }
        }
    }

    /// Duplicate a stamp — inserts an identical copy directly above the source in layerOrder.
    func duplicateStamp(id: UUID) {
        guard let stamp = placedStamps.first(where: { $0.id == id }),
              let orderIdx = layerOrder.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        var dupe = PlacedStamp(emoji: stamp.emoji,
                               position: CGPoint(x: stamp.position.x + 12, y: stamp.position.y + 12),
                               size: stamp.size)
        dupe.rotation = stamp.rotation
        dupe.opacity = stamp.opacity
        dupe.flipX = stamp.flipX; dupe.flipY = stamp.flipY; dupe.flipStep = stamp.flipStep
        dupe.customImageId = stamp.customImageId
        dupe.inlineImage = stamp.inlineImage
        dupe.stampText = stamp.stampText
        dupe.fontName = stamp.fontName
        dupe.fontStyle = stamp.fontStyle
        dupe.textAlignment = stamp.textAlignment
        dupe.textColor = stamp.textColor
        dupe.textBgColor = stamp.textBgColor
        dupe.shadowEnabled = stamp.shadowEnabled
        dupe.shadowColor = stamp.shadowColor
        dupe.shadowBlur = stamp.shadowBlur
        dupe.shadowOffsetX = stamp.shadowOffsetX
        dupe.shadowOffsetY = stamp.shadowOffsetY
        dupe.stampWidth = stamp.stampWidth
        dupe.stampHeight = stamp.stampHeight
        dupe.snugWidthRatio = stamp.snugWidthRatio
        dupe.snugHeightRatio = stamp.snugHeightRatio
        placedStamps.append(dupe)
        layerOrder.insert(.stamp(dupe.id), at: orderIdx + 1)
        selectedStampId = dupe.id
        showStampMagicMenu = true
        if let img = dupe.inlineImage ?? dupe.customImageId.flatMap({ _ in CustomStampManager.shared.stamps.first(where: { $0.id == id })?.image }) {
            scheduleSnugScan(for: dupe.id, image: img)
        }
    }

    /// Duplicate a drawing layer — copies all lines to a new layer inserted directly above the source.
    func duplicateDrawingLayer(layerId: UUID) {
        guard let layer = drawingLayers.first(where: { $0.id == layerId }),
              let orderIdx = layerOrder.firstIndex(where: { $0.id == layerId }) else { return }
        pushUndoSnapshot()
        let newLayer = DrawingLayer(lines: layer.lines)
        drawingLayers.append(newLayer)
        layerOrder.insert(.drawing(newLayer.id), at: orderIdx + 1)
        userSelectedLayerId = newLayer.id
    }

    /// Double-tap on canvas background: flatten ALL visible layers (drawings + stamps) and extract as stamps.
    /// Places stamps on top of all existing layers. Only called when tap misses every stamp.
    func extractAllLayersAsStamps() {
        let visibleLayers = drawingLayers.filter { !hiddenLayerIds.contains($0.id) }
        let visibleLayerOrder = layerOrder.filter { entry in
            if case .drawing(let id) = entry { return !hiddenLayerIds.contains(id) }
            if case .stamp(let id) = entry { return !hiddenLayerIds.contains(id) }
            return true
        }
        let currentStamps = placedStamps
        guard !visibleLayers.flatMap({ $0.lines }).isEmpty || !currentStamps.isEmpty else { return }
        isExtractingLayer = true
        let size = canvasSize
        Task {
            // Render on white, no background image — gives Vision clean contrast
            let rendered = renderCanvasWithStamps(
                drawingLayers: visibleLayers, stamps: currentStamps, layerOrder: visibleLayerOrder,
                size: size, canvasColor: .white
            )
            let objects = await extractObjectsWithOrigins(from: rendered)
            await MainActor.run {
                isExtractingLayer = false
                guard !objects.isEmpty else { return }
                pushUndoSnapshot()
                var insertIdx = layerOrder.endIndex
                for (img, origin) in objects {
                    guard let stamp = CustomStampManager.shared.addStamp(image: img, source: .doodle) else { continue }
                    let centerX = origin.x + img.size.width  / 2
                    let centerY = origin.y + img.size.height / 2
                    let stampSize = max(img.size.width, img.size.height)
                    var placed = PlacedStamp(emoji: "",
                                            position: CGPoint(x: centerX, y: centerY),
                                            size: stampSize)
                    placed.customImageId = stamp.id
                    placedStamps.append(placed)
                    layerOrder.insert(.stamp(placed.id), at: insertIdx)
                    insertIdx += 1
                    if let stampImg = stamp.image { scheduleSnugScan(for: placed.id, image: stampImg) }
                }
                // Select the last placed stamp with snug rect + magic menu
                if let last = placedStamps.last {
                    selectedStampId = last.id
                    showStampMagicMenu = true
                }
            }
        }
    }

    /// Push undo snapshot and clear redo.
    // MARK: - .skadoodle save / load

    /// Build a SkadoodleDocument from current canvas state.
    func currentSkadoodleDocument() -> SkadoodleDocument {
        let bgData = canvasBackgroundImage.flatMap { $0.jpegData(compressionQuality: 0.85) }
        // While beats are in use, `placedStamps` (live @State) holds whatever beat is
        // currently on screen — the document's persisted placedStamps field means something
        // different once beats exist: it's the stamp identity REGISTRY (every stamp's
        // unchanging identity — emoji/image/etc — for every stamp seen in any beat), not any
        // one beat's actual contents. Frame 0's own presence/state goes in frame0States
        // instead. nil registry (never forked) means placedStamps IS already Beat 0 exactly
        // as before this feature existed — the zero-regression path for ordinary doodles.
        let persistedStamps = stampRegistry.map { Array($0.values) } ?? placedStamps
        return SkadoodleDocument(
            drawingLayers: drawingLayers,
            placedStamps: persistedStamps,
            layerOrder: layerOrder,
            hiddenLayerIds: Array(hiddenLayerIds),
            canvasColorRGBA: CodableColor(canvasColor),
            backgroundImageData: bgData,
            backgroundOffsetX: Double(backgroundOffset.width),
            backgroundOffsetY: Double(backgroundOffset.height),
            bgOpacity: bgOpacity,
            bgBlur: bgBlur,
            bgBrightness: bgBrightness,
            bgSaturation: bgSaturation,
            chapterBreaks: chapterBreaks,
            layerOrderChanges: layerOrderChanges,
            targetContentDurationSeconds: targetContentDurationSeconds,
            beats: beats,
            frame0States: frame0States
        )
    }

    /// Serialize the current canvas to a SkadoodleDocument and return JSON Data.
    func saveSkadoodleData() -> Data? {
        let doc = currentSkadoodleDocument()
        guard let data = try? JSONEncoder().encode(doc) else { return nil }
        #if DEBUG
        // Temporary sizing instrumentation — helps gauge whether .skadoodle files are
        // small enough to be worth syncing to the server (vs. just the flattened image).
        // Safe to remove once that's decided; DEBUG-only so it never ships.
        let bgBytes = doc.backgroundImageData?.count ?? 0
        let strokeCount = doc.drawingLayers.reduce(0) { $0 + $1.lines.count }
        let pointCount = doc.drawingLayers.reduce(0) { $0 + $1.lines.reduce(0) { $0 + $1.points.count } }
        let inlineStampBytes = doc.placedStamps.reduce(0) { $0 + ($1.inlineImage?.pngData()?.count ?? 0) }
        print("[Skadoodle size] total=\(data.count)B  background=\(bgBytes)B  inlineStamps=\(inlineStampBytes)B  strokes=\(strokeCount)  points=\(pointCount)  stamps=\(doc.placedStamps.count)")
        #endif
        return data
    }

    /// Schedule a save to current.skadoodle 2 seconds after the last stroke.
    /// Cancels any pending save so rapid strokes only trigger one write.
    func scheduleAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            if let data = saveSkadoodleData() {
                try? data.write(to: FileManager.currentSkadoodleURL)
            }
        }
    }

    /// Restore canvas state from JSON Data previously produced by saveSkadoodleData().
    func restoreSkadoodleData(_ data: Data) {
        let doc: SkadoodleDocument
        guard let doc = try? JSONDecoder().decode(SkadoodleDocument.self, from: data) else { return }
        guard !doc.drawingLayers.isEmpty || !doc.placedStamps.isEmpty || doc.backgroundImageData != nil else {
            // Only clean up current.skadoodle if that's the file we just decoded (resume path).
            // When restoring an entry's own .skadoodle, don't touch current.skadoodle.
            if entryToEdit == nil {
                try? FileManager.default.removeItem(at: FileManager.currentSkadoodleURL)
            }
            return
        }
        // Only push undo if there's something on the canvas worth preserving
        if !drawingLayers.isEmpty || !placedStamps.isEmpty { pushUndoSnapshot() }
        drawingLayers = doc.drawingLayers
        placedStamps = doc.placedStamps
        layerOrder = doc.layerOrder
        hiddenLayerIds = Set(doc.hiddenLayerIds)
        if let rgba = doc.canvasColorRGBA {
            selectedCanvasColor = rgba.color
        } else {
            selectedCanvasColor = canvasColorOptions[min(doc.canvasColorIndex, canvasColorOptions.count - 1)]
        }
        if let imgData = doc.backgroundImageData {
            // Safety net for .skadoodle files saved before the ImagePickerCallback fix
            // above — some already on disk have backgrounds embedded at full native
            // camera resolution. Downsampling on load doesn't touch the file on disk,
            // just keeps memory/rendering sane while it's open; if the doodle gets
            // resaved from here (edit + Done, or just auto-save), the smaller version
            // is what goes back out, so re-editing an old oversized doodle naturally
            // cleans it up too.
            canvasBackgroundImage = UIImage(data: imgData)?.downsampled(toMaxDimension: 1600)
        } else {
            canvasBackgroundImage = nil
        }
        backgroundOffset = CGSize(width: doc.backgroundOffsetX, height: doc.backgroundOffsetY)
        bgOpacity = doc.bgOpacity
        bgBlur = doc.bgBlur
        bgBrightness = doc.bgBrightness
        bgSaturation = doc.bgSaturation
        chapterBreaks = doc.chapterBreaks
        layerOrderChanges = doc.layerOrderChanges
        // Old .skadoodle files (pre-3.1b1) decode this as nil — upgrade to the same 20s
        // default used everywhere else now that the UI never lets you pick nil on purpose
        // (see the "Default" chip removal note on the @State declaration above).
        targetContentDurationSeconds = doc.targetContentDurationSeconds ?? 20
        lastStrokeWasEraser = false
        selectedStampId = nil
        showStampMagicMenu = false
        pendingInsertAboveStampId = nil
        ensureLayerSelection()

        // Beats — doc.beats is empty for every doodle that was never forked, which is the
        // overwhelming majority; in that case this is a no-op and placedStamps (just set
        // above from doc.placedStamps) stays exactly what it's always been. Only when
        // doc.beats is non-empty does doc.placedStamps mean something different (the stamp
        // identity registry, not Beat 0's contents) — see currentSkadoodleDocument()'s
        // comment above for the full explanation.
        beats = doc.beats
        currentBeatIndex = 0
        if doc.beats.isEmpty {
            stampRegistry = nil
            frame0States = [:]
        } else {
            stampRegistry = Dictionary(uniqueKeysWithValues: doc.placedStamps.map { ($0.id, $0) })
            frame0States = doc.frame0States
        }
    }

    // MARK: - Beats (animated doodle)
    //
    // See Skadoodle_Animation_Spec.md for the full design, and Beat's own doc comment
    // (BeatTween.swift) for why this is the v2 per-frame model, not the original delta/
    // accumulate one. Summary of the live-editing scheme (distinct from, but built on top
    // of, BeatTween.swift's SkadoodleDocument.stamps(atBeat:), which resolves a *saved
    // document's* beats — this section keeps the *live* @State in sync while actively
    // editing):
    //
    //   - stampRegistry == nil  → doodle has never been forked. placedStamps IS Beat 0,
    //     directly, exactly as before this feature existed. Every function below is a no-op
    //     in this state, so ordinary doodles are completely unaffected.
    //   - stampRegistry != nil → placedStamps shows whichever beat is current. stampRegistry
    //     holds every stamp's unchanging IDENTITY (emoji/image/etc) ever seen in any beat —
    //     it only ever grows, never shrinks, and is irrelevant to presence. Presence and
    //     per-beat transform live entirely separately: frame0States for Beat 0, or
    //     beats[i].stampStates for beat (i+1) — a stamp id present as a key IS present in
    //     that beat with exactly that transform; absent means simply not shown in that beat.
    //     No history walking, no inheritance — resolvedStamps(forBeat:) below is a direct
    //     lookup, and deleting a beat can never affect any other beat's content, because
    //     nothing is ever anchored to a beat, only referenced by it.

    /// A full presence+transform snapshot of every stamp currently on screen — this literally
    /// IS a beat's complete membership under the v2 model (not a delta/override), used both
    /// to capture what a new beat starts as (a duplicate of the current beat, per the spec)
    /// and to overwrite whichever beat is current with exactly what's on screen before
    /// switching away from it.
    private func snapshotCurrentStampStates() -> [UUID: StampBeatState] {
        var result: [UUID: StampBeatState] = [:]
        for stamp in placedStamps {
            result[stamp.id] = StampBeatState(from: stamp)
        }
        return result
    }

    /// Resolves the full stamp array for a given beat index (0 = Beat 0, 1...beats.count =
    /// beats[index-1]) — direct lookup against that beat's own stampStates dictionary, no
    /// history walk. Mirrors SkadoodleDocument.stamps(atBeat:) (BeatTween.swift), just
    /// sourced from live @State instead of a decoded document.
    private func resolvedStamps(forBeat index: Int) -> [PlacedStamp] {
        guard let registry = stampRegistry else { return placedStamps }
        let states = frameStampStates(forBeat: index)
        return states.compactMap { id, state -> PlacedStamp? in
            guard let identity = registry[id] else { return nil }
            return identity.applyingTransform(state)
        }
    }

    /// The raw presence+transform dictionary for a given beat index — frame0States for Beat
    /// 0, beats[index-1].stampStates otherwise. The one place that 0-vs-(index-1) mapping is
    /// spelled out; every other function goes through this rather than repeating the check.
    private func frameStampStates(forBeat index: Int) -> [UUID: StampBeatState] {
        guard index > 0 else { return frame0States }
        let i = index - 1
        return beats.indices.contains(i) ? beats[i].stampStates : [:]
    }

    /// Saves whatever's currently on screen as whichever beat is current's COMPLETE
    /// membership — not a merge, a full overwrite, since under the v2 model a beat's
    /// dictionary IS its content. Registers the identity of any stamp not already in
    /// stampRegistry (first time that id has ever been seen, in any beat) so later lookups
    /// can always find it; the registry only ever grows. Called from pushUndoSnapshot() —
    /// i.e. right before any stroke or stamp edit — so it's always up to date. No-op until
    /// the doodle has been forked into multiple beats (stampRegistry == nil).
    private func commitCurrentBeat() {
        guard stampRegistry != nil else { return }
        for stamp in placedStamps where stampRegistry?[stamp.id] == nil {
            stampRegistry?[stamp.id] = stamp
        }
        let states = snapshotCurrentStampStates()
        if currentBeatIndex == 0 {
            frame0States = states
        } else {
            let i = currentBeatIndex - 1
            guard beats.indices.contains(i) else { return }
            beats[i].stampStates = states
        }
    }

    /// Makes `index` the current beat: commits whatever was on screen into the beat being
    /// left, then updates placedStamps to that beat's resolved state so the canvas actually
    /// shows it. Safe to call with the already-current index (no-op beyond the commit).
    private func switchToBeat(_ index: Int) {
        commitCurrentBeat()
        currentBeatIndex = index
        if stampRegistry != nil {
            placedStamps = resolvedStamps(forBeat: index)
        }
    }

    /// Creates a new beat as a duplicate of whatever's on screen right now (per the spec:
    /// "Creating a new beat duplicates the current beat's full state as the starting
    /// point... tweaking, not creating"), and makes it current. The first call ever made on
    /// a given doodle also freezes frame0States and seeds stampRegistry — the fork point
    /// after which placedStamps stops being synonymous with "Beat 0" and starts meaning
    /// "whatever beat is current."
    func addBeat() {
        pushUndoSnapshot()
        if stampRegistry == nil {
            var registry: [UUID: PlacedStamp] = [:]
            for stamp in placedStamps { registry[stamp.id] = stamp }
            stampRegistry = registry
            frame0States = snapshotCurrentStampStates()
        }
        let newBeat = Beat(duration: 1.0, stampStates: snapshotCurrentStampStates())
        beats.append(newBeat)
        currentBeatIndex = beats.count
        scheduleAutoSave()
    }

    /// Deletes one or more beats (never Beat 0 — indices <= 0 are ignored). Under the v2
    /// per-frame model this is genuinely just removing entries from the array: every
    /// surviving beat's stampStates dictionary is completely self-contained, so nothing
    /// needs reassigning or renumbering the way it would have under the old delta model
    /// (where a stamp's only "introduced at" record could live in exactly the beat being
    /// deleted). If the currently-active beat is among those deleted, lands on the nearest
    /// surviving beat and resolves its stamps immediately so the canvas reflects it.
    func deleteBeats(at indices: Set<Int>) {
        let toDelete = indices.filter { $0 > 0 && beats.indices.contains($0 - 1) }
        guard !toDelete.isEmpty else { return }
        pushUndoSnapshot()
        for index in toDelete.sorted(by: >) {
            beats.remove(at: index - 1)
        }
        currentBeatIndex = min(currentBeatIndex, beats.count)
        if stampRegistry != nil {
            placedStamps = resolvedStamps(forBeat: currentBeatIndex)
        }
        scheduleAutoSave()
    }

    /// Reorders beats 1...beats.count (strip indices, not array indices — subtract 1 for the
    /// beats array itself). Beat 0 deliberately does not participate: it lives in
    /// frame0States, not the beats array, so folding it into a reorder would mean either
    /// synthesizing a throwaway Beat wrapper for it or fabricating a duration for whichever
    /// beat took its place — solvable, but real added risk for a case Eddie's own example
    /// doesn't actually need (duplicating Beat 0 via addBeat() and dragging *that* copy
    /// wherever it's wanted already gets the "zoom back out" effect). Revisit if a real need
    /// for reordering Beat 0 itself shows up.
    func moveBeat(from source: Int, to destination: Int) {
        guard source != destination,
              source >= 1, beats.indices.contains(source - 1),
              destination >= 1, destination <= beats.count
        else { return }
        pushUndoSnapshot()
        let sourceArr = source - 1
        let destArr = destination - 1
        let moved = beats.remove(at: sourceArr)
        let insertArr = destArr > sourceArr ? destArr - 1 : destArr
        beats.insert(moved, at: min(max(insertArr, 0), beats.count))
        // Whatever beat was current needs to keep pointing at the SAME beat after the
        // reorder, not just the same strip position — everything strictly between source
        // and destination shifts by one slot.
        if currentBeatIndex == source {
            currentBeatIndex = destination
        } else if source < destination, currentBeatIndex > source, currentBeatIndex <= destination {
            currentBeatIndex -= 1
        } else if source > destination, currentBeatIndex >= destination, currentBeatIndex < source {
            currentBeatIndex += 1
        }
        if stampRegistry != nil {
            placedStamps = resolvedStamps(forBeat: currentBeatIndex)
        }
        scheduleAutoSave()
    }

    /// Resets the Beats structure back to its pristine, never-forked state: exactly one live
    /// thumbnail (Beat 0, rendered straight from whatever's on screen — see beatsBar's doc
    /// comment for why that already works with no data-model support needed). Called wherever
    /// Clear results in a genuinely empty canvas, so a fresh start actually looks like a fresh
    /// start rather than leaving stale, permanently-blank beat thumbnails behind.
    ///
    /// Root cause this addresses: beatThumbnailView renders by walking the single, document-
    /// wide layerOrder (not a per-beat one — a known, deliberately deferred limitation, see
    /// CLAUDE.md's "layerOrder remains globally shared" note). Clearing the canvas empties
    /// layerOrder, which silently blanks every beat's thumbnail at once, even though each
    /// beat's own stampStates dictionary is technically still sitting there, now unreachable.
    /// Rather than leave that orphaned data around, a full Clear lets the whole Beats
    /// structure go with it.
    private func resetBeatsIfActive() {
        guard stampRegistry != nil else { return }
        beats = []
        stampRegistry = nil
        frame0States = [:]
        currentBeatIndex = 0
        beatSelectionMode = false
        selectedBeatIndices = []
    }

    /// Copies whichever beats are currently selected into beatClipboard, in strip order
    /// regardless of tap order, then exits selection mode — the subsequent "tap a thumbnail to
    /// choose where to paste" step needs an ordinary tap-to-switch-beat, not another toggle-
    /// selection tap, so selection mode can't stay active after Copy. Beat 0 is never part of
    /// this: selectedBeatIndices can never contain 0 in the first place (beatStrip's tap
    /// handler ignores taps on index 0 while in selection mode, same as delete), so no special-
    /// casing is needed here either. Beat is a struct — these are already fully independent
    /// value copies the moment they're captured, not references to the originals.
    func copySelectedBeats() {
        let indices = selectedBeatIndices.sorted()
        beatClipboard = indices.compactMap { i in beats.indices.contains(i - 1) ? beats[i - 1] : nil }
        beatSelectionMode = false
        selectedBeatIndices = []
    }

    /// Inserts fresh copies of whatever's in beatClipboard immediately after currentBeatIndex,
    /// preserving their original relative order, and lands on the last pasted beat (matching
    /// ordinary paste convention — cursor ends up after what was just inserted). No-op if the
    /// clipboard is empty or the doodle has never been forked, same zero-cost-for-ordinary-
    /// doodles guarantee used throughout this feature. Each inserted Beat gets a fresh id
    /// rather than reusing the copied original's — Beat.id isn't load-bearing anywhere today
    /// (the strip's ForEach is keyed by raw index, not id), but leaving two Beat values with
    /// the same id sitting in the same array is bad hygiene worth avoiding regardless.
    func pasteBeats() {
        guard stampRegistry != nil, !beatClipboard.isEmpty else { return }
        pushUndoSnapshot()
        let insertAt = min(max(currentBeatIndex, 0), beats.count)
        let newBeats = beatClipboard.map { Beat(duration: $0.duration, stampStates: $0.stampStates) }
        beats.insert(contentsOf: newBeats, at: insertAt)
        currentBeatIndex = insertAt + newBeats.count
        if stampRegistry != nil {
            placedStamps = resolvedStamps(forBeat: currentBeatIndex)
        }
        scheduleAutoSave()
    }

    /// Filters each drawing layer's lines to only those visible as of the given beat: a stroke
    /// with createdBeatIndex == nil (drawn before Beats existed, or while Beat 0 was current)
    /// is always visible; a stroke tagged with beat N is hidden before beat N, visible from
    /// beat N onward. See DrawingLine.createdBeatIndex and the tagging step in
    /// onStrokeCommitted above. Used by thumbnails/playback; the live editing canvas applies
    /// the identical filter separately in drawingLayerView(layer:), since that view renders
    /// straight from drawingLayers rather than calling this function.
    private func resolvedDrawingLayers(forBeat index: Int) -> [DrawingLayer] {
        guard stampRegistry != nil else { return drawingLayers }
        return drawingLayers.map { layer in
            var filtered = layer
            filtered.lines = layer.lines.filter { line in
                guard let created = line.createdBeatIndex else { return true }
                return created <= index
            }
            return filtered
        }
    }

    /// Builds and caches the plain, self-contained snapshot BeatPlaybackView (BeatTween.swift)
    /// needs to play the whole sequence live: one BeatPlaybackFrame per beat (0...beats.count)
    /// via the same resolvedStamps(forBeat:) already proven by the strip's thumbnails, plus
    /// each transition's duration. Called from the Play button's action — an ordinary,
    /// safe-to-mutate-state imperative context — rather than from the .sheet content closure
    /// that presents BeatPlaybackView, which must stay a pure read of the cached result (see
    /// the comment on that .sheet call in beatsBar for why). Also commits whatever's
    /// on screen first, so playing right after editing the current beat reflects the latest
    /// changes rather than a stale commit.
    private func startBeatPlayback() {
        commitCurrentBeat()
        var frames: [BeatPlaybackFrame] = []
        var durations: [Double] = []
        for i in 0...beats.count {
            frames.append(BeatPlaybackFrame(stamps: resolvedStamps(forBeat: i)))
            if i > 0 { durations.append(beats[i - 1].duration) }
        }
        beatPlaybackFramesCache = frames
        beatPlaybackDurationsCache = durations
        // Starts from whichever beat is currently selected, not always Beat 0 — Eddie: "if you
        // tap a frame it should show that frame and play from there." beatPlaybackOverlay reads
        // currentBeatIndex as BeatPlaybackView's startBeat at construction time.
        playbackHighlightBeat = currentBeatIndex
        playbackGeneration += 1
        showBeatPlayback = true
    }

    /// Jumps playback to start from `index` and keeps playing — called when a beat thumbnail
    /// is tapped WHILE playback is already running (see beatStrip). Eddie: "if you tap a frame
    /// it should show that frame and play from there," extended to work mid-playback too, not
    /// just from a stopped state, per his separate ask that the strip feel fluid to interact
    /// with during play. Deliberately does NOT go through switchToBeat(_:) — that mutates
    /// placedStamps/commits the current beat, which is an editing operation; the live canvas is
    /// fully non-interactive and hidden under the playback overlay right now, so there's
    /// nothing on it that needs committing. Bumping playbackGeneration is what actually
    /// restarts BeatPlaybackView cleanly from the new beat — see its own comment.
    private func retargetPlayback(to index: Int) {
        guard showBeatPlayback else { switchToBeat(index); return }
        currentBeatIndex = index
        playbackHighlightBeat = index
        playbackGeneration += 1
    }

    /// Live (not baked-image) thumbnail for one beat. First version of this baked a static
    /// UIImage per beat via renderCanvasWithStamps, refreshed only at explicit checkpoints
    /// (switch/add/load) — which is exactly why thumbnails looked out of sync with live
    /// drawing/dragging and with undo. Layers panel chips never had that problem because
    /// drawingLayerCanvas(lines:chipW:chipH:) (above) is a real SwiftUI Canvas bound directly
    /// to @State — it redraws itself automatically on every change, no manual regeneration
    /// call needed anywhere. This mirrors that same approach: composes the full canvas at
    /// real size (stamp.position is stored in full-canvas coordinates, so this must happen
    /// at real size, not the small chip size, or stamps land outside the tiny frame — the
    /// exact bug the old baked-image version had), then scales the whole composed view down
    /// as a single unit via .scaleEffect, same idea as drawingLayerCanvas's own coordinate
    /// scale trick. Deliberately skips background-image compositing, same simplification
    /// drawingLayerCanvas already makes for Layers chips — a small preview doesn't need it.
    @ViewBuilder
    func beatThumbnailView(forBeat index: Int, chipW: CGFloat, chipH: CGFloat) -> some View {
        let cw = max(canvasSize.width, 1)
        let ch = max(canvasSize.height, 1)
        let scale = min(chipW / cw, chipH / ch)
        // For the beat currently being edited, read placedStamps directly rather than going
        // through resolvedStamps(forBeat:)'s stored-dictionary lookup. That dictionary is only
        // refreshed at specific commit checkpoints (pushUndoSnapshot at the START of a
        // drag/resize/rotate gesture, switchToBeat, or Play) — never continuously as
        // placedStamps itself changes live mid-gesture. placedStamps IS the live, always-
        // current truth for whichever beat is active, so reading it directly here is what
        // makes THIS beat's own thumbnail track a live edit in real time instead of lagging
        // until some unrelated action forces a commit. (Deliberately not changed inside
        // resolvedStamps(forBeat:) itself — switchToBeat(_:) calls it AFTER already updating
        // currentBeatIndex, specifically to compute placedStamps' new value; shortcutting
        // there too would make it return the stale pre-switch placedStamps instead.)
        let stamps = index == currentBeatIndex ? placedStamps : resolvedStamps(forBeat: index)
        let layers = resolvedDrawingLayers(forBeat: index)

        ZStack {
            selectedCanvasColor
            ForEach(layerOrder) { entry in
                switch entry {
                case .drawing(let layerId):
                    if let layer = layers.first(where: { $0.id == layerId }) {
                        Canvas { context, _ in
                            for line in layer.lines {
                                renderLine(line, in: &context, canvasColor: selectedCanvasColor)
                            }
                        }
                        .opacity(layer.opacity)
                    }
                case .stamp(let stampId):
                    if let stamp = stamps.first(where: { $0.id == stampId }) {
                        beatThumbnailStampView(stamp)
                    }
                }
            }
        }
        .frame(width: cw, height: ch)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: chipW, height: chipH, alignment: .topLeading)
        .clipped()
    }

    /// One stamp within a live beat thumbnail — mirrors the stamp-rendering block inside
    /// renderCanvasWithStamps (StampTools.swift), simplified for a small preview: skips
    /// shadow rendering and exact multiline text alignment, keeps position/rotation/flip/
    /// opacity (the properties Beats actually animates) faithful.
    @ViewBuilder
    private func beatThumbnailStampView(_ stamp: PlacedStamp) -> some View {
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

    /// 0...1 highlight weight for beat `index`'s strip thumbnail. Deliberately an ordinary
    /// function, not @ViewBuilder — this returns a Double, not a View, and an earlier bug in
    /// this file (see CLAUDE.md) came from exactly this mistake: a @ViewBuilder function
    /// intercepts every if/else *statement* in its body, even ones that only compute a plain
    /// value. Purely discrete (0.0 or 1.0) either way — the crossfade look during playback
    /// comes from SwiftUI animating the transition between two discrete values (see
    /// playbackHighlightBeat's own comment and beatPlaybackOverlay's onTransitionStart), not
    /// from this function computing intermediate values itself.
    private func beatHighlightAmount(forBeat index: Int) -> Double {
        let highlighted = showBeatPlayback ? playbackHighlightBeat : currentBeatIndex
        return index == highlighted ? 1.0 : 0.0
    }

    /// Stops playback and hands control back to editing, same effect as tapping the canvas
    /// mid-tween (BeatPlaybackView.stopAndHandOffToEditing()) or hitting Done — but callable
    /// from anywhere in DrawScreen, for the toolbar-tap-during-playback behavior below. Eddie:
    /// "have selecting any controls invisibly switch to edit mode?" Reuses playbackHighlightBeat
    /// (already tracked for the strip highlight) as "which beat to land on" rather than
    /// plumbing a second stop-request binding into BeatPlaybackView for pixel-exact
    /// nearest-beat snapping — close enough for "I tapped a tool, get me into edit mode," which
    /// isn't primarily a precision gesture the way the canvas tap is. No-op if playback isn't
    /// running, so it's safe to call unconditionally from a tap that might land during normal
    /// editing too.
    private func stopPlaybackForToolInteraction() {
        guard showBeatPlayback else { return }
        switchToBeat(playbackHighlightBeat)
        showBeatPlayback = false
    }

    /// Horizontal "Beats" strip — a thumbnail per beat (Beat 0 first, then each entry in
    /// `beats`), tap to make that beat current, "+" to add a new one, drag a thumb (index >= 1
    /// — Beat 0 stays fixed at position 0) to reorder. Multi-select for deletion is entered via
    /// an explicit button in beatsBar, not a long-press here — see that button's own comment
    /// for why a long-press gesture and drag-to-reorder can't coexist on the same thumbnail.
    /// Deliberately NOT a scrubber/timeline (see spec §9) — a flat set of numbered, discrete
    /// states, same interaction shape as tapping a chip in the Layers panel. Always visible
    /// now — see beatsBar below for why there's no more "hidden until forked" branch.
    var beatStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(0...beats.count, id: \.self) { i in
                        // Continuous 0...1 instead of a plain isCurrent bool — while playback
                        // is running this crossfades between the two beats straddling the
                        // current transition, in sync with the same progress value driving the
                        // on-canvas tween (Eddie: "get the currently selected frame in synch
                        // with the playback"). Outside playback it's just 0 or 1, so every
                        // visual below still lands on the exact same endpoints as before.
                        let highlightAmount = beatHighlightAmount(forBeat: i)
                        let isSelected = selectedBeatIndices.contains(i)
                        Button(action: {
                            if beatSelectionMode {
                                guard i >= 1 else { return }
                                if isSelected { selectedBeatIndices.remove(i) } else { selectedBeatIndices.insert(i) }
                            } else if showBeatPlayback {
                                // Tapping a thumb while playing retargets playback to start
                                // from there instead of switching into editing — see
                                // retargetPlayback(to:)'s own comment.
                                retargetPlayback(to: i)
                            } else {
                                switchToBeat(i)
                            }
                        }) {
                            VStack(spacing: 4) {
                                ZStack {
                                    beatThumbnailView(forBeat: i, chipW: 46, chipH: 46)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(Color.gray.opacity(0.3 * (1 - highlightAmount)), lineWidth: 1)
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(Color.blue.opacity(highlightAmount), lineWidth: 1 + 2.5 * highlightAmount)
                                            }
                                        )
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(Color.red.opacity(0.35))
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundColor(.white)
                                            .shadow(radius: 1)
                                    }
                                }
                                .frame(width: 46, height: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.blue.opacity(0.18 * highlightAmount))
                                        .padding(-5)
                                )
                                .scaleEffect(1.0 + 0.08 * highlightAmount)
                                Text("\(i + 1)")
                                    .font(highlightAmount > 0.5 ? .caption.bold() : .caption2)
                                    .foregroundColor(highlightAmount > 0.5 ? .blue : .gray)
                            }
                            // Scoped to exactly this thumbnail's own highlightAmount-driven
                            // modifiers (stroke, background halo, scale) — deliberately NOT a
                            // withAnimation(...) wrapped around the playbackHighlightBeat
                            // mutation itself (see onTransitionStart's own comment in
                            // beatPlaybackOverlay for the real bug that caused: a
                            // withAnimation at that higher, DrawScreen-owned state swept the
                            // canvas's own independent stamp-opacity tween into the same
                            // transaction). This .animation(value:) can only ever affect this
                            // one VStack's modifiers, never anything outside it.
                            .animation(.easeInOut(duration: 0.3), value: highlightAmount)
                        }
                        .id(i)
                        .zIndex(draggingBeatIndex == i ? 1 : 0)
                        .offset(x: draggingBeatIndex == i ? dragOffsetX : 0)
                        .scaleEffect(draggingBeatIndex == i ? 1.15 : 1.0)
                        .shadow(color: draggingBeatIndex == i ? .black.opacity(0.3) : .clear, radius: 4)
                        // .highPriorityGesture, not .gesture — a plain child DragGesture tends to
                        // lose the arbitration race against ScrollView(.horizontal)'s own built-in
                        // pan recognizer on the same axis, which is exactly why the earlier
                        // onDrag/onDrop attempt never reliably lifted (see CLAUDE.md). Forcing
                        // priority here means a real drag on a thumbnail always wins; the tradeoff
                        // is that starting a scroll-swipe gesture ON a thumbnail (not the gaps
                        // between them) now reorders instead of scrolling. minimumDistance: 20
                        // keeps that from firing on a light touch or an ordinary tap.
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 20)
                                .onChanged { value in
                                    // showBeatPlayback: .disabled() on beatsBar (see its own
                                    // comment) doesn't reach a raw DragGesture, so this needs
                                    // its own explicit guard.
                                    guard !beatSelectionMode, !showBeatPlayback, i >= 1 else { return }
                                    draggingBeatIndex = i
                                    dragOffsetX = value.translation.width
                                }
                                .onEnded { value in
                                    guard !beatSelectionMode, !showBeatPlayback, i >= 1 else { return }
                                    let stride: CGFloat = 56 // 46pt chip + 10pt HStack spacing
                                    let shift = Int((value.translation.width / stride).rounded())
                                    let target = min(max(i + shift, 1), beats.count)
                                    if target != i {
                                        moveBeat(from: i, to: target)
                                    }
                                    draggingBeatIndex = nil
                                    dragOffsetX = 0
                                }
                        )
                    }
                    if !beatSelectionMode {
                        Button(action: addBeat) {
                            VStack(spacing: 4) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color(white: 0.95))
                                        .frame(width: 46, height: 46)
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.3), lineWidth: 1))
                                    Image(systemName: "plus")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(.gray)
                                }
                                Text("New")
                                    .font(.caption2)
                                    .foregroundColor(.gray)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .onChange(of: currentBeatIndex) { _, newValue in
                guard !beatSelectionMode else { return }
                withAnimation { proxy.scrollTo(newValue, anchor: .center) }
            }
            // currentBeatIndex is frozen for the whole duration of playback (it only updates
            // once, in onStop, when playback hands back to editing) — so the handler above
            // never fires while the highlight above is sweeping across the strip via
            // playbackHighlightBeat. Eddie: "dont forget when selecting a frame to autoscroll
            // so its in view" — that applies just as much to the highlight moving under
            // playback as it does to an explicit tap. Fires once per beat transition (same
            // cadence as playbackHighlightBeat itself — see its own comment on why this isn't
            // driven by per-tick progress), so the strip keeps pace roughly one thumb at a time.
            .onChange(of: playbackHighlightBeat) { _, newValue in
                guard showBeatPlayback else { return }
                withAnimation { proxy.scrollTo(newValue, anchor: .center) }
            }
            // Playback now starts from whichever beat is current (see startBeatPlayback), not
            // always Beat 0 — so if the user was scrolled elsewhere in the strip when they hit
            // Play, jump to wherever it's actually starting from. playbackHighlightBeat is set
            // to currentBeatIndex right before this fires, but the onChange above won't fire on
            // its own if it was already equal to that value, so this covers that case.
            .onChange(of: showBeatPlayback) { _, isPlaying in
                guard isPlaying else { return }
                withAnimation { proxy.scrollTo(playbackHighlightBeat, anchor: .center) }
            }
        }
    }

    /// Always-visible "Beats" bar. There's no more "hidden until forked" pill/branch — Eddie's
    /// own framing was "assume the frames will always be visible... start it visible so its
    /// just the background before youve done anything, then you draw and theres just the one
    /// thumb til u hit plus." That required no data-model change at all: beatThumbnailView /
    /// resolvedStamps(forBeat:) / resolvedDrawingLayers(forBeat:) already fall back to the live
    /// canvas directly whenever stampRegistry == nil (see their own doc comments) — Beat 0's
    /// thumbnail has always been able to render correctly pre-fork, it just wasn't being shown.
    /// This was purely a UI change: always render the strip, starting at its natural 1 thumb
    /// (0...beats.count with beats.count == 0), so hitting "+" for the first time grows the
    /// strip from 1 thumb to 2 instead of making the whole strip appear out of nowhere.
    var beatsBar: some View {
        Group {
            if beatSelectionMode {
                HStack(spacing: 4) {
                    Button("Cancel") {
                        beatSelectionMode = false
                        selectedBeatIndices = []
                    }
                    .font(.subheadline)
                    .padding(.leading, 12)

                    beatStrip

                    // Copy captures the selection into beatClipboard and exits selection mode
                    // (see copySelectedBeats()'s own comment for why it can't stay active —
                    // the next step, tapping a thumbnail to choose a paste target, needs an
                    // ordinary switch-to-that-beat tap, not another toggle-selection tap).
                    Button {
                        copySelectedBeats()
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 22))
                            .foregroundColor(selectedBeatIndices.isEmpty ? .gray.opacity(0.4) : .blue)
                    }
                    .disabled(selectedBeatIndices.isEmpty)

                    Button {
                        deleteBeats(at: selectedBeatIndices)
                        beatSelectionMode = false
                        selectedBeatIndices = []
                    } label: {
                        Image(systemName: "trash.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(selectedBeatIndices.isEmpty ? .gray.opacity(0.4) : .red)
                    }
                    .disabled(selectedBeatIndices.isEmpty)
                    .padding(.trailing, 12)
                }
            } else {
                HStack(spacing: 4) {
                    // Sole playback control now — the floating popup on the canvas is gone
                    // (see BeatPlaybackView's own comment). Toggles to a Stop icon while
                    // playing; tapping it then calls the same stopPlaybackForToolInteraction()
                    // any other toolbar control uses, snapping the canvas to the nearest real
                    // beat. Deliberately NOT gated by the group-wide playback disable below —
                    // this is the one beatsBar control that must stay tappable during playback.
                    Button(action: {
                        if showBeatPlayback {
                            stopPlaybackForToolInteraction()
                        } else {
                            startBeatPlayback()
                        }
                    }) {
                        Image(systemName: showBeatPlayback ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(.blue)
                    }
                    .padding(.leading, 12)
                    .disabled(beats.isEmpty)
                    .opacity(beats.isEmpty ? 0.3 : 1)

                    // Pastes right after whichever beat is current — see pasteBeats()'s own
                    // comment. Disabled whenever the clipboard is empty, same enablement
                    // pattern as every other beat-strip action — plus during playback, since
                    // pasting frames into a sequence that's actively animating doesn't make
                    // sense (also disabled: Select, below — same reasoning). Play itself and
                    // beatStrip's own thumbnails are deliberately NOT part of this playback
                    // gating; see their own comments for why.
                    Button {
                        pasteBeats()
                    } label: {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.system(size: 20))
                            .foregroundColor(beatClipboard.isEmpty ? .gray.opacity(0.4) : .blue)
                    }
                    .disabled(beatClipboard.isEmpty || showBeatPlayback)

                    beatStrip

                    // Explicit toggle into selection mode, replacing an earlier long-press
                    // gesture that turned out to conflict with beatStrip's drag-to-reorder —
                    // .onDrag has its own built-in long-press-to-lift behavior, and having a
                    // second, separate LongPressGesture on the same thumbnail meant the two
                    // fought over the same touch, breaking both (Eddie: "how do you delete
                    // one frame and the drag doesnt seem to work" — both symptoms, same root
                    // cause). A plain tap on a dedicated button has no such ambiguity.
                    // Disabled during playback along with Paste, above — entering multi-select
                    // while a sequence is actively playing isn't a meaningful combination, and
                    // in practice this button being disabled is also what keeps the
                    // Cancel/Copy/Trash row (beatSelectionMode's other branch, above) entirely
                    // unreachable during playback without needing its own separate gating.
                    Button {
                        beatSelectionMode = true
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 22))
                            .foregroundColor(beats.isEmpty ? .gray.opacity(0.4) : .gray)
                    }
                    .disabled(beats.isEmpty || showBeatPlayback)
                    .padding(.trailing, 12)
                }
            }
        }
        // No more group-wide .disabled(showBeatPlayback) here — that used to block Play itself
        // and every beatStrip thumbnail along with everything else, which is exactly backwards
        // from what Eddie asked for: "get rid of the play buttons popup and just use the play
        // button in the frame row area... if you tap a frame it should show that frame and
        // play from there." Play/Stop and the thumbnails need to stay live during playback now;
        // Paste and Select are gated individually above instead.
    }

    /// Live playback, rendered directly on top of the real canvas rather than as a .sheet —
    /// inserted as the last sibling inside the same GeometryReader the real canvas content
    /// renders in (see body), so it lands in exactly the same position/size with no modal
    /// transition. This is the whole point of moving off .sheet: Eddie's framing was that a
    /// separate screen for playback creates a "subtle but strong" break in feel, even though
    /// BeatPlaybackView's content was already built to visually mirror the canvas.
    ///
    /// Deliberately reads only the cached beatPlaybackFrames/beatPlaybackDurations (populated
    /// by startBeatPlayback() in the Play button's own action) rather than computing them
    /// here — computing them here would call resolvedStamps(forBeat:) by way of
    /// commitCurrentBeat(), which mutates @State, from inside a view-building context.
    ///
    /// onStop is the one deliberate seam between playback and editing: BeatPlaybackView
    /// reports back which beat is nearest to wherever it stopped, and this hands off to the
    /// exact same switchToBeat(_:) every beat-tap already uses — so a tap-to-stop mid-tween
    /// snaps the live editable canvas to its nearest real keyframe, matching Eddie's own
    /// framing exactly ("if you just stop it by tapping... anything tweened will jump to its
    /// keyframe position").
    @ViewBuilder
    var beatPlaybackOverlay: some View {
        if showBeatPlayback {
            BeatPlaybackView(
                frames: beatPlaybackFramesCache,
                transitionDurations: beatPlaybackDurationsCache,
                drawingLayers: drawingLayers,
                layerOrder: layerOrder,
                canvasSize: canvasSize,
                canvasColor: selectedCanvasColor,
                backgroundImage: canvasBackgroundImage,
                backgroundOffset: backgroundOffset,
                hiddenLayerIds: hiddenLayerIds,
                bgOpacity: bgOpacity,
                bgBlur: bgBlur,
                bgBrightness: bgBrightness,
                bgSaturation: bgSaturation,
                onStop: { nearestBeat in
                    switchToBeat(nearestBeat)
                    showBeatPlayback = false
                },
                // Called once per beat transition (not per tick) — see playbackHighlightBeat's
                // own comment for why this replaced an earlier, laggier @Binding approach.
                // Deliberately a PLAIN assignment, not wrapped in withAnimation — an earlier
                // version of this line did wrap it, and Eddie found a real, confirmed bug from
                // it on device: a stamp being moved/rotated across many beats (opacity never
                // touched) visibly faded in and out during playback. Root cause: withAnimation
                // at a @State mutation doesn't just animate that one value — it establishes an
                // animation transaction for the WHOLE re-render it triggers. Since
                // playbackHighlightBeat lives on DrawScreen, mutating it under withAnimation
                // swept DrawScreen's entire re-rendered subtree into that transaction —
                // including BeatPlaybackView's own independently, continuously-changing stamp
                // opacity (driven by its own 30fps tick, nothing to do with the strip) — and
                // that unrelated opacity change got animated along with it. The crossfade
                // itself now comes from a narrowly-scoped `.animation(value:)` attached
                // directly to the strip thumbnails in beatStrip below, which only ever affects
                // that one view's own modifiers — it cannot leak into the canvas the way a
                // broad withAnimation(...) { ... } at the mutation site can.
                onTransitionStart: { targetBeat, _ in
                    playbackHighlightBeat = targetBeat
                },
                // Where THIS instance of BeatPlaybackView starts its tween from — read once,
                // at construction time, via BeatPlaybackView's custom init. currentBeatIndex
                // can keep changing after that (retargetPlayback(to:) updates it whenever a
                // thumbnail is tapped mid-playback) without affecting an already-running
                // instance; .id(playbackGeneration) below is what forces a brand new instance
                // (and therefore a fresh read of startBeat) to actually pick up a retarget.
                startBeat: currentBeatIndex
            )
            // Forces a full teardown/rebuild of BeatPlaybackView — including a fresh init, so
            // its private transitionIndex/timer restart cleanly — every time playback (re)starts
            // from a specific beat. Without this, retargetPlayback(to:) changing currentBeatIndex
            // while showBeatPlayback stays continuously true would just update this same live
            // instance's `let startBeat` property, which SwiftUI does NOT re-seed @State from
            // (that only happens once, at init). Bumped in both startBeatPlayback() and
            // retargetPlayback(to:).
            .id(playbackGeneration)
        }
    }

    func pushUndoSnapshot() {
        undoStack.append(CanvasSnapshot(
            drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder,
            backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset,
            bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation))
        redoStack = []
        // Fold whatever's currently on screen into the beat it belongs to, so a stamp
        // dragged/rotated/resized while a non-zero beat is current isn't lost the next time
        // the beat strip switches away or the doodle saves. No-op (and free) for every
        // ordinary doodle that's never been forked into multiple beats — see
        // commitCurrentBeat() near currentSkadoodleDocument().
        commitCurrentBeat()
    }

    /// v1 voice command dispatch — experimental, see CLAUDE.md. Deliberately mirrors each
    /// existing button's own logic rather than refactoring those buttons to share code,
    /// per "never touch working code unless directly related" — this is additive only.
    func handleVoiceCommand(_ token: String) {
        // Reaching this function at all means something just matched for real — that should
        // always win over a still-showing "Unrecognized" flash from a moment ago, immediately,
        // not after its own timer runs out. The stale dismiss timer (if one's still pending)
        // finding this already nil when it fires is harmless.
        voiceUnrecognizedFlashText = nil

        // Tree navigation — "up" steps the currently-displayed category up to its parent
        // (e.g. say "styles" then "up" -> back to Tools, with Styles highlighted so you can
        // see where you came from). Not a category word itself and not a real executed
        // command, so it's handled before the categorized-token guard below rather than
        // falling into either branch of it.
        if token == "up" {
            if let current = voiceMenuDisplay,
               let parentKey = VoiceCommandManager.categoryParent[current.categoryKey],
               let parentCategory = VoiceCommandManager.voiceMenuCategories[parentKey] {
                voiceMenuDisplay = (category: parentCategory, categoryKey: parentKey, highlightedToken: current.categoryKey)
            } else if let toolsCategory = VoiceCommandManager.voiceMenuCategories["menuTools"] {
                // Nothing displayed, or already at the root (Tools has no parent) — default
                // to showing Tools, same as turning voice mode on.
                voiceMenuDisplay = (category: toolsCategory, categoryKey: "menuTools", highlightedToken: nil)
            }
            return
        }

        // Every categorized word — a bare category word ("styles") OR one of its options
        // ("marker") — shows the SAME readout: that category's name plus its full option
        // list, with the specific option highlighted only if one was actually said (not just
        // the category itself). A bare category word stops here, no action to perform; an
        // option word falls through to the switch below to actually execute.
        if let categoryKey = VoiceCommandManager.tokenToCategoryKey[token],
           let category = VoiceCommandManager.voiceMenuCategories[categoryKey] {
            voiceMenuDisplay = (category: category, categoryKey: categoryKey, highlightedToken: token == categoryKey ? nil : token)
            if token == categoryKey { return }
        } else {
            voiceMenuDisplay = nil
        }

        switch token {
        case "undo":
            guard !undoStack.isEmpty else { return }
            let cur = CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)
            redoStack.append(cur)
            let last = undoStack.removeLast()
            drawingLayers = last.drawingLayers
            placedStamps = last.stamps
            layerOrder = last.layerOrder
            canvasBackgroundImage = last.backgroundImage
            backgroundOffset = last.backgroundOffset
            bgOpacity = last.bgOpacity
            bgBlur = last.bgBlur
            bgBrightness = last.bgBrightness
            bgSaturation = last.bgSaturation
            if let sid = selectedStampId, !placedStamps.contains(where: { $0.id == sid }) {
                selectedStampId = nil; showStampMagicMenu = false
            }
            ensureLayerSelection()

        case "red": setVoiceColor(.red)
        case "blue": setVoiceColor(.blue)
        case "green": setVoiceColor(.green)
        case "black": setVoiceColor(.black)
        case "yellow": setVoiceColor(.yellow)
        // Rest of the real palette (paletteColors, DrawingEngine.swift) — referenced by index
        // rather than re-declaring color values, so voice always matches whatever the actual
        // pickers show even if the palette is edited later. Indices per that array's own
        // ordering: 1=white, 3=orange, 7=purple, 8=light blue, 9=brown, 10=flesh, 11=gray,
        // 12=pink, 13=violet, 14=teal, 15=dark teal, 16=forest green, 17=lime, 18=navy,
        // 19=maroon, 20=gold, 21=dark gold, 22=dark gray, 23=light gray.
        case "white": setVoiceColor(paletteColors[1])
        case "orange": setVoiceColor(paletteColors[3])
        case "purple": setVoiceColor(paletteColors[7])
        case "lightBlue": setVoiceColor(paletteColors[8])
        case "brown": setVoiceColor(paletteColors[9])
        case "flesh": setVoiceColor(paletteColors[10])
        case "gray": setVoiceColor(paletteColors[11])
        case "pink": setVoiceColor(paletteColors[12])
        case "violet": setVoiceColor(paletteColors[13])
        case "teal": setVoiceColor(paletteColors[14])
        case "darkTeal": setVoiceColor(paletteColors[15])
        case "forestGreen": setVoiceColor(paletteColors[16])
        case "lime": setVoiceColor(paletteColors[17])
        case "navy": setVoiceColor(paletteColors[18])
        case "maroon": setVoiceColor(paletteColors[19])
        case "gold": setVoiceColor(paletteColors[20])
        case "darkGold": setVoiceColor(paletteColors[21])
        case "darkGray": setVoiceColor(paletteColors[22])
        case "lightGray": setVoiceColor(paletteColors[23])

        case "thicker": stepLineWidth(thicker: true)
        case "thinner": stepLineWidth(thicker: false)

        case "eraserOn": isEraser = true
        case "eraserOff": isEraser = false

        // Mirrors the real toolbar "Clear" button 1:1 (its own Button action closure, further
        // down this file) — including its own conditional behavior: if only ONE of
        // {background, drawings, stamps} exists, clear that one thing directly, same as the
        // real button does with no confirmation needed for a single, obvious target. If 2+
        // exist, this doesn't guess which ones — it opens the SAME real confirmation dialog
        // (showClearSheet) the button opens, requiring an actual tap to confirm, same
        // destructive-action safety net as the manual button already has. No-op if the canvas
        // is already empty, matching the real button's `.disabled` state. Aug 16: also mirrors
        // the real button's face-mode branch — "clear" while face mode is on resets the live
        // paint texture, not the (hidden, irrelevant) real canvas.
        case "clear":
            guard !isLiveFaceCanvasEnabled else {
                faceCanvasClearToken += 1
                return
            }
            guard !(allLinesEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil) else { return }
            let thingCount = (allLinesEmpty ? 0 : 1) + (placedStamps.isEmpty ? 0 : 1) + (canvasBackgroundImage != nil ? 1 : 0)
            if thingCount == 1 {
                pushUndoSnapshot()
                if canvasBackgroundImage != nil {
                    canvasBackgroundImage = nil; backgroundOffset = .zero; backgroundZoom = 1.0
                } else if !allLinesEmpty {
                    let stampEntries = layerOrder.filter { if case .stamp = $0 { return true } else { return false } }
                    drawingLayers = []
                    layerOrder = stampEntries
                    hiddenLayerIds = hiddenLayerIds.intersection(Set(placedStamps.map { $0.id }))
                    userSelectedLayerId = nil
                    lastStrokeWasEraser = false
                    chapterBreaks = []
                    targetContentDurationSeconds = 20
                } else if !placedStamps.isEmpty {
                    placedStamps = []
                    drawingLayers = []
                    layerOrder = []
                    stampUndoStack = []; stampRedoStack = []
                    hiddenLayerIds = []
                    selectedStampId = nil; showStampMagicMenu = false
                    userSelectedLayerId = nil
                    lastStrokeWasEraser = false
                    chapterBreaks = []
                    targetContentDurationSeconds = 20
                }
            } else {
                showClearSheet = true
            }

        case "pencil": setVoicePenType(.pencil)
        case "ink": setVoicePenType(.ink)
        case "marker": setVoicePenType(.marker)
        case "neon": setVoicePenType(.neon)
        case "hairy": setVoicePenType(.hairy)
        case "vine": setVoicePenType(.vine)
        case "brush": setVoicePenType(.brush)
        case "chalk": setVoicePenType(.chalk)
        case "calligraphy": setVoicePenType(.calligraphy)
        case "gradient": setVoicePenType(.gradient)
        case "alternating": setVoicePenType(.alternating)
        case "reactive": setVoicePenType(.reactive)
        case "rainbow": setVoicePenType(.rainbow)
        case "watercolor": setVoicePenType(.watercolor)
        case "spray": setVoicePenType(.spray)
        case "airbrush": setVoicePenType(.airbrush)
        case "smoke": setVoicePenType(.smoke)
        case "split": setVoicePenType(.split)
        case "trim": setVoicePenType(.trim)
        case "tube": setVoicePenType(.tube)
        case "braid": setVoicePenType(.braid)
        case "thorns": setVoicePenType(.thorns)
        case "ladder": setVoicePenType(.ladder)
        case "chain": setVoicePenType(.chain)
        case "splatter": setVoicePenType(.splatter)
        case "confetti": setVoicePenType(.confetti)
        case "hearts": setVoicePenType(.hearts)
        case "sparkle": setVoicePenType(.sparkle)
        case "dotted": setVoicePenType(.dotted)
        case "dashed": setVoicePenType(.dashed)
        case "bubble": setVoicePenType(.bubble)
        case "stars": setVoicePenType(.stars)

        case "newLayer":
            pushUndoSnapshot()
            let newLayer = DrawingLayer()
            drawingLayers.append(newLayer)
            if let stampId = selectedStampId,
               let stampIdx = layerOrder.firstIndex(where: { $0.id == stampId }) {
                layerOrder.insert(.drawing(newLayer.id), at: stampIdx + 1)
            } else if let selectedId = userSelectedLayerId,
               let selIdx = layerOrder.firstIndex(where: { $0.id == selectedId }) {
                layerOrder.insert(.drawing(newLayer.id), at: selIdx + 1)
            } else {
                layerOrder.append(.drawing(newLayer.id))
            }
            userSelectedLayerId = newLayer.id
            explicitLayerSelection = true
            pendingInsertAboveStampId = nil
            selectedStampId = nil
            showStampMagicMenu = false

        case "topLayer": createAndSwitchLayer(atTop: true)
        case "bottomLayer": createAndSwitchLayer(atTop: false)

        // Step/jump reorder for whichever entry is actually SELECTED — a stamp if one is
        // (selectedStampId), else the drawing layer (userSelectedLayerId). moveStampLayer
        // itself is already fully generic (just looks up a plain UUID's position in
        // layerOrder, a mix of .drawing/.stamp entries — see LayerEntry.id), so no change
        // needed there.
        //
        // Real bug, found via Eddie's exact repro: these previously read ONLY
        // userSelectedLayerId, never selectedStampId — but activateStamp(id:) (called when a
        // stamp is tapped/selected) REPURPOSES userSelectedLayerId to point at whichever
        // drawing layer sits directly ABOVE that stamp (for "where does the next stroke go"),
        // or leaves it stale/unchanged if there's no drawing layer directly above (e.g. the
        // stamp is frontmost). So with a stamp selected, "move up" was silently moving some
        // OTHER, unrelated drawing layer instead of the stamp — Eddie's case: stamp in
        // position 3 (frontmost) selected, "move up" moved the DRAWING layer in position 2
        // instead, because userSelectedLayerId was stale-pointing there. Looked like a
        // direction bug (previously "fixed" by inverting forward, which was wrong — see the
        // reverted entry above), but was actually a wrong-TARGET bug the whole time; the
        // forward=true="up" mapping was correct.
        //
        // forward=true means "toward the front/top" (layerOrder's high-index end — confirmed
        // from the actual canvas ZStack: `ForEach(layerOrder) { layerEntryView(entry) }` draws
        // LATER array entries on top, and the panel shows layerOrder.reversed(), so index
        // count-1 is both frontmost on canvas AND topmost in the panel list).
        case "moveLayerFront":
            if let id = selectedStampId ?? userSelectedLayerId { moveStampLayer(id: id, forward: true, toExtreme: true) }
        case "moveLayerBack":
            if let id = selectedStampId ?? userSelectedLayerId { moveStampLayer(id: id, forward: false, toExtreme: true) }
        case "moveLayerUp":
            if let id = selectedStampId ?? userSelectedLayerId { moveStampLayer(id: id, forward: true, toExtreme: false) }
        case "moveLayerDown":
            if let id = selectedStampId ?? userSelectedLayerId { moveStampLayer(id: id, forward: false, toExtreme: false) }
        case "openLayers":
            withAnimation(.easeInOut(duration: 0.25)) { showLayersPanel = true }
        case "closeLayers":
            withAnimation(.easeInOut(duration: 0.2)) { showLayersPanel = false }

        // Pure selection — mirrors tapping a chip in the real panel (layerChipView's own
        // onTapGesture), doesn't move or change anything, just retargets what's current.
        // Already correctly checked selectedStampId first (the pattern the Move cases above
        // were missing) — untouched.
        case "selectUp": selectAdjacentLayer(forward: true, toExtreme: false)
        case "selectDown": selectAdjacentLayer(forward: false, toExtreme: false)
        case "selectTop": selectAdjacentLayer(forward: true, toExtreme: true)
        case "selectBottom": selectAdjacentLayer(forward: false, toExtreme: true)

        // Rest of the real per-layer-chip actions — now also checking selectedStampId first,
        // same fix as the Move cases above, since every one of these had the identical
        // wrong-target risk whenever a stamp (not a drawing layer) was actually selected.
        case "deleteLayer":
            if let id = selectedStampId { deleteLayerEntry(.stamp(id)) }
            else if let id = userSelectedLayerId { deleteLayerEntry(.drawing(id)) }
        case "hideLayer":
            // Mirrors the real "···" menu's Hide Layer exactly, including the part voice was
            // missing: reassign selection to the topmost still-visible drawing layer after
            // hiding — voice always hides whatever's currently selected (unlike the real menu,
            // which can hide any chip regardless of selection), so this reassignment always
            // applies here, not just conditionally. Otherwise the selection is left pointing at
            // something now invisible, which is exactly what looked broken/confusing when
            // testing this live.
            if let id = selectedStampId ?? userSelectedLayerId {
                hiddenLayerIds.insert(id)
                reassignSelectionIfHidden()
            }
        case "showLayer":
            if let id = selectedStampId ?? userSelectedLayerId { hiddenLayerIds.remove(id) }
        case "duplicateLayer":
            // duplicateDrawingLayer/duplicateStamp are genuinely different underlying
            // functions (not one generic call like deleteLayerEntry/moveStampLayer), so this
            // branches instead of picking one id source.
            if let id = selectedStampId { duplicateStamp(id: id) }
            else if let id = userSelectedLayerId { duplicateDrawingLayer(layerId: id) }
        case "extractLayer":
            // Deliberately drawing-layer-only — "extract as stamp" doesn't mean anything for
            // an entry that's already a stamp. Explicitly requires selectedStampId == nil
            // (rather than just falling back like the others) so a stale userSelectedLayerId
            // can't silently extract the WRONG drawing layer while a stamp is actually selected
            // — same stale-id trap the Move cases had, guarded against here instead of reused.
            if selectedStampId == nil, let id = userSelectedLayerId {
                extractDrawingLayerAsStamp(layerId: id)
            }
        case "layerOpaque": stepSelectedLayerOpacity(increase: true)
        case "layerTransparent": stepSelectedLayerOpacity(increase: false)

        // Bulk visibility — span every layerOrder entry (drawing layers AND stamps), same as
        // hiddenLayerIds itself already applies to both.
        case "showAll":
            hiddenLayerIds.subtract(layerOrder.map { $0.id })
        case "hideAll":
            hiddenLayerIds.formUnion(layerOrder.map { $0.id })
            reassignSelectionIfHidden()
        case "hideOthers":
            // The currently selected entry is explicitly excluded, so it can never end up
            // hidden by this — no reassignment call needed here, unlike hideAll/hideLayer.
            let keepId = selectedStampId ?? userSelectedLayerId
            hiddenLayerIds.formUnion(layerOrder.map { $0.id }.filter { $0 != keepId })
        case "showOthers":
            let keepId = selectedStampId ?? userSelectedLayerId
            hiddenLayerIds.subtract(layerOrder.map { $0.id }.filter { $0 != keepId })

        // Opens the REAL stamp picker sheet (StampToolButton's own showPicker) via its
        // voiceOpenTrigger hook — corrected per Eddie's catch: this used to just flip
        // isStampMode (draw/stamp interaction mode), which isn't "open the palette" at all.
        case "openStamps":
            voiceOpenStampsTrigger.toggle()

        // Stamps — all act on selectedStampId (whichever stamp is currently tapped/selected
        // on canvas). No-ops (guard returns) if nothing's selected, same as the real
        // StampMagicMenu buttons only appearing once a stamp is selected in the first place.
        case "flip": flipSelectedStamp()
        case "rotate": rotateSelectedStamp()
        case "bigger": resizeSelectedStamp(bigger: true)
        case "smaller": resizeSelectedStamp(bigger: false)
        case "forward":
            if let id = selectedStampId { moveStampLayer(id: id, forward: true, toExtreme: false) }
        case "backward":
            if let id = selectedStampId { moveStampLayer(id: id, forward: false, toExtreme: false) }
        case "front":
            if let id = selectedStampId { moveStampLayer(id: id, forward: true, toExtreme: true) }
        case "back":
            if let id = selectedStampId { moveStampLayer(id: id, forward: false, toExtreme: true) }
        case "delete": deleteSelectedStamp()
        case "duplicate": duplicateSelectedStamp()

        // Background — stepped nudges mirroring BackgroundEditorView's real sliders, same
        // pattern as stepLineWidth (thicker/thinner). "removeBackground" mirrors the real
        // "Clear Background" action; "cameraRoll" opens the real background photo picker.
        case "opaque": stepBgOpacity(increase: true)
        case "transparent": stepBgOpacity(increase: false)
        case "blurrier": stepBgBlur(increase: true)
        case "clearer": stepBgBlur(increase: false)
        case "brighter": stepBgBrightness(increase: true)
        case "darker": stepBgBrightness(increase: false)
        case "vivid": stepBgSaturation(increase: true)
        case "dull": stepBgSaturation(increase: false)
        case "removeBackground":
            guard canvasBackgroundImage != nil else { return }
            pushUndoSnapshot()
            canvasBackgroundImage = nil
            backgroundOffset = .zero
            backgroundZoom = 1.0
        case "cameraRoll": showCanvasImagePicker = true

        default: break
        }
    }

    /// Shared by "top layer" / "bottom layer" voice commands — two fixed, predictable anchors
    /// (as opposed to "new layer"'s existing behavior of inserting just above whatever's
    /// currently selected) so depth can be jumped without ever needing the layers panel open.
    /// atTop: true = very top of the whole stack. false = very bottom, directly above the
    /// background.
    ///
    /// If a stroke is actively in progress, splits it live — same technique as
    /// setVoiceColor(_:): finalize everything drawn so far onto the CURRENT layer, then
    /// seamlessly continue the same physical touch as a new line on the NEW layer. Order
    /// matters: the split must happen (and read activeLayerLinesBinding) BEFORE
    /// userSelectedLayerId changes, since that binding always targets whichever layer is
    /// currently active.
    private func createAndSwitchLayer(atTop: Bool) {
        var continuingLine: DrawingLine? = nil
        if var splitLine = currentLine, splitLine.points.count > 1 {
            splitLine.timestamp = Date()
            activeLayerLinesBinding.wrappedValue.append(splitLine)
            if let last = splitLine.points.last {
                continuingLine = DrawingLine(
                    points: [last],
                    widths: [splitLine.widths.last ?? lineWidth],
                    color: splitLine.color,
                    lineWidth: lineWidth,
                    isEraser: splitLine.isEraser,
                    penType: splitLine.penType,
                    colorB: splitLine.colorB
                )
            }
        } else {
            // Not mid-stroke — this is a standalone action, so it needs its own undo step
            // (matches the existing "new layer" button/command's behavior). When splitting
            // mid-stroke instead, deliberately skip this: the whole physical gesture already
            // got one undo step from onBeforeDraw at stroke-start, and a live color/layer
            // change partway through shouldn't fragment that into extra undo steps.
            pushUndoSnapshot()
        }

        let newLayer = DrawingLayer()
        drawingLayers.append(newLayer)
        if atTop {
            layerOrder.append(.drawing(newLayer.id))
        } else {
            layerOrder.insert(.drawing(newLayer.id), at: 0)
        }
        userSelectedLayerId = newLayer.id
        explicitLayerSelection = true
        pendingInsertAboveStampId = nil
        selectedStampId = nil
        showStampMagicMenu = false

        if let continuingLine {
            currentLine = continuingLine
        }
    }

    /// "thicker"/"thinner" voice commands. Reported by Eddie: saying these worked, but felt
    /// inconsistent and left the thickness palette showing nothing selected afterward. Root
    /// cause: the original implementation just added/subtracted a flat 4pt from lineWidth,
    /// which almost never lands exactly on one of ThicknessPanel's actual preset steps (that
    /// palette highlights via exact equality) — and a flat 4pt is a barely-visible ~3% change
    /// at the heavy end (near 130) versus a 100% change at the thin end (near 4), which is
    /// exactly the "doesn't seem to change much" Eddie felt at max thickness. Fixed by
    /// stepping to the actual next/previous preset in ThicknessPanel.presetSizes (single
    /// source of truth, shared with the palette itself) — always lands exactly on a value the
    /// palette highlights, and persists to UserDefaults the same way manually tapping a preset
    /// does, so it survives an app relaunch consistently either way.
    private func stepLineWidth(thicker: Bool) {
        let presets = ThicknessPanel.presetSizes(isPad: UIDevice.current.userInterfaceIdiom == .pad)
        if thicker {
            lineWidth = presets.first(where: { $0 > lineWidth }) ?? presets.last ?? lineWidth
        } else {
            lineWidth = presets.last(where: { $0 < lineWidth }) ?? presets.first ?? lineWidth
        }
        UserDefaults.standard.set(Double(lineWidth), forKey: isEraser ? "lastEraserWidth" : "lastLineWidth")
    }

    // MARK: - Voice: Stamps
    // Each mirrors a real StampMagicMenu button's own logic (see stampMagicMenuView's
    // onTransform/onDelete/onDupe/onResizeBy closures) 1:1, but reads the target stamp from
    // selectedStampId directly instead of a captured `id` — voice has no gesture of its own
    // to have already selected a stamp through, it just acts on whatever's currently selected.
    // No-op (nothing happens) if no stamp is selected, same as those buttons only existing
    // once one is.

    /// Horizontal flip only, for now — the real menu has separate flipH/flipV buttons, voice
    /// only exposes one "Flip" word. Matches onTransform's .flipH case exactly.
    private func flipSelectedStamp() {
        guard let id = selectedStampId, let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        placedStamps[idx].flipX.toggle()
    }

    /// Matches onTransform's .rotate90 case exactly — a fixed 90° step per call.
    private func rotateSelectedStamp() {
        guard let id = selectedStampId, let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        placedStamps[idx].rotation = (placedStamps[idx].rotation + 90).truncatingRemainder(dividingBy: 360)
    }

    /// Matches onResizeBy's own size/width/height-ratio logic, but a fixed ±20% step instead
    /// of a drag delta — no undo push, same as onResizeBy's own continuous-drag behavior
    /// (only onStampPanBegan pushes undo, once, at the start of a whole drag gesture).
    private func resizeSelectedStamp(bigger: Bool) {
        guard let id = selectedStampId, let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
        let oldSize = max(placedStamps[idx].size, 1)
        let newSize = max(20, oldSize * (bigger ? 1.2 : 0.8))
        let ratio = newSize / oldSize
        placedStamps[idx].size = newSize
        if placedStamps[idx].stampWidth  > 0 { placedStamps[idx].stampWidth  *= ratio }
        if placedStamps[idx].stampHeight > 0 { placedStamps[idx].stampHeight *= ratio }
    }

    /// Matches onDelete exactly.
    private func deleteSelectedStamp() {
        guard let id = selectedStampId else { return }
        pushUndoSnapshot()
        placedStamps.removeAll { $0.id == id }
        removeStampFromLayerOrder(id)
        showStampMagicMenu = false
        selectedStampId = nil
    }

    /// Matches onDupe exactly, field-for-field.
    private func duplicateSelectedStamp() {
        guard let id = selectedStampId, let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot()
        let src = placedStamps[idx]
        let dupePosX: CGFloat = min(src.position.x + src.size * 0.6, canvasSize.width  - src.size / 2)
        let dupePosY: CGFloat = min(src.position.y + src.size * 0.6, canvasSize.height - src.size / 2)
        var dupe = PlacedStamp(emoji: src.emoji, position: CGPoint(x: dupePosX, y: dupePosY), size: src.size,
                              rotation: src.rotation, opacity: src.opacity,
                              flipX: src.flipX, flipY: src.flipY, flipStep: src.flipStep,
                              customImageId: src.customImageId,
                              stampText: src.stampText, fontName: src.fontName,
                              textColor: src.textColor, textBgColor: src.textBgColor,
                              stampWidth: src.stampWidth, stampHeight: src.stampHeight)
        dupe.inlineImage = src.inlineImage
        dupe.fontStyle = src.fontStyle
        dupe.textAlignment = src.textAlignment
        dupe.shadowEnabled = src.shadowEnabled
        dupe.shadowColor = src.shadowColor
        dupe.shadowBlur = src.shadowBlur
        dupe.shadowOffsetX = src.shadowOffsetX
        dupe.shadowOffsetY = src.shadowOffsetY
        dupe.snugWidthRatio = src.snugWidthRatio
        dupe.snugHeightRatio = src.snugHeightRatio
        appendStampToLayer(dupe)
        selectedStampId = dupe.id
        showStampMagicMenu = true
    }

    // MARK: - Voice: Layers
    // Selection, opacity, and the rest of the real per-layer-chip actions. Reorder
    // (moveLayerFront/Back/Up/Down, in the switch above) already reuses moveStampLayer as-is;
    // deleteLayer/hideLayer/showLayer/duplicateLayer/extractLayer (also in the switch) each
    // call an existing function directly, no new helper needed for those.

    /// Mirrors layerChipView's own onTapGesture exactly (stamp branch calls activateStamp,
    /// drawing branch sets userSelectedLayerId directly) — just retargets which entry is
    /// current, doesn't touch layerOrder at all. Steps through the FULL unified stack (drawing
    /// layers and stamps together), same as the real chip list itself is one unified List.
    private func selectAdjacentLayer(forward: Bool, toExtreme: Bool) {
        guard !layerOrder.isEmpty else { return }
        let currentId = selectedStampId ?? userSelectedLayerId
        let currentIdx = currentId.flatMap { id in layerOrder.firstIndex(where: { $0.id == id }) }
        let targetIdx: Int
        if toExtreme {
            targetIdx = forward ? layerOrder.count - 1 : 0
        } else if let currentIdx {
            targetIdx = forward ? min(currentIdx + 1, layerOrder.count - 1)
                                 : max(currentIdx - 1, 0)
        } else {
            targetIdx = forward ? layerOrder.count - 1 : 0
        }
        switch layerOrder[targetIdx] {
        case .stamp(let id):
            activateStamp(id: id)
        case .drawing(let id):
            userSelectedLayerId = id
            explicitLayerSelection = true
            selectedStampId = nil
            showStampMagicMenu = false
        }
    }

    /// Steps the SELECTED drawing layer's own opacity directly, same "step, don't open a
    /// manual sheet" choice already made for Background — bypasses the real Opacity sheet
    /// (LayerOpacitySheet) entirely. No undo push, same many-small-taps reasoning as
    /// resizeSelectedStamp/stepBg*.
    private func stepSelectedLayerOpacity(increase: Bool) {
        let delta = increase ? 0.15 : -0.15
        // Stamp first (same selectedStampId ?? userSelectedLayerId precedence as everything
        // else in this Layers block) — placedStamps has its own opacity field too, same as
        // the real LayerOpacitySheet already treats both generically via a shared targetId.
        if let id = selectedStampId, let idx = placedStamps.firstIndex(where: { $0.id == id }) {
            placedStamps[idx].opacity = min(1.0, max(0.0, placedStamps[idx].opacity + delta))
            return
        }
        guard let id = userSelectedLayerId,
              let idx = drawingLayers.firstIndex(where: { $0.id == id }) else { return }
        drawingLayers[idx].opacity = min(1.0, max(0.0, drawingLayers[idx].opacity + delta))
    }

    /// Shared fallback for whenever a hide operation might have just hidden whatever's
    /// currently selected — covers BOTH real fallback behaviors the manual "···" menu already
    /// has, depending on entry type: a hidden STAMP just gets deselected (matches the real
    /// menu's own "Deselect hidden stamp — close magic menu"); a hidden DRAWING layer gets
    /// reassigned to the topmost still-visible drawing layer instead (matches the real menu's
    /// own equivalent fallback). Used by hideLayer, hideAll — NOT hideOthers, which excludes
    /// the current selection from being hidden in the first place, so it never applies there.
    private func reassignSelectionIfHidden() {
        if let id = selectedStampId, hiddenLayerIds.contains(id) {
            selectedStampId = nil
            showStampMagicMenu = false
        }
        if let id = userSelectedLayerId, hiddenLayerIds.contains(id) {
            userSelectedLayerId = layerOrder.reversed().compactMap {
                if case .drawing(let lid) = $0, !hiddenLayerIds.contains(lid) { return lid }
                return nil
            }.first
        }
    }

    // MARK: - Voice: Background
    // Stepped nudges mirroring BackgroundEditorView's real sliders (bgOpacity 0.05...1,
    // bgBlur 0...20, bgBrightness -0.5...0.5, bgSaturation 0...1) — same "step, don't drag"
    // pattern as stepLineWidth. No undo push, same reasoning as resizeSelectedStamp: these are
    // many-small-taps adjustments, not one-shot decisions (matches thicker/thinner, which also
    // don't push undo).

    private func stepBgOpacity(increase: Bool) {
        bgOpacity = min(1.0, max(0.05, bgOpacity + (increase ? 0.15 : -0.15)))
    }
    private func stepBgBlur(increase: Bool) {
        bgBlur = min(20.0, max(0.0, bgBlur + (increase ? 3.0 : -3.0)))
    }
    private func stepBgBrightness(increase: Bool) {
        bgBrightness = min(0.5, max(-0.5, bgBrightness + (increase ? 0.1 : -0.1)))
    }
    private func stepBgSaturation(increase: Bool) {
        bgSaturation = min(1.0, max(0.0, bgSaturation + (increase ? 0.15 : -0.15)))
    }

    /// Mirrors the existing custom-color-picker callback's own logic (see the
    /// `.colorPickerSheet` call site above) — promote to front of recentColors, select it,
    /// and drop out of eraser mode the same way manually picking a color already does.
    ///
    /// If a stroke is actively in progress when this fires, split it right here: finalize
    /// everything drawn so far as its own committed line (in the OLD color), then seamlessly
    /// continue the same physical touch/pencil-down as a brand new line in the NEW color —
    /// same finger-down, same gesture, no interruption. This is the actual point of voice
    /// color commands (change color live, mid-stroke, hands-free) — an earlier version of
    /// this fix only patched the picker's after-the-fact display and never did this.
    private func setVoiceColor(_ color: Color) {
        if var splitLine = currentLine, splitLine.points.count > 1 {
            splitLine.timestamp = Date()
            activeLayerLinesBinding.wrappedValue.append(splitLine)
            // Deliberately NOT going through the onStrokeCommitted resync path for this
            // split-off old segment — that would reorder recentColors/selectedColorIndex
            // back to splitLine's (old) color, undoing the very change this function exists
            // to make. The normal resync still runs later, when the new (correctly-colored)
            // continuation segment itself eventually commits on pen-lift.
            if let last = splitLine.points.last {
                currentLine = DrawingLine(
                    points: [last],
                    widths: [splitLine.widths.last ?? lineWidth],
                    color: color,
                    lineWidth: lineWidth,
                    isEraser: false,
                    penType: splitLine.penType,
                    colorB: splitLine.colorB
                )
            }
        }
        recentColors = RecentColors.add(color)
        selectedColorIndex = 0
        if isEraser { swap(&lineWidth, &otherWidth) }
        isEraser = false
    }

    /// Same live-split technique as setVoiceColor(_:) above, for the same reason: penType is
    /// a DrawingLine field locked in at stroke-start, so without splitting, a voice pen-style
    /// change wouldn't visibly apply until the *next* stroke. Persists to UserDefaults the
    /// same way the manual Pen Studio picker does (PenStudioSheet, DrawScreen.swift ~line
    /// 821: `pen.displayName.lowercased()`), so it survives a relaunch consistently either way.
    private func setVoicePenType(_ type: PenType) {
        if var splitLine = currentLine, splitLine.points.count > 1 {
            splitLine.timestamp = Date()
            activeLayerLinesBinding.wrappedValue.append(splitLine)
            if let last = splitLine.points.last {
                currentLine = DrawingLine(
                    points: [last],
                    widths: [splitLine.widths.last ?? lineWidth],
                    color: splitLine.color,
                    lineWidth: lineWidth,
                    isEraser: false,
                    penType: type,
                    colorB: splitLine.colorB
                )
            }
        }
        currentPenType = type
        UserDefaults.standard.set(type.displayName.lowercased(), forKey: "lastPenTypeName")
        if isEraser { swap(&lineWidth, &otherWidth) }
        isEraser = false
    }

    /// Replaces the old tiny "listening…" text that lived directly above the mic button —
    /// Eddie reported it wasn't visible/legible enough, and separately, it turned out to be
    /// silently clipped once the toolbar row became a horizontal ScrollView (negative-offset
    /// overlay content poking above a ScrollView's own bounds gets clipped by the ScrollView).
    /// This strip lives between the canvas and the toolbar instead — outside any ScrollView,
    /// so nothing can clip it — and shows three things, most specific first: an open voice
    /// menu (category name + its items), a permission-denied message, or normal
    /// listening/confirmation feedback (last matched command, falling back to live partial
    /// transcription before anything's matched yet this session).
    @ViewBuilder
    var voiceStatusStrip: some View {
        // Fixed point sizes read as noticeably tiny on iPad's larger screen/viewing distance —
        // same reason ThicknessPanel already scales its own preset list by device. Bumped up
        // for iPad specifically rather than a single in-between size for both, so iPhone
        // (which was already legible) doesn't get a size it doesn't need.
        let isIPad = UIDevice.current.userInterfaceIdiom == .pad
        let iconSize: CGFloat = isIPad ? 20 : 13
        let textSize: CGFloat = isIPad ? 18 : 13
        let secondarySize: CGFloat = isIPad ? 16 : 13
        let vPad: CGFloat = isIPad ? 14 : 8

        if let flashText = voiceUnrecognizedFlashText {
            // Highest priority, but deliberately temporary (see voiceUnrecognizedFlashText's
            // doc comment) — shows what was heard plus "Unrecognized" for a few seconds, then
            // clears itself automatically, revealing whatever's underneath (voiceMenuDisplay
            // or plain listening) untouched, exactly as it was before this fired.
            let heardDisplay = flashText.isEmpty ? "…"
                : (flashText.count > 40 ? String(flashText.prefix(40)) + "…" : flashText)
            VStack(alignment: .leading, spacing: isIPad ? 4 : 2) {
                Text(heardDisplay)
                    .font(.system(size: textSize, weight: .medium))
                Text("Unrecognized")
                    .font(.system(size: secondarySize, weight: .semibold))
                    .foregroundColor(.orange)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, vPad)
            .background(Color.orange.opacity(0.15))
        } else if let display = voiceMenuDisplay {
            // Eddie's ask: tapping an option should execute it, same as saying it — good for
            // discovery (see what a word does before you trust yourself to say it) and a
            // fallback when the mic mishears something. Each item calls handleVoiceCommand
            // directly with its own token — identical dispatch path speech already uses, so a
            // tapped category item drills in exactly like saying it would, and a tapped leaf
            // command fires exactly like saying it would, no separate logic needed for either.
            //
            // This replaced a single concatenated Text (comma-separated, wrapped to multiple
            // lines) — SwiftUI Text concatenation has no way to attach a tap target to just one
            // segment, only to the whole Text as one unit, so per-item taps require separate
            // tappable views instead. Traded natural multi-line wrapping for horizontal
            // scrolling (same pattern already used for the toolbar and the pen color row) —
            // matters most for big lists like Pattern's 14 pens or Colors' 24 colors.
            VStack(alignment: .leading, spacing: isIPad ? 4 : 2) {
                // Eddie's ask: tapping the group TITLE (not just its options) should act like
                // saying "up" — go to the parent category, with the category just left
                // highlighted in that parent's list, exactly like handleVoiceCommand's "up"
                // token already does for real speech. Reusing that same token here rather than
                // duplicating its parent-lookup logic — a tap on the title is just another way
                // of saying "up". Chevron + tap only apply when there's an actual parent to go
                // to — Tools is the root (no entry in categoryParent), so it gets plain
                // non-tappable text instead of a misleading "up" affordance that would just
                // re-show Tools.
                let hasParent = VoiceCommandManager.categoryParent[display.categoryKey] != nil
                HStack(spacing: 4) {
                    if hasParent {
                        Image(systemName: "chevron.up")
                            .font(.system(size: textSize - 4, weight: .bold))
                    }
                    Text(display.category.name)
                        .font(.system(size: textSize, weight: .bold))
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if hasParent { handleVoiceCommand("up") }
                }
                // Eddie's ask: if the option a spoken command just highlighted is scrolled out
                // of sight, bring it into view — otherwise saying a word and having it match
                // is invisible unless you'd already manually scrolled to it. ScrollViewReader
                // + .id(item.token) (tokens are already unique per the "every item must be
                // unique" rule, so they're safe to use as scroll-target ids directly).
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: isIPad ? 8 : 6) {
                            ForEach(display.category.items, id: \.token) { item in
                                let isHighlighted = item.token == display.highlightedToken
                                Text(item.display)
                                    .font(.system(size: secondarySize, weight: isHighlighted ? .bold : .regular))
                                    .foregroundColor(isHighlighted ? .primary : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(isHighlighted ? Color.yellow.opacity(0.35) : Color.black.opacity(0.05))
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        handleVoiceCommand(item.token)
                                    }
                                    .id(item.token)
                            }
                        }
                    }
                    .onChange(of: display.highlightedToken) { _, newToken in
                        if let newToken {
                            withAnimation { proxy.scrollTo(newToken, anchor: .center) }
                        }
                    }
                    .onAppear {
                        if let token = display.highlightedToken {
                            proxy.scrollTo(token, anchor: .center)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, vPad)
            .background(Color.yellow.opacity(0.15))
        } else if voiceCommands.isListening || voiceCommands.authorizationDenied {
            HStack(spacing: isIPad ? 10 : 6) {
                Image(systemName: voiceCommands.authorizationDenied ? "exclamationmark.triangle.fill" : "waveform")
                    .font(.system(size: iconSize))
                    .foregroundColor(voiceCommands.authorizationDenied ? .orange : .red)
                if voiceCommands.authorizationDenied {
                    Text("Mic/speech permission denied")
                        .font(.system(size: textSize, weight: .medium))
                } else {
                    // Always show raw live transcription — whatever was actually said, matched
                    // or not, same as before this strip existed. The "✓ confirmed" line is
                    // additive, not a replacement: it shows the last command that actually
                    // fired, separately, so neither piece of information hides the other.
                    //
                    // Truncated to a fixed length, not shown in full — a stuck session (see
                    // maxSessionDuration in VoiceCommandManager, added after a real report of
                    // an entire phone call getting transcribed into this field) could otherwise
                    // dump a huge wall of text here. No reason to show any of that beyond
                    // enough to confirm the mic is picking something up.
                    let heard = voiceCommands.lastHeardText
                    let heardDisplay = heard.isEmpty ? "Listening…"
                        : (heard.count > 40 ? String(heard.prefix(40)) + "…" : heard)
                    // "Not recognized" used to render inline here — moved out to the
                    // voiceUnrecognizedFlashText overlay above (higher render priority, times
                    // out on its own), per Eddie's ask that an unrecognized utterance flash
                    // temporarily rather than permanently replace this line's own content.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(heardDisplay)
                            .font(.system(size: textSize, weight: .medium))
                        if !voiceCommands.lastFiredDisplay.isEmpty {
                            Text("✓ \(voiceCommands.lastFiredDisplay)")
                                .font(.system(size: secondarySize, weight: .semibold))
                                .foregroundColor(.green)
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, vPad)
            .background(Color(UIColor.secondarySystemBackground))
        }
    }

    // Place a stamp: append to placedStamps + layerOrder.
    // No empty drawing layer is created here — one will be lazily created on first stroke via onBeforeDraw.
    func appendStampToLayer(_ stamp: PlacedStamp) {
        if showLegacyImportBanner { withAnimation { showLegacyImportBanner = false } }
        placedStamps.append(stamp)
        // Priority: insert above the selected stamp if one is selected,
        // otherwise insert above the selected drawing layer.
        // Falls back to top of stack if neither is valid.
        if let selStampId = selectedStampId,
           let selIdx = layerOrder.firstIndex(where: { $0.id == selStampId }) {
            layerOrder.insert(.stamp(stamp.id), at: selIdx + 1)
        } else if let selId = userSelectedLayerId,
           let selIdx = layerOrder.firstIndex(where: {
               if case .drawing(let id) = $0 { return id == selId } else { return false }
           }) {
            layerOrder.insert(.stamp(stamp.id), at: selIdx + 1)
        } else {
            layerOrder.append(.stamp(stamp.id))
        }
        // Clear explicit selection so the next stroke creates a new layer above the stamp
        explicitLayerSelection = false
    }

    // Lazy binding to the active drawing layer's lines. Evaluates activeDrawingLayerIndex
    // at access time (not at SwiftUI render time), so it picks up a layer that
    // onBeforeDraw just created before the first stroke point is written.
    var activeLayerLinesBinding: Binding<[DrawingLine]> {
        Binding(
            get: {
                guard !drawingLayers.isEmpty else { return [] }
                return drawingLayers[activeDrawingLayerIndex].lines
            },
            set: {
                guard !drawingLayers.isEmpty else { return }
                drawingLayers[activeDrawingLayerIndex].lines = $0
            }
        )
    }

    @State private var showCanvasBgSheet: Bool = false
    @State private var bgNavPath = NavigationPath()
    @State private var bgPickerWasApplied: Bool = false
    @State private var bgSegmentationItem: SegmentationItem? = nil
@State private var canvasBackgroundImage: UIImage? = nil
    @State private var backgroundOffset: CGSize = .zero
    // Live pinch-zoom level for the background image, edited in BackgroundEditorView's
    // Effects screen. Mirrors backgroundOffset's role: both are transient, view-only
    // transforms applied on top of canvasBackgroundImage while the Effects sheet is open.
    // Never persisted (SkadoodleDocument/CanvasSnapshot) or threaded into the eraser/export
    // pipeline — the Effects sheet is modal, so no drawing/erasing/exporting can happen while
    // this is non-1.0. bakeBgTransform() flattens it into canvasBackgroundImage's actual
    // pixels on Done, and it's reset to 1.0 at that point (same as backgroundOffset resetting
    // to .zero) — by the time the canvas is interactive again, zoom is always back to identity.
    @State private var backgroundZoom: CGFloat = 1.0
    @State private var backgroundDragStart: CGSize = .zero

    // Background effects (persisted so theme settings carry across sessions)
    @AppStorage("bgOpacity") private var bgOpacity: Double = 1.0
    @AppStorage("bgBlur") private var bgBlur: Double = 0.0
    @AppStorage("bgBrightness") private var bgBrightness: Double = 0.0
    @AppStorage("bgSaturation") private var bgSaturation: Double = 1.0
    @State private var showBgEditor: Bool = false
    // Saved state for cancel in background editor
    @State private var savedBgImage: UIImage? = nil
    @State private var savedBgOffset: CGSize = .zero
    @State private var savedBgZoom: CGFloat = 1.0
    @State private var pendingExtractedSubject: UIImage? = nil
    @State private var pendingBgHistoryIndex: Int? = nil
    @State private var savedBgOpacity: Double = 1.0
    @State private var savedBgBlur: Double = 0.0
    @State private var savedBgBrightness: Double = 0.0
    @State private var savedBgSaturation: Double = 1.0

    @State private var showCanvasImagePicker: Bool = false
    @State private var showVideoTimeline: Bool = false
    @State private var chapterBreaks: [ChapterBreak] = []
    // 3.1+: user-set target length (seconds) for the timelapse video's content portion
    // (draw reveal + chapter pauses + stamp fades). Defaults to 20s (close to the old
    // fixed ~10s-draw/~17s-total legacy length) rather than nil — the "Default" chip that
    // exposed nil as a pickable option in VideoTimelineView was removed per direct feedback
    // ("i think i understand but the user won't"), so nil is no longer something the UI ever
    // sets on purpose. nil is still a fully valid value structurally (old .skadoodle files
    // decode this as nil, and computeContentDurationBudget still has its nil/legacy branch) —
    // VideoTimelineView's own .onAppear seeds nil up to 20 defensively for that old-file case.
    @State private var targetContentDurationSeconds: Double? = 20
    @State private var layerOrderChanges: [LayerOrderChange] = []
    @State private var timelineThumbnails: [UUID: UIImage] = [:]
    @ObservedObject private var auth = SnoodleAuthManager.shared
    @ObservedObject private var daily = DailyManager.shared
    @State private var showSignInForPost: Bool = false
    @State private var isSaving: Bool = false
    @State private var actionErrorMessage: String? = nil
    @State private var showActionErrorAlert: Bool = false
    // Two independent, freely-combinable options on the result card — saving to
    // the private gallery itself is not a toggle, it always happens (see
    // saveResult()). wantsDailySubmit's initial value is set from
    // dailySubmitIntent in onAppear, not here, since @State can't read another
    // property at declaration time.
    @State private var wantsPublicPost: Bool = false
    @State private var wantsDailySubmit: Bool = false
    @State private var currentPenType: PenType = {
        let penName = UserDefaults.standard.string(forKey: "lastPenTypeName") ?? "pencil"
        switch penName {
        case "ink":        return .ink
        case "brush":      return .brush
        case "marker":     return .marker
        case "chalk":      return .chalk
        case "neon":       return .neon
        case "spray":      return .spray
        case "watercolor": return .watercolor
        case "dotted":     return .dotted
        case "calligraphy": return .calligraphy
        case "confetti":   return .confetti
        case "airbrush":   return .airbrush
        case "dashed":     return .dashed
        case "hearts":     return .hearts
        case "chevron":    return .sparkle  // legacy persisted last-pen-type name
        case "sparkle":    return .sparkle
        case "splatter":   return .splatter
        // Former Dual Tone sub-styles — now their own flat, directly-persisted names.
        case "gradient":    return .gradient
        case "split":       return .split
        case "reactive":    return .reactive
        case "alternating": return .alternating
        case "braid":       return .braid
        case "trim":        return .trim
        case "hairy":       return .hairy
        case "thorns":      return .thorns
        case "bubble":      return .bubble
        case "stars":       return .stars
        case "tube":        return .tube
        case "vine":        return .vine
        case "rainbow":     return .rainbow
        case "smoke":       return .smoke
        case "ladder":      return .ladder
        case "chain link":  return .chain  // persisted key is displayName.lowercased(), i.e. "Chain Link" -> "chain link"
        // Legacy: devices with "dualtone" cached from before the flattening —
        // read the old separate style-name key and map it onto the matching
        // new flat case, so an existing user's last-used pen doesn't silently
        // reset to Pencil.
        case "dualtone":
            let styleName = UserDefaults.standard.string(forKey: "lastDualToneStyle") ?? "Gradient"
            switch styleName {
            case "Gradient":    return .gradient
            case "Split":       return .split
            case "Reactive":    return .reactive
            case "Alternating": return .alternating
            case "Braid":       return .braid
            case "Trim":        return .trim
            case "Hairy":       return .hairy
            case "Thorns":      return .thorns
            case "Bubble":      return .bubble
            case "Stars":       return .stars
            case "Tube":        return .tube
            default:            return .gradient
            }
        default:           return .pencil
        }
    }()
    @State private var dualToneColorB: Color = {
        // v2: persist as RGBA so custom colors survive across launches
        if let rgba = UserDefaults.standard.array(forKey: "dualToneColorB_rgba") as? [Double], rgba.count == 4 {
            return Color(.sRGB, red: rgba[0], green: rgba[1], blue: rgba[2], opacity: rgba[3])
        }
        // Legacy: fall back to old palette-index key
        let idx = UserDefaults.standard.integer(forKey: "lastColorBIndex")
        return idx < paletteColors.count ? paletteColors[idx] : .orange
    }()
    @State private var showPenStudio: Bool = false
    @State private var showThicknessPicker: Bool = false
    @State private var showClearSheet: Bool = false
    @AppStorage("lastSelectedStamp") private var selectedStamp: String = "⭐️"
    @AppStorage("lastCustomStampId") private var lastCustomStampIdString: String = ""
    @AppStorage("isCustomStampMode") private var isCustomStampMode: Bool = false
    @State private var placedStamps: [PlacedStamp] = []
    // Beats (animated doodle) — see Skadoodle_Animation_Spec.md and Beat's own doc comment
    // (BeatTween.swift) for the full v2 per-frame model. stampRegistry stays nil for every
    // ordinary doodle (zero cost, zero UI difference) until the first "+" is tapped, at which
    // point it starts tracking every stamp's identity ever seen in any beat, and
    // frame0States freezes Beat 0's own explicit presence/state — together these free
    // placedStamps to be repurposed as "whatever beat is currently on screen." See
    // commitCurrentBeat()/switchToBeat(_:)/addBeat() below (near currentSkadoodleDocument())
    // for the full mechanism.
    @State private var beats: [Beat] = []
    @State private var currentBeatIndex: Int = 0
    @State private var stampRegistry: [UUID: PlacedStamp]? = nil
    @State private var frame0States: [UUID: StampBeatState] = [:]
    @State private var showBeatPlayback: Bool = false
    @State private var beatPlaybackFramesCache: [BeatPlaybackFrame] = []
    @State private var beatPlaybackDurationsCache: [Double] = []
    // Which beat the strip should highlight during playback. Set only once per beat transition
    // (via BeatPlaybackView's onTransitionStart callback) — the crossfade itself comes from the
    // scoped .animation(value:) on the strip thumbnails (see beatStrip), not from continuously
    // mutating this 30 times/sec — an earlier attempt bound BeatPlaybackView's own per-tick
    // progress directly into a DrawScreen @State var, which caused real, confirmed lag once
    // beat count got into the 20-40 range (every tick force-reinvoked DrawScreen's whole body,
    // including every thumbnail in the strip). Set to currentBeatIndex (not always 0) in
    // startBeatPlayback() and retargetPlayback(to:), so the highlight starts wherever playback
    // itself starts.
    @State private var playbackHighlightBeat: Int = 0
    // Bumped every time playback (re)starts from a specific beat — currently that's
    // startBeatPlayback() and retargetPlayback(to:) (tapping a thumbnail mid-playback). Keyed
    // into beatPlaybackOverlay's BeatPlaybackView via .id(...): changing a view's id forces
    // SwiftUI to tear down and rebuild it from scratch (running .onDisappear on the old
    // instance, a fresh init — including the new startBeat — on the new one) rather than just
    // updating properties on the same live instance, which is what actually makes "tap a
    // different frame mid-playback" restart the tween cleanly from the new beat instead of
    // leaving the old timer/transitionIndex running.
    @State private var playbackGeneration: Int = 0
    // Multi-select + delete: an explicit button (not long-press — see its comment in
    // beatsBar) enters selection mode, tap thumbs (index >= 1 only — Beat 0 can't be
    // deleted) to add/remove, trash button calls deleteBeats(at:).
    @State private var beatSelectionMode: Bool = false
    @State private var selectedBeatIndices: Set<Int> = []
    // Drag-to-reorder: only beats 1...beats.count participate — Beat 0 stays fixed at
    // position 0, since it's stored separately (frame0States) rather than in the beats
    // array. See moveBeat(from:to:) below for why this scope was chosen. draggingBeatIndex
    // is the beat currently being dragged (nil when not dragging); dragOffsetX is that
    // chip's live horizontal offset following the finger, reset to 0 on release. See
    // beatStrip's .highPriorityGesture for why this is a manual DragGesture rather than
    // onDrag/onDrop (that approach never reliably lifted inside ScrollView(.horizontal)).
    @State private var draggingBeatIndex: Int? = nil
    @State private var dragOffsetX: CGFloat = 0
    // Copy/paste: pure in-memory clipboard of value-type Beat copies — no persistence needed,
    // a fresh Copy simply overwrites whatever was there. See copySelectedBeats()/pasteBeats().
    @State private var beatClipboard: [Beat] = []
    @State private var stampUndoStack: [[PlacedStamp]] = [] // unused - kept for DrawingCanvas binding
    @State private var stampRedoStack: [[PlacedStamp]] = [] // unused - kept for DrawingCanvas binding
    @State private var stampResizeStartSize: CGFloat = 0
    @State private var showStampMagicMenu: Bool = false
    /// Toggled (not set true) by voice's "open stamps" — passed to StampToolButton's own
    /// voiceOpenTrigger param, which reacts to any CHANGE, so toggling works every time even
    /// if the picker was already opened/closed manually in between.
    @State private var voiceOpenStampsTrigger: Bool = false
    @State private var showMenuTweak: Bool = false
    @AppStorage("stampPanelOffsetX_v3") private var savedMenuOffsetX: Double = 0
    @AppStorage("stampPanelOffsetY_v3") private var savedMenuOffsetY: Double = 0
    @State private var showTextComposer: Bool = false
    @State private var editingStampId: UUID? = nil
    @State private var selectedStampId: UUID? = nil
    @State private var isStampMode: Bool = true            // hand tool toggle: disables drawing, enables direct stamp drag; default stamp
    @State private var showSnugDuringDrag: Bool = false    // true only if stamp was already selected when long-press drag began
    @State private var suppressCanvasTapAfterPlace: Bool = false
    @State private var stampResizeTargetId: UUID? = nil
    @State private var stampRotatingId: UUID? = nil
    @State private var draggingStampId: UUID? = nil
    @State private var canvasOriginInWindow: CGPoint = .zero
    @State private var isLongPressing: Bool = false

    func resetBgEffects() {
        bgOpacity = 1.0; bgBlur = 0.0; bgBrightness = 0.0; bgSaturation = 1.0
    }

    func saveBgStateForCancel() {
        savedBgImage = canvasBackgroundImage
        savedBgOffset = backgroundOffset
        savedBgZoom = backgroundZoom
        savedBgOpacity = bgOpacity
        savedBgBlur = bgBlur
        savedBgBrightness = bgBrightness
        savedBgSaturation = bgSaturation
    }

    func restoreSavedBgState() {
        canvasBackgroundImage = savedBgImage
        backgroundOffset = savedBgOffset
        backgroundZoom = savedBgZoom
        bgOpacity = savedBgOpacity
        bgBlur = savedBgBlur
        bgBrightness = savedBgBrightness
        bgSaturation = savedBgSaturation
    }

    // stampView replaced by StampItemView struct below
    func handleDone() {
        // Toggle defaults for the upcoming result card: Daily only defaults on
        // when this session started via TodayTab's "Open Canvas"; Public always
        // starts off (posting publicly stays an explicit choice, same as before).
        wantsDailySubmit = dailySubmitIntent && auth.isSignedIn && daily.myEntryToday == nil
        wantsPublicPost = false
        // Hidden layers are excluded from the flattened export
        let visibleLayers = drawingLayers.filter { !hiddenLayerIds.contains($0.id) }
        let visibleLayerOrder = layerOrder.filter { entry in
            if case .drawing(let id) = entry { return !hiddenLayerIds.contains(id) }
            if case .stamp(let id) = entry { return !hiddenLayerIds.contains(id) }
            return true
        }
        let t0 = Date()
        print("[Done] layers=\(visibleLayers.count) stamps=\(placedStamps.count) hasBg=\(canvasBackgroundImage != nil) bgBlur=\(bgBlur)")
        let img = renderCanvasWithStamps(drawingLayers: visibleLayers, stamps: placedStamps, layerOrder: visibleLayerOrder, size: canvasSize, canvasColor: UIColor(opaqueCanvasColor), backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)
        print("[Done] renderCanvasWithStamps: \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
        resultImage = img
        isGeneratingCaption = true
        let t1 = Date()
        Task {
            // Phase 1: Vision — on-device, instant. Show the result card immediately.
            let quick = await VisionProvider().generateCaptionAndKeywords(for: img)
            let quickFiltered = quick.keywords.filter { !genericKeywords.contains($0.lowercased()) }
            print("[Done] Vision: \(String(format: "%.3f", Date().timeIntervalSince(t1)))s")
            await MainActor.run {
                resultCaption = quick.caption
                resultKeywords = quickFiltered
                aiFailed = false
                isEditingCaption = false
                isGeneratingCaption = false
                showResultCard = true
            }

            // Phase 2: Gemini — runs while card is already visible; silently upgrades caption/keywords.
            let result = await callSnoodleAI(for: img)
            print("[Done] Gemini: \(String(format: "%.2f", Date().timeIntervalSince(t1)))s total=\(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
            await MainActor.run {
                guard showResultCard else { return }   // user already saved/dismissed — don't stomp
                if result.caption == "My doodle" && result.keywords.isEmpty {
                    // Gemini failed — Vision results stay, flag for manual edit
                    aiFailed = true
                    isEditingCaption = true
                } else {
                    resultCaption = result.caption
                    resultKeywords = result.keywords
                    aiFailed = false
                }
            }
        }
    }

    /// Experimental "WHAT IF?" — captures the current canvas exactly like
    /// handleDone does, but sends it to fetchWhatIfSuggestions instead of
    /// callSnoodleAI, and never touches resultImage/showResultCard. Used for
    /// both the initial tap and AGAIN (re-reads the canvas fresh each time,
    /// so drawing more between calls changes the suggestions).
    func handleWhatIf() {
        let visibleLayers = drawingLayers.filter { !hiddenLayerIds.contains($0.id) }
        let visibleLayerOrder = layerOrder.filter { entry in
            if case .drawing(let id) = entry { return !hiddenLayerIds.contains(id) }
            if case .stamp(let id) = entry { return !hiddenLayerIds.contains(id) }
            return true
        }
        let img = renderCanvasWithStamps(drawingLayers: visibleLayers, stamps: placedStamps, layerOrder: visibleLayerOrder, size: canvasSize, canvasColor: UIColor(opaqueCanvasColor), backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)

        isLoadingWhatIf = true
        whatIfSuggestions = []
        showWhatIfCards = true
        Task {
            let suggestions = await fetchWhatIfSuggestions(for: img)
            await MainActor.run {
                isLoadingWhatIf = false
                whatIfSuggestions = suggestions
            }
        }
    }

    /// Commits the result card. Saving to the private gallery is not a toggle —
    /// it always happens, the same as a browser keeps history regardless of what
    /// else you do — so there is no combination of the two toggles that can
    /// result in a doodle saved nowhere. `wantsPublicPost` / `wantsDailySubmit`
    /// are independent and freely combinable, replacing the old three
    /// mutually-exclusive actions (Post to Community / Keep Private / Submit to
    /// Today's Challenge), which couldn't express "both at once."
    func saveResult() {
        guard let img = resultImage, let data = img.jpegData(compressionQuality: 0.8) else { return }

        if wantsPublicPost && !auth.isSignedIn {
            showSignInForPost = true
            return
        }

        let caption = resultCaption.trimmingCharacters(in: .whitespaces)
        var entry = SnoodleEntry(
            caption: caption,
            keywords: resultKeywords,
            imageData: data
        )
        if let skadoodleData = saveSkadoodleData() {
            try? skadoodleData.write(to: entry.skadoodleURL)
        }

        isSaving = true
        let group = DispatchGroup()
        var firstError: Error? = nil

        if wantsPublicPost {
            group.enter()
            WorldGalleryManager.shared.submit(entry: entry) { docId, error in
                if error == nil {
                    entry.isSubmitted = true
                    entry.worldGalleryId = docId
                } else {
                    firstError = firstError ?? error
                }
                group.leave()
            }
        }

        if wantsDailySubmit {
            group.enter()
            daily.post(imageData: data, caption: daily.todaySubject) { error in
                if let error { firstError = firstError ?? error }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            isSaving = false
            // The guaranteed outcome — happens whether or not the two optional
            // posts above succeeded, using entry as mutated by World Gallery's
            // completion (if it ran) so the private copy links to its
            // worldGalleryId correctly.
            store.save(entry)

            if let firstError {
                actionErrorMessage = firstError.localizedDescription
                showActionErrorAlert = true
                return   // stay on the result card — the doodle is already safely
                         // saved privately, so nothing is lost; let the user see
                         // the error and decide whether to retry.
            }

            if wantsPublicPost {
                WorldGalleryManager.shared.fetchRecent()
            }
            WorldGalleryManager.shared.pendingShowWorld = wantsPublicPost && !wantsDailySubmit
            WorldGalleryManager.shared.pendingShowPrivate = !wantsPublicPost && !wantsDailySubmit
            // Daily takes priority for where we land — it's the freshest, most
            // specific confirmation ("✓ Posted" on the Today tab). Otherwise
            // land on the Gallery tab (World or Private, whichever applies).
            let delay = wantsPublicPost ? 1.2 : 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                selectedTab = wantsDailySubmit ? 0 : 1
            }
            try? FileManager.default.removeItem(at: FileManager.currentSkadoodleURL)
            isPresented = false
        }
    }

    @ViewBuilder
    func colorCircle(_ color: Color) -> some View {
        let isSelected = !isEraser && currentColor.isApproximatelyEqual(to: color)
        ColorSwatchView(color: color, size: 30, isSelected: isSelected)
            .onTapGesture {
                // Selecting a swatch does NOT reorder the row — reordering happens only when
                // the color is actually used to draw a stroke (see onStrokeCommitted), not
                // merely selected/browsed. Per direct decision: tap-to-reorder felt jumpy while
                // just comparing colors, and conflated "recently used" with "manually pinned."
                if let i = recentColors.firstIndex(where: { $0.isApproximatelyEqual(to: color) }) {
                    selectedColorIndex = i
                }
                if isEraser { swap(&lineWidth, &otherWidth) }
                isEraser = false
            }
    }

    // Routes a single layerOrder entry to its SwiftUI renderer.
    // Split into sub-functions to keep each function simple for the type checker.
    @ViewBuilder
    func layerEntryView(_ entry: LayerEntry) -> some View {
        if case .drawing(let id) = entry { layerDrawingView(id: id) }
        else if case .stamp(let id) = entry { layerStampView(id: id) }
    }

    @ViewBuilder
    func layerDrawingView(id: UUID) -> some View {
        if !hiddenLayerIds.contains(id),
           let layer = drawingLayers.first(where: { $0.id == id }) {
            drawingLayerView(layer: layer)
                .opacity(layer.opacity)
        }
    }

    @ViewBuilder
    func layerStampView(id: UUID) -> some View {
        if !hiddenLayerIds.contains(id),
           let stamp = placedStamps.first(where: { $0.id == id }) {
            StampRenderView(stamp: stamp)
            // opacity is applied inside StampRenderView from stamp.opacity
        }
    }

    @ViewBuilder
    var activeMagicMenuView: some View {
        if showStampMagicMenu,
           let id = selectedStampId,
           let stamp = placedStamps.first(where: { $0.id == id }) {
            stampMagicMenuView(id: id, stamp: stamp)
        }
    }

    // Unconditional wrapper so the call site's `.overlay(...)` modifier chain never needs its own
    // #if DEBUG (Swift doesn't reliably support #if around one link in a modifier chain the same
    // way it supports it around a whole declaration) — branches internally instead.
    @ViewBuilder
    var debugPressureOverlay: some View {
        #if DEBUG
        debugPressureHUD
        #else
        EmptyView()
        #endif
    }

    #if DEBUG
    // Live pencil pressure readout, for calibrating how much force the current pressure curve
    // actually needs. Top row: instantaneous normalized pressure (0...1, raw force/maximumPossibleForce)
    // and the resulting stroke-width multiplier it's currently producing. Bottom row: the lightest
    // and heaviest pressure seen since this screen appeared — tap the HUD to reset that range.
    @ViewBuilder
    var debugPressureHUD: some View {
        VStack(spacing: 2) {
            Text(String(format: "pressure: %.2f   width: ×%.2f", debugPressure, debugWidthScale))
            Text(String(format: "session range: %.2f – %.2f   (tap to reset)", debugSessionMin, debugSessionMax))
                .font(.system(size: 10, design: .monospaced))
                .opacity(0.8)
        }
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .foregroundColor(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.top, 6)
        .onTapGesture {
            debugSessionMin = 1
            debugSessionMax = 0
        }
    }
    #endif

    // Extracted to reduce body complexity
    @ViewBuilder
    var snugRectOverlay: some View {
        if (showStampMagicMenu || isLongPressing),
           let selId = selectedStampId,
           let selStamp = placedStamps.first(where: { $0.id == selId }) {
            Rectangle()
                .stroke(Color.black, lineWidth: 3)
                .overlay(Rectangle().stroke(Color.white, lineWidth: 1))
                .frame(width: selStamp.snugSize.width, height: selStamp.snugSize.height)
                .rotationEffect(.degrees(selStamp.rotation))
                .position(selStamp.position)
                .allowsHitTesting(false)
        }
    }

    // Extracted so the compiler can resolve DrawingLayerCanvas independently of the giant body ZStack
    @ViewBuilder
    func drawingLayerView(layer: DrawingLayer) -> some View {
        let liveLine: DrawingLine? = layer.id == eraserTargetLayerId ? currentLine : nil
        // When no background image: use the pre-composited canvas color (over white) so the eraser
        // paints a fully-opaque solid color. Raw canvasColor may be semi-transparent, which would
        // paint semi-transparent eraser strokes instead of revealing the correct background color.
        let bgColor: Color = canvasBackgroundImage != nil ? .clear : opaqueCanvasColor
        // Pre-process the background image using the same CIFilter pipeline as the video export path
        // (renderCanvasWithStamps). Passing default effect params below makes drawEraserLine skip
        // redundant cache processing (needsProcessing=false) and use the image directly — eliminating
        // the CIFilter-vs-Metal mismatch that caused the eraser to leave a thin gray film.
        let eraserBg: UIImage? = canvasBackgroundImage.map {
            processedBackgroundForEraser($0, bgOpacity: bgOpacity, bgBlur: bgBlur,
                                         bgBrightness: bgBrightness, bgSaturation: bgSaturation,
                                         canvasColor: canvasColor)
        }
        // Beat-aware line visibility — mirrors resolvedDrawingLayers(forBeat:)'s filter (used
        // by thumbnails/playback) exactly, now applied to the LIVE editing canvas too. This was
        // previously scoped out on purpose ("thumbnails only for now"), but Eddie's own testing
        // made the gap obvious: thumbnails correctly showed [1] [1,2] [1,2,3] [1,2,3,4] across 4
        // beats, but the real canvas always showed all 4 lines no matter which beat was current
        // — because layer.lines was passed to DrawingLayerCanvas unfiltered here. A line with no
        // createdBeatIndex (drawn before Beats existed, or while Beat 0 was current) is always
        // visible, same as everywhere else this filter is applied. No-op pre-fork
        // (stampRegistry == nil), matching the zero-cost-for-ordinary-doodles guarantee used
        // throughout this feature — every line's createdBeatIndex is nil until forked anyway.
        //
        // NOTE: this MUST be a single expression (ternary), not an if/else *statement* — this
        // function is @ViewBuilder, which intercepts every if/else statement in its body and
        // tries to build it into a View. Two branches that just assign a plain value (as an
        // if/else statement would) each evaluate to Void, which is exactly the "Type '()'
        // cannot conform to View'" build error this triggered the first time.
        let visibleLines: [DrawingLine] = stampRegistry != nil
            ? layer.lines.filter { line in
                guard let created = line.createdBeatIndex else { return true }
                return created <= currentBeatIndex
              }
            : layer.lines
        DrawingLayerCanvas(lines: visibleLines, currentLine: liveLine, canvasColor: bgColor,
                           backgroundImage: eraserBg, backgroundOffset: backgroundOffset,
                           bgOpacity: 1.0, bgBlur: 0.0, bgBrightness: 0.0, bgSaturation: 1.0,
                           baseCanvasColor: canvasColor)
    }

    /// Canvas color pre-composited over white, used by the eraser when there is no background image.
    /// Matches the live canvas ZStack rendering (canvas color layer sits over a white background).
    /// Without this, a semi-transparent canvas color erases to itself (semi-transparent strokes)
    /// instead of erasing to the visually correct fully-opaque composited color.
    var opaqueCanvasColor: Color {
        let ui = UIColor(canvasColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        guard a < 1.0 else { return canvasColor }
        return Color(UIColor(red: a*r + (1-a), green: a*g + (1-a), blue: a*b + (1-a), alpha: 1.0))
    }

    // Clamp the saved drag offset so the panel can't drift off-screen.
    // Matches the live-drag clamping in StampMagicMenu.clampedOffset(_:).
    var clampedMenuOffset: CGSize {
        guard canvasSize.width > 0 && canvasSize.height > 0 else { return .zero }
        let minX = -(canvasSize.width - 80)
        let maxX: Double = 0
        let vertLimit = canvasSize.height / 2 - 80
        return CGSize(
            width:  min(max(savedMenuOffsetX, minX), maxX),
            height: min(max(savedMenuOffsetY, -vertLimit), vertLimit)
        )
    }

    // Extracted so the compiler can type-check the main canvas's many callbacks + modifier chain
    // independently — this expression (DrawingCanvas's ~10 closures plus .contentShape/
    // .allowsHitTesting/.simultaneousGesture/.background/.onAppear/.onChange all chained onto one
    // statement) hit a real "unable to type-check in reasonable time" compiler error once
    // onStrokeCommitted was added as one more trailing closure — same class of timeout as
    // doodleDrawingCanvas() in CustomStampViews.swift and windowPinchView right below.
    @ViewBuilder
    func mainDrawingCanvasView(geo: GeometryProxy) -> some View {
        DrawingCanvas(
            lines: activeLayerLinesBinding,
            currentColor: currentColor,
            lineWidth: $lineWidth,
            isEraser: $isEraser,
            canvasColor: .clear,
            backgroundImage: canvasBackgroundImage,
            backgroundOffset: backgroundOffset,
            penType: currentPenType,
            colorB: dualToneColorB,
            currentStamps: placedStamps,
            isLongPressing: isLongPressing,
            stampResizeTargetId: stampResizeTargetId,
            isStampSelected: selectedStampId != nil,
            // Also gated on !showBeatPlayback — the playback overlay covers the canvas
            // visually, but that alone doesn't stop touches from reaching the interactive
            // drawing surface underneath, which sits earlier in the same ZStack. Same
            // reasoning for !isLiveFaceCanvasEnabled — face mode's own gesture handles
            // strokes now (see LiveFaceCanvasView), so the flat canvas underneath needs to
            // stop competing for the same touches, not just visually cede the space.
            drawingEnabled: !isStampMode && !showBeatPlayback && !isLiveFaceCanvasEnabled,
            onBeforeDraw: {
                if showLegacyImportBanner { withAnimation { showLegacyImportBanner = false } }
                pushUndoSnapshot()
                scheduleAutoSave()
                // Create a new layer when:
                // 1. No drawing layers exist (lazy first-stroke creation), or
                // 2. Top of stack is a stamp and no drawing layer is selected / stamp is selected
                //    (working at the front edge), or
                // 3. pendingInsertAboveStampId is set — user selected a stamp whose immediate
                //    neighbor above is another stamp; new layer inserts between them.
                // 4. Pen↔eraser switch — eraser and draw strokes live in separate layers so
                //    the video timeline can distinguish scenes from transitions.
                let topIsStamp = layerOrder.last.map { if case .stamp = $0 { return true } else { return false } } ?? false
                let switchingToEraser = isEraser && !lastStrokeWasEraser && !drawingLayers.isEmpty
                let switchingToPen    = !isEraser && lastStrokeWasEraser && !drawingLayers.isEmpty
                let needsNewLayer = drawingLayers.isEmpty ||
                    (topIsStamp && !explicitLayerSelection) ||
                    pendingInsertAboveStampId != nil ||
                    switchingToEraser || switchingToPen
                if needsNewLayer {
                    // Auto-insert a 3s chapter break at draw→erase transitions so the
                    // finished scene holds before the wipe. No break on erase→draw.
                    if switchingToEraser {
                        chapterBreaks.append(ChapterBreak(timestamp: Date(), holdDuration: 3.0))
                    }
                    let newLayer = DrawingLayer()
                    drawingLayers.append(newLayer)
                    if let insertAbove = pendingInsertAboveStampId,
                       let insertIdx = layerOrder.firstIndex(where: { $0.id == insertAbove }) {
                        // Insert just above the target stamp, not at the top.
                        layerOrder.insert(.drawing(newLayer.id), at: insertIdx + 1)
                    } else {
                        layerOrder.append(.drawing(newLayer.id))
                    }
                    pendingInsertAboveStampId = nil
                    userSelectedLayerId = newLayer.id
                    explicitLayerSelection = true   // prevent another new layer on the very next stroke
                    selectedStampId = nil
                    showStampMagicMenu = false
                }
                lastStrokeWasEraser = isEraser
            },
            onEraserCommitted: { _ in },
            onStampModeDragOnEmpty: { startPoint in
                // Draw on empty canvas even in stamp mode — don't auto-switch modes.
                // The only way to switch to pen mode is the pen button.
                // Returns true to start drawing immediately without waiting for re-render.
                let hit = topmostStampHit(at: startPoint, layerOrder: layerOrder, stamps: placedStamps)
                return hit == nil   // draw if empty canvas, do nothing if over a stamp
            },
            onPencilPressureDebug: { pressure, widthScale in
                #if DEBUG
                debugPressure = pressure
                debugWidthScale = widthScale
                if pressure < debugSessionMin { debugSessionMin = pressure }
                if pressure > debugSessionMax { debugSessionMax = pressure }
                #endif
            },
            onStrokeCommitted: { line in
                // Reorder recent colors only on actual canvas use, not on mere
                // selection in the picker — per direct decision, tapping a swatch
                // should not reposition the row.
                //
                // Note: this always reflects line.color accurately now, including for voice
                // color changes — setVoiceColor splits an in-progress stroke into two
                // committed lines right when the voice command fires (old color, then new),
                // so by the time any line actually reaches this closure, its color already
                // is whatever should currently be selected. No special-casing needed here.
                //
                // Add colorB FIRST, then the primary color SECOND — RecentColors.add always
                // moves whatever it's given to the very front, so adding line.color last is
                // what guarantees it — not colorB — ends up as the true most-recent (index 0).
                // colorB still gets promoted (to index 1) since it was genuinely used too, but
                // it should never be able to bump the primary/current color out of first place.
                if line.penType.usesSecondColor {
                    recentColors = RecentColors.add(line.colorB)
                }
                recentColors = RecentColors.add(line.color)
                // Keep the "current color" indicator pointing at whichever color was actually
                // just drawn with. selectedColorIndex is a raw array index — re-locate it
                // explicitly (should now always resolve to 0) rather than assuming a fixed
                // value, so the next stroke (drawn without touching the picker) still uses the
                // same color as this one.
                if let i = recentColors.firstIndex(where: { $0.isApproximatelyEqual(to: line.color) }) {
                    selectedColorIndex = i
                }
                // The row itself should follow the reorder — the promoted color(s) always
                // land within the first slot or two, but a scrolled-away row won't show that
                // on its own. colorRowScrollTrigger is watched by the ScrollViewReader below.
                colorRowScrollTrigger += 1

                // Beats: tag this stroke with which beat was current when it was drawn, so
                // resolvedDrawingLayers(forBeat:) can later exclude it from earlier beats. No-op
                // for every ordinary doodle (stampRegistry == nil) and for anything drawn
                // while Beat 0 is current (nil stays nil — visible everywhere, same as Beat 0's
                // own baseline, so no special-casing needed for that case). DrawingLine has no
                // id, so the just-committed line is matched back into drawingLayers by its
                // timestamp (set once, at commit — effectively unique per stroke) rather than
                // reaching into DrawingCanvas's own capture code in DrawingEngine.swift.
                if stampRegistry != nil, currentBeatIndex > 0 {
                    for layerIdx in drawingLayers.indices {
                        if let lineIdx = drawingLayers[layerIdx].lines.lastIndex(where: { $0.timestamp == line.timestamp }) {
                            drawingLayers[layerIdx].lines[lineIdx].createdBeatIndex = currentBeatIndex
                            break
                        }
                    }
                }
            },
            currentLine: $currentLine
        )
            .contentShape(Rectangle())
            // !isLiveFaceCanvasEnabled here too — drawingEnabled above stops this
            // canvas's own strokes from committing, but hit-testing is the separate
            // concern that actually keeps its gesture recognizers from swallowing
            // touches meant for LiveFaceCanvasView underneath (same class of gap
            // fixed for showBeatPlayback's toolbar-tap issue — see that comment
            // elsewhere in this file).
            .allowsHitTesting(!isLongPressing && !isLiveFaceCanvasEnabled)
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        let loc = value.location
                        if let hit = topmostStampHit(at: loc, layerOrder: layerOrder, stamps: placedStamps) {
                            selectedStampId = hit.id
                            showStampMagicMenu = true
                        } else {
                            selectedStampId = nil
                            showStampMagicMenu = false
                        }
                    }
            )
            .background(GeometryReader { innerGeo in
                Color.clear
                    .onAppear {
                        let frame = innerGeo.frame(in: .global)
                        canvasOriginInWindow = CGPoint(x: frame.minX, y: frame.minY)
                    }
                    .onChange(of: innerGeo.frame(in: .global)) { _, frame in
                        canvasOriginInWindow = CGPoint(x: frame.minX, y: frame.minY)
                    }
            })
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
    }

    // Extracted so the compiler can type-check WindowPinchView's many callbacks independently.
    @ViewBuilder
    var windowPinchView: some View {
        // showBeatPlayback added here so the window-level pinch/pan/rotate/long-press/
        // stamp-drag/tap recognizers below — attached directly to the app's UIWindow,
        // "bypassing hitTest completely" per WindowPinchView's own doc comment — stop
        // intercepting touches while the playback overlay is up. Without this, taps meant for
        // ordinary SwiftUI toolbar buttons below the canvas could be swallowed by these
        // window-wide recognizers before ever reaching the buttons, which is very likely why
        // Eddie saw "none of the tool buttons respond" during playback (see the
        // toolbar-tap-during-playback comment further down for the rest of that fix).
        // isLiveFaceCanvasEnabled added for the same reason: these window-wide
        // recognizers would otherwise compete with LiveFaceCanvasView's own pan
        // gesture for the exact same touches.
        let blockGestures = showTextComposer || showPenStudio || showBgEditor ||
            showOpacitySheet || showCanvasBgSheet || showCanvasImagePicker ||
            showSignInForPost || showPenColorPicker || showCanvasColorPicker || showVideoTimeline ||
            showBeatPlayback || isLiveFaceCanvasEnabled
        WindowPinchView(
            placedStamps: $placedStamps,
            stampResizeStartSize: $stampResizeStartSize,
            stampResizeTargetId: $stampResizeTargetId,
            stampRotatingId: $stampRotatingId,
            canvasOrigin: canvasOriginInWindow,
            canvasSize: canvasSize,
            selectedStamp: selectedStamp,
            onLongPress: { _ in },
            isLongPressing: $isLongPressing,
            showLayersPanel: showLayersPanel,
            suppressCanvasTap: suppressCanvasTapAfterPlace,
            isStampMode: isStampMode,
            layerOrder: layerOrder,
            selectedStampId: selectedStampId,
            onLongPressStamp: { id in
                showSnugDuringDrag = (selectedStampId == id && showStampMagicMenu)
                selectedStampId = id
                showStampMagicMenu = false
            },
            onStampDragEnd: { id in
                if showSnugDuringDrag {
                    selectedStampId = id
                    showStampMagicMenu = true
                } else {
                    selectedStampId = nil
                }
                showSnugDuringDrag = false
            },
            onStampPanBegan: { pushUndoSnapshot() },
            onStampPanMove: { stampId, newPos in
                if let idx = placedStamps.firstIndex(where: { $0.id == stampId }) {
                    placedStamps[idx].position = newPos
                }
            },
            onStampTap: { id in activateStamp(id: id) },
            onCanvasTap: {
                selectedStampId = nil
                showStampMagicMenu = false
                pendingInsertAboveStampId = nil
                explicitLayerSelection = false
                ensureLayerSelection()
            },
            onBeforeStampChange: { pushUndoSnapshot() },
            onBackgroundPanBegan: nil,
            onBackgroundPan: nil,
            onBackgroundDoubleTap: nil,
            onThreeFingerTap: {
                if !isExtractingLayer {
                    extractAllLayersAsStamps()
                }
            },
            blockGestures: blockGestures,
            blockCanvasTap: showMenuTweak
        )
    }

    // Extracted into its own function so the compiler can type-check the callbacks independently
    @ViewBuilder
    func stampMagicMenuView(id: UUID, stamp: PlacedStamp) -> some View {
        StampMagicMenu(
            stamp: stamp,
            canvasSize: canvasSize,
            onDismiss: {
                showStampMagicMenu = false
                selectedStampId = nil
            },
            onTransform: { transform in
                undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation))
                redoStack = []
                if let idx = placedStamps.firstIndex(where: { $0.id == id }) {
                    switch transform {
                    case .flipH:    placedStamps[idx].flipX.toggle()
                    case .flipV:    placedStamps[idx].flipY.toggle()
                    case .rotate90: placedStamps[idx].rotation = (placedStamps[idx].rotation + 90).truncatingRemainder(dividingBy: 360)
                    }
                }
                // Keep selection + strip active after transform
            },
            onDelete: {
                undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation))
                redoStack = []
                placedStamps.removeAll { $0.id == id }
                removeStampFromLayerOrder(id)
                showStampMagicMenu = false
                selectedStampId = nil
            },
            onDupe: {
                pushUndoSnapshot()
                if let idx = placedStamps.firstIndex(where: { $0.id == id }) {
                    let src = placedStamps[idx]
                    let dupePosX: CGFloat = min(src.position.x + src.size * 0.6, canvasSize.width  - src.size / 2)
                    let dupePosY: CGFloat = min(src.position.y + src.size * 0.6, canvasSize.height - src.size / 2)
                    var dupe = PlacedStamp(emoji: src.emoji, position: CGPoint(x: dupePosX, y: dupePosY), size: src.size,
                                          rotation: src.rotation, opacity: src.opacity,
                                          flipX: src.flipX, flipY: src.flipY, flipStep: src.flipStep,
                                          customImageId: src.customImageId,
                                          stampText: src.stampText, fontName: src.fontName,
                                          textColor: src.textColor, textBgColor: src.textBgColor,
                                          stampWidth: src.stampWidth, stampHeight: src.stampHeight)
                    dupe.inlineImage = src.inlineImage
                    dupe.fontStyle = src.fontStyle
                    dupe.textAlignment = src.textAlignment
                    dupe.shadowEnabled = src.shadowEnabled
                    dupe.shadowColor = src.shadowColor
                    dupe.shadowBlur = src.shadowBlur
                    dupe.shadowOffsetX = src.shadowOffsetX
                    dupe.shadowOffsetY = src.shadowOffsetY
                    dupe.snugWidthRatio = src.snugWidthRatio
                    dupe.snugHeightRatio = src.snugHeightRatio
                    appendStampToLayer(dupe)
                    selectedStampId = dupe.id
                }
                showStampMagicMenu = true
            },
            onEdit: {
                editingStampId = id
                showStampMagicMenu = false
                showTextComposer = true
            },
            onNudge: { delta in
                guard let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
                placedStamps[idx].position.x = max(0, min(canvasSize.width,  placedStamps[idx].position.x + delta.width))
                placedStamps[idx].position.y = max(0, min(canvasSize.height, placedStamps[idx].position.y + delta.height))
            },
            onResizeBy: { delta in
                guard let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
                let oldSize = max(placedStamps[idx].size, 1)
                placedStamps[idx].size = max(20, placedStamps[idx].size + delta)
                let ratio = placedStamps[idx].size / oldSize
                if placedStamps[idx].stampWidth  > 0 { placedStamps[idx].stampWidth  *= ratio }
                if placedStamps[idx].stampHeight > 0 { placedStamps[idx].stampHeight *= ratio }
            },
            onRotateBy: { degrees in
                guard let idx = placedStamps.firstIndex(where: { $0.id == id }) else { return }
                placedStamps[idx].rotation = (placedStamps[idx].rotation + degrees)
                    .truncatingRemainder(dividingBy: 360)
            },
            onMoveLayer: { forward, toExtreme in
                moveStampLayer(id: id, forward: forward, toExtreme: toExtreme)
            },
            showTweak: $showMenuTweak,
            initialOffset: clampedMenuOffset,
            onOffsetSaved: { offset in
                savedMenuOffsetX = offset.width
                savedMenuOffsetY = offset.height
            }
        )
        // Centered vertically; x anchors the right edge of the panel (strip or strip+tweak)
        // 16pt from canvas right. Offset from accDrag/liveDrag moves it from here.
        .position(
            x: showMenuTweak
                ? canvasSize.width - (300 + 6 + 54) / 2 - 16   // strip + gap + tweak panel
                : canvasSize.width - 54 / 2 - 16,               // strip only
            y: canvasSize.height / 2
        )
        .zIndex(1000)
    }

    /// Move a stamp one step forward/backward in layerOrder.
    /// `forward` = toward front (higher index); `toExtreme` = jump all the way.
    func moveStampLayer(id: UUID, forward: Bool, toExtreme: Bool) {
        guard let currentIdx = layerOrder.firstIndex(where: { $0.id == id }) else { return }
        let targetIdx: Int
        if toExtreme {
            targetIdx = forward ? layerOrder.count - 1 : 0
        } else {
            targetIdx = forward ? min(currentIdx + 1, layerOrder.count - 1)
                                : max(currentIdx - 1, 0)
        }
        guard targetIdx != currentIdx else { return }
        pushUndoSnapshot()
        var newOrder = layerOrder
        let item = newOrder.remove(at: currentIdx)
        newOrder.insert(item, at: targetIdx)
        layerOrder = newOrder
        recordLayerOrderChange()
    }

    // Auto-place the current stamp centered on the canvas when selected from picker
    /// Runs alpha-channel scan on a background thread and stores cached snug ratios
    /// back into the PlacedStamp identified by `stampId`.
    func scheduleSnugScan(for stampId: UUID, image: UIImage) {
        DispatchQueue.global(qos: .utility).async {
            guard let (wr, hr) = PlacedStamp.computeSnugRatios(from: image) else { return }
            DispatchQueue.main.async {
                if let idx = placedStamps.firstIndex(where: { $0.id == stampId }) {
                    placedStamps[idx].snugWidthRatio  = wr
                    placedStamps[idx].snugHeightRatio = hr
                }
            }
        }
    }

    /// Computes default placement size for a stamp.
    /// Target: visual height = 25% of canvas height.
    /// Cap: visual width must not exceed 25% of canvas width (prevents absurdly wide stamps).
    /// imageSize: actual pixel dimensions of the image (nil for emoji/square stamps).
    func defaultStampSize(imageSize: CGSize? = nil) -> CGFloat {
        let targetH = canvasSize.height * 0.25
        let maxW    = canvasSize.width  * 0.65   // generous cap — only clips very wide panoramics
        guard let img = imageSize, img.height > 0 else {
            // Emoji / unknown: square bounding box
            return min(targetH, maxW)
        }
        let ar = img.width / img.height   // aspect ratio
        if ar <= 1 {
            // Portrait or square: visual height = size, visual width = size * ar
            let size = targetH
            return (size * ar > maxW) ? maxW / ar : size
        } else {
            // Landscape: visual width = size, visual height = size / ar
            // To hit targetH visual height: size = targetH * ar
            let size = targetH * ar
            return min(size, maxW)
        }
    }

    /// Briefly suppress the window-level canvas-tap handler so sheet-dismiss touches
    /// don't deselect a stamp that was just placed from the picker.
    func suppressNextCanvasTap() {
        suppressCanvasTapAfterPlace = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            suppressCanvasTapAfterPlace = false
        }
    }

    func autoPlaceStamp() {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        pushUndoSnapshot()
        if isCustomStampMode, let customId = UUID(uuidString: lastCustomStampIdString) {
            CustomStampManager.shared.moveToTop(id: customId)
            let img = CustomStampManager.shared.stamps.first(where: { $0.id == customId })?.image
            let size = defaultStampSize(imageSize: img?.size)
            var stamp = PlacedStamp(emoji: "📷", position: center, size: size)
            stamp.customImageId = customId
            appendStampToLayer(stamp)
            selectedStampId = stamp.id
            if let img { scheduleSnugScan(for: stamp.id, image: img) }
        } else {
            let stamp = PlacedStamp(emoji: selectedStamp, position: center, size: defaultStampSize())
            appendStampToLayer(stamp)
            selectedStampId = stamp.id
        }
        isStampMode = true
        showStampMagicMenu = true
        suppressNextCanvasTap()
    }

    // Places multiple full-photo stamps staggered from canvas center (20pt cascade per stamp).
    func placeFullPhotoStamps(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        pushUndoSnapshot()
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let stagger: CGFloat = 20
        // Center the cascade so the group is visually centered on the canvas
        let offset = -CGFloat(ids.count - 1) * stagger / 2
        for (i, customId) in ids.enumerated() {
            let pos = CGPoint(x: center.x + offset + CGFloat(i) * stagger,
                              y: center.y + offset + CGFloat(i) * stagger)
            let img = CustomStampManager.shared.stamps.first(where: { $0.id == customId })?.image
            let size = defaultStampSize(imageSize: img?.size)
            var stamp = PlacedStamp(emoji: "📷", position: pos, size: size)
            stamp.customImageId = customId
            appendStampToLayer(stamp)
            selectedStampId = stamp.id  // last one ends up selected
            if let img { scheduleSnugScan(for: stamp.id, image: img) }
        }
        isStampMode = true
        showStampMagicMenu = true
        suppressNextCanvasTap()
    }

    // Places multiple emoji stamps staggered from canvas center.
    func placeMultipleEmojis(_ emojis: [String]) {
        guard !emojis.isEmpty else { return }
        pushUndoSnapshot()
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let stagger: CGFloat = 20
        let offset = -CGFloat(emojis.count - 1) * stagger / 2
        for (i, emoji) in emojis.enumerated() {
            let pos = CGPoint(x: center.x + offset + CGFloat(i) * stagger,
                              y: center.y + offset + CGFloat(i) * stagger)
            let stamp = PlacedStamp(emoji: emoji, position: pos, size: defaultStampSize())
            appendStampToLayer(stamp)
            selectedStampId = stamp.id
        }
        isStampMode = true
        showStampMagicMenu = true
        suppressNextCanvasTap()
    }

    func placeTextStamp(text: String, fontId: String, fontStyle: String, alignment: String, color: Color, bgColor: Color,
                        shadowEnabled: Bool = false, shadowColor: Color = .black, shadowBlur: Double = 4.0,
                        shadowOffsetX: Double = 2.0, shadowOffsetY: Double = 2.0) {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        pushUndoSnapshot()

        // Compute natural content size honoring explicit line breaks
        let (natW, natH, fontSize) = naturalTextStampSize(
            text: text, fontId: fontId, fontStyle: fontStyle,
            maxWidth: canvasSize.width * 0.7
        )

        var stamp = PlacedStamp(emoji: "✏️", position: center, size: fontSize)
        stamp.stampText = text
        stamp.fontName = fontId
        stamp.fontStyle = fontStyle
        stamp.textAlignment = alignment
        stamp.textColor = color
        stamp.textBgColor = bgColor
        stamp.shadowEnabled = shadowEnabled
        stamp.shadowColor = shadowColor
        stamp.shadowBlur = shadowBlur
        stamp.shadowOffsetX = shadowOffsetX
        stamp.shadowOffsetY = shadowOffsetY
        stamp.stampWidth = natW
        stamp.stampHeight = natH
        appendStampToLayer(stamp)
        selectedStampId = stamp.id
        showStampMagicMenu = true
        suppressNextCanvasTap()
    }

    /// Measure text at a good starting font size, respecting ONLY explicit line breaks.
    /// Each line is measured independently — no word wrap.
    /// Returns (width, height, fontSize).
    func naturalTextStampSize(text: String, fontId: String, fontStyle: String, maxWidth: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let baseFontSize: CGFloat = 48
        let hPadding: CGFloat = 10
        let vPadding: CGFloat = 5
        let font = TextStampFont.font(forId: fontId, style: fontStyle).withSize(baseFontSize)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]

        // Measure each explicit line using same options as the render call
        // (boundingRect with .usesLineFragmentOrigin/.usesFontLeading) so sizes agree.
        let lines = text.components(separatedBy: "\n")
        var maxLineW: CGFloat = 0
        var totalH: CGFloat = 0
        for line in lines {
            let str = (line.isEmpty ? " " : line) as NSString
            let br = str.boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs, context: nil)
            maxLineW = max(maxLineW, ceil(br.width))
            totalH += ceil(br.height)
        }

        // Add line spacing between lines
        let lineSpacing: CGFloat = baseFontSize * 0.15 * CGFloat(max(lines.count - 1, 0))
        let w = maxLineW + hPadding * 2
        let h = totalH + lineSpacing + vPadding * 2
        return (w, h, baseFontSize)
    }

    /// Compute cover-fit rect for background image in canvas
    func backgroundDrawRect(imgSize: CGSize, canvasSize: CGSize, offset: CGSize) -> CGRect {
        guard imgSize.width > 0, imgSize.height > 0 else {
            return CGRect(origin: .zero, size: canvasSize)
        }
        let scale = max(canvasSize.width / imgSize.width, canvasSize.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        // Center + apply offset
        let x = (canvasSize.width - drawW) / 2 + offset.width
        let y = (canvasSize.height - drawH) / 2 + offset.height
        return CGRect(x: x, y: y, width: drawW, height: drawH)
    }

    /// Clamp offset so image never exposes canvas background on any side
    func clampedBackgroundOffset(_ offset: CGSize) -> CGSize {
        guard let img = canvasBackgroundImage else { return .zero }
        let scale = max(canvasSize.width / img.size.width, canvasSize.height / img.size.height)
        let drawW = img.size.width * scale
        let drawH = img.size.height * scale
        let maxX = max(0, (drawW - canvasSize.width) / 2)
        let maxY = max(0, (drawH - canvasSize.height) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, offset.width)),
            height: min(maxY, max(-maxY, offset.height))
        )
    }

    var videoTimelineButton: some View {
        ZStack {
            Circle()
                .fill(showVideoTimeline ? Color.blue.opacity(0.15) : Color(white: 0.95))
                .frame(width: 38, height: 38)
                .overlay(Circle().stroke(showVideoTimeline ? Color.blue : Color.gray.opacity(0.4),
                                         lineWidth: showVideoTimeline ? 2.5 : 1))
            Image(systemName: "film")
                .font(.system(size: 18))
                .foregroundColor(showVideoTimeline ? .blue : .gray)
        }
        .onTapGesture {
            timelineThumbnails = generateTimelineThumbnails()
            showVideoTimeline = true
        }
        .sheet(isPresented: $showVideoTimeline) {
            VideoTimelineView(
                document: currentSkadoodleDocument(),
                chapterBreaks: $chapterBreaks,
                targetContentDurationSeconds: $targetContentDurationSeconds,
                thumbnails: timelineThumbnails,
                canvasSize: canvasSize
            )
        }
    }

    var canvasColorButton: some View {
        ZStack {
            if let img = canvasBackgroundImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 42, height: 42)
                    .clipped()
            } else {
                canvasColor
            }
        }
        .frame(width: 42, height: 42)
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.5), lineWidth: 2))
        .onTapGesture {
            bgNavPath = NavigationPath()
            saveBgStateForCancel()
            showCanvasBgSheet = true
        }
        .onLongPressGesture {
            // Long-press: jump straight to background editor (image backgrounds only)
            if canvasBackgroundImage != nil {
                saveBgStateForCancel()
                showBgEditor = true
            } else {
                bgNavPath = NavigationPath()
                showCanvasBgSheet = true
            }
        }
        .sheet(isPresented: $showCanvasImagePicker) {
            ImagePickerCallback { image in
                BackgroundPhotoHistory.shared.add(image) // async internally — won't block
                canvasBackgroundImage = image
                backgroundOffset = .zero
                backgroundZoom = 1.0
                resetBgEffects()
                // Go straight to effects screen, same as tapping a thumbnail
                pendingBgHistoryIndex = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    bgNavPath.append(0)
                }
            }
        }
        .sheet(isPresented: $showCanvasBgSheet, onDismiss: {
            if !bgPickerWasApplied {
                restoreSavedBgState()
            }
            bgPickerWasApplied = false
        }) {
            NavigationStack(path: $bgNavPath) {
                CanvasColorPickerView(currentColor: selectedCanvasColor,
                    onSelectColor: { newColor in
                        bgPickerWasApplied = true
                        undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation))
                        redoStack = []
                        selectedCanvasColor = newColor
                        recentCanvasColors = RecentCanvasColors.add(newColor)
                        RecentCanvasColors.saveSelected(newColor)
                        canvasBackgroundImage = nil
                        backgroundOffset = .zero
                        backgroundZoom = 1.0
                        resetBgEffects()
                    }, onPickPhoto: {
                        showCanvasImagePicker = true
                    }, onPreviewPhoto: { img in
                        canvasBackgroundImage = img
                        backgroundOffset = .zero
                        backgroundZoom = 1.0
                        resetBgEffects()
                    }, onGoToEffects: { idx in
                        pendingBgHistoryIndex = idx
                        bgNavPath.append(0)
                    }, onApply: { idx in
                        bgPickerWasApplied = true
                        undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: savedBgImage, backgroundOffset: savedBgOffset, bgOpacity: savedBgOpacity, bgBlur: savedBgBlur, bgBrightness: savedBgBrightness, bgSaturation: savedBgSaturation))
                        redoStack = []
                        BackgroundPhotoHistory.shared.moveToTop(at: idx)
                        showCanvasBgSheet = false
                    }, onPickerCancel: {
                        bgPickerWasApplied = true // restore already done here; skip onDismiss restore
                        restoreSavedBgState()
                    }, onExtractStamps: { img in
                        showCanvasBgSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            bgSegmentationItem = SegmentationItem(images: [img])
                        }
                    }, onUseAsStamp: { img in
                        showCanvasBgSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            pushUndoSnapshot()
                            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                            let size = defaultStampSize(imageSize: img.size)
                            var stamp = PlacedStamp(emoji: "📷", position: center, size: size)
                            stamp.inlineImage = img
                            // Register in the stamp tray so it appears in Photos recents
                            let saved = CustomStampManager.shared.addStamp(image: img, source: .photo)
                            stamp.customImageId = saved?.id
                            appendStampToLayer(stamp)
                            selectedStampId = stamp.id
                            scheduleSnugScan(for: stamp.id, image: img)
                            isStampMode = true
                            showStampMagicMenu = true
                            suppressNextCanvasTap()
                        }
                    }, initialHistoryIndex: {
                        guard canvasBackgroundImage != nil else { return nil }
                        return BackgroundPhotoHistory.shared.fullImages.isEmpty ? nil : 0
                    }())
                    .navigationDestination(for: Int.self) { _ in
                        BackgroundEditorView(
                            backgroundImage: canvasBackgroundImage,
                            canvasColor: canvasColor,
                            bgOpacity: $bgOpacity,
                            bgBlur: $bgBlur,
                            bgBrightness: $bgBrightness,
                            bgSaturation: $bgSaturation,
                            backgroundOffset: $backgroundOffset,
                            backgroundZoom: $backgroundZoom,
                            lines: allDrawingLines,
                            stamps: placedStamps,
                            canvasSize: canvasSize,
                            onExtractionResult: { subject in
                                pendingExtractedSubject = subject
                            },
                            onCancel: {
                                restoreSavedBgState()
                                pendingBgHistoryIndex = nil
                                pendingExtractedSubject = nil
                                showCanvasBgSheet = false
                            },
                            onDone: { bakedImage in
                                bgPickerWasApplied = true
                                let hasBgChange = pendingBgHistoryIndex != nil
                                let hasStamp = pendingExtractedSubject != nil
                                if hasBgChange || hasStamp || bakedImage != nil {
                                    undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: savedBgImage, backgroundOffset: savedBgOffset, bgOpacity: savedBgOpacity, bgBlur: savedBgBlur, bgBrightness: savedBgBrightness, bgSaturation: savedBgSaturation))
                                    redoStack = []
                                }
                                if let baked = bakedImage {
                                    canvasBackgroundImage = baked
                                    backgroundOffset = .zero
                                    backgroundZoom = 1.0
                                }
                                if let idx = pendingBgHistoryIndex {
                                    BackgroundPhotoHistory.shared.moveToTop(at: idx)
                                    pendingBgHistoryIndex = nil
                                }
                                if let subject = pendingExtractedSubject {
                                    let result = subject.croppedToContentWithOrigin()
                                    let cropped = result?.image ?? subject
                                    let cropOrigin = result?.origin ?? .zero
                                    let savedStamp = CustomStampManager.shared.addStamp(image: cropped, source: .photo)
                                    // Same fill scale as embedded overlay
                                    let fillScale = subject.size.width > 0 && subject.size.height > 0
                                        ? max(canvasSize.width / subject.size.width, canvasSize.height / subject.size.height)
                                        : 1.0
                                    let displayW = cropped.size.width * fillScale
                                    let displayH = cropped.size.height * fillScale
                                    // Project crop center from full-image space to canvas space
                                    let imgOriginX = (canvasSize.width  - subject.size.width  * fillScale) / 2
                                    let imgOriginY = (canvasSize.height - subject.size.height * fillScale) / 2
                                    let stampX = imgOriginX + (cropOrigin.x + cropped.size.width  / 2) * fillScale
                                    let stampY = imgOriginY + (cropOrigin.y + cropped.size.height / 2) * fillScale
                                    var stamp = PlacedStamp(emoji: "📷", position: CGPoint(x: stampX, y: stampY), size: max(displayW, displayH))
                                    stamp.inlineImage = cropped
                                    stamp.customImageId = savedStamp?.id  // disk fallback for dupe
                                    stamp.stampWidth = displayW
                                    stamp.stampHeight = displayH
                                    appendStampToLayer(stamp)
                                    scheduleSnugScan(for: stamp.id, image: cropped)
                                    pendingExtractedSubject = nil
                                }
                                showCanvasBgSheet = false
                            }
                        )
                    }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $bgSegmentationItem) { item in
            // bypassSingle: false — always show the picker so the user confirms which
            // objects to use. Without this, .task can fire once per history item as the
            // background sheet dismisses, placing duplicate stamps on canvas.
            ObjectSegmentationSheet(images: item.images, bypassSingle: false) { cutouts in
                bgSegmentationItem = nil
                var stampIds: [UUID] = []
                for cutout in cutouts {
                    if let stamp = CustomStampManager.shared.addStamp(image: cutout) {
                        stampIds.append(stamp.id)
                    }
                }
                // Place extracted stamps directly on the canvas (staggered from center),
                // same as the photo picker extraction path.
                if !stampIds.isEmpty {
                    placeFullPhotoStamps(stampIds)
                }
            }
        }
        .sheet(isPresented: $showOpacitySheet, onDismiss: {
            opacityTargetId = nil
        }) {
            LayerOpacitySheet(
                targetId: opacityTargetId,
                drawingLayers: $drawingLayers,
                placedStamps: $placedStamps,
                pushSnapshot: { pushUndoSnapshot() }
            )
            .presentationDetents([.height(180)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showBgEditor) {
            NavigationView {
                BackgroundEditorView(
                    backgroundImage: canvasBackgroundImage,
                    canvasColor: canvasColor,
                    bgOpacity: $bgOpacity,
                    bgBlur: $bgBlur,
                    bgBrightness: $bgBrightness,
                    bgSaturation: $bgSaturation,
                    backgroundOffset: $backgroundOffset,
                    backgroundZoom: $backgroundZoom,
                    lines: allDrawingLines,
                    stamps: placedStamps,
                    canvasSize: canvasSize,
                    onExtractionResult: { subject in
                        pendingExtractedSubject = subject
                    },
                    onCancel: {
                        restoreSavedBgState()
                        pendingExtractedSubject = nil
                        showBgEditor = false
                    },
                    onDone: { bakedImage in
                        if bakedImage != nil || pendingExtractedSubject != nil {
                            undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: savedBgImage, backgroundOffset: savedBgOffset, bgOpacity: savedBgOpacity, bgBlur: savedBgBlur, bgBrightness: savedBgBrightness, bgSaturation: savedBgSaturation))
                            redoStack = []
                        }
                        if let baked = bakedImage {
                            canvasBackgroundImage = baked
                            backgroundOffset = .zero
                            backgroundZoom = 1.0
                        }
                        if let subject = pendingExtractedSubject {
                            let result = subject.croppedToContentWithOrigin()
                            let cropped = result?.image ?? subject
                            let cropOrigin = result?.origin ?? .zero
                            let savedStamp = CustomStampManager.shared.addStamp(image: cropped, source: .photo)
                            // Same fill scale as embedded overlay
                            let fillScale = subject.size.width > 0 && subject.size.height > 0
                                ? max(canvasSize.width / subject.size.width, canvasSize.height / subject.size.height)
                                : 1.0
                            let displayW = cropped.size.width * fillScale
                            let displayH = cropped.size.height * fillScale
                            // Project crop center from full-image space to canvas space
                            let imgOriginX = (canvasSize.width  - subject.size.width  * fillScale) / 2
                            let imgOriginY = (canvasSize.height - subject.size.height * fillScale) / 2
                            let stampX = imgOriginX + (cropOrigin.x + cropped.size.width  / 2) * fillScale
                            let stampY = imgOriginY + (cropOrigin.y + cropped.size.height / 2) * fillScale
                            var stamp = PlacedStamp(emoji: "📷", position: CGPoint(x: stampX, y: stampY), size: max(displayW, displayH))
                            stamp.inlineImage = cropped
                            stamp.customImageId = savedStamp?.id  // disk fallback for dupe
                            stamp.stampWidth = displayW
                            stamp.stampHeight = displayH
                            appendStampToLayer(stamp)
                            scheduleSnugScan(for: stamp.id, image: cropped)
                            pendingExtractedSubject = nil
                        }
                        showBgEditor = false
                    }
                )
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                VStack(spacing: 0) {
                    GeometryReader { geo in
                        // Canvas color — always rendered first so bg image opacity tints correctly
                        canvasColor

                        // Live face canvas — v4, see isLiveFaceCanvasEnabled above. Aug 16: this
                        // is now a full mode switch, not a layer — while it's on, it's the ONLY
                        // thing rendered in this GeometryReader (besides the plain canvasColor
                        // fill behind it). Everything else — background image, real drawing/
                        // stamp layers, all their gesture handling — is wrapped in the
                        // `if !isLiveFaceCanvasEnabled` block below and doesn't render at all,
                        // not just hit-test-disabled. Nothing about the real saved doodle is
                        // touched; it's just not what's on screen while this is active. See
                        // LiveFaceCanvasView.swift's header for the fuller reasoning.
                        if isLiveFaceCanvasEnabled {
                            LiveFaceCanvasView(
                                tracker: liveFaceCanvas,
                                strokeColor: currentColor,
                                lineWidth: lineWidth,
                                isEraser: isEraser,
                                isMeshFrozen: isFaceMeshFrozen,
                                clearToken: faceCanvasClearToken,
                                pendingStampEmoji: $pendingFaceStampEmoji,
                                pendingStampImage: $pendingFaceStampImage,
                                pendingStampSizeFraction: $pendingFaceStampSizeFraction
                            )

                            // Aug 16, stamps-on-mesh v1: the only visible sign a stamp is
                            // "armed" and waiting for a tap — without this, picking a stamp from
                            // the tray while in face mode would silently do nothing until you
                            // happened to tap the mesh, with no clue why. See DrawScreen's
                            // StampToolButton onPlace closure below for how this gets set.
                            if pendingFaceStampEmoji != nil || pendingFaceStampImage != nil {
                                VStack {
                                    Spacer()
                                    // Sizing fix, same day: a pinchable preview, since the
                                    // hardcoded fixed size Eddie hit ("we cant size them so they
                                    // end up smal stamps") had no user control at all. Preview
                                    // side length is a rough screen-points stand-in for the
                                    // texture's own sizeFraction units (geo.size.width is a
                                    // reasonable proxy for "the mesh's own width," close enough
                                    // for relative pinch feedback — not meant to be a pixel-exact
                                    // preview of the baked result). Sized independently of WHERE
                                    // it'll land — position is still chosen separately, by the tap
                                    // on the mesh that actually places it.
                                    let livePreviewFraction = clampedStampSizeFraction(pendingFaceStampSizeFraction * pendingFaceStampPinchDelta)
                                    Group {
                                        if let img = pendingFaceStampImage {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFit()
                                        } else if let emoji = pendingFaceStampEmoji {
                                            Text(emoji)
                                                .font(.system(size: geo.size.width * livePreviewFraction * 0.8))
                                        }
                                    }
                                    .frame(width: geo.size.width * livePreviewFraction, height: geo.size.width * livePreviewFraction)
                                    .gesture(faceStampSizeGesture)
                                    .padding(.bottom, 10)

                                    HStack(spacing: 10) {
                                        Text("Pinch to resize · tap your face to place it")
                                            .font(.system(size: 13, weight: .medium))
                                        Button("Cancel") {
                                            pendingFaceStampEmoji = nil
                                            pendingFaceStampImage = nil
                                        }
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.red)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Color(UIColor.secondarySystemBackground).opacity(0.92))
                                    .cornerRadius(12)
                                    .padding(.bottom, 28)
                                }
                                .allowsHitTesting(true)
                            }
                        }

                        // The normal layered canvas — background image, real drawing/stamp
                        // layers, and all their gesture handling. Hidden entirely (not just
                        // hit-test-disabled) while face mode is on, since LiveFaceCanvasView
                        // above is the whole canvas in that mode. See its comment above.
                        if !isLiveFaceCanvasEnabled {
                        // Background image layer — rendered here so SwiftUI modifiers apply cleanly
                        if let bgImg = canvasBackgroundImage {
                            let imgW = bgImg.size.width, imgH = bgImg.size.height
                            let scale = imgW > 0 && imgH > 0 ? max(geo.size.width / imgW, geo.size.height / imgH) : 1
                            // backgroundZoom is live here so the canvas behind the Effects sheet
                            // (visible on iPad) reflects a pinch-zoom commit the same way it
                            // already reflects a drag commit via backgroundOffset — both are
                            // baked into canvasBackgroundImage's real pixels and reset to
                            // identity the moment the Effects sheet closes (Done or Cancel).
                            Image(uiImage: bgImg)
                                .resizable()
                                .frame(width: imgW * scale * backgroundZoom, height: imgH * scale * backgroundZoom)
                                .offset(x: backgroundOffset.width, y: backgroundOffset.height)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                                .clipped()
                                .blur(radius: bgBlur, opaque: true)
                                .brightness(bgBrightness)
                                .saturation(bgSaturation)
                                .opacity(bgOpacity)
                                .allowsHitTesting(false)
                        }
                        // Input handler — no self-rendering; external layer canvases handle display.
                        // canvasColor: .clear — the visual background comes from the canvasColor layer
                        // at the top of this ZStack (a few lines above). Passing canvasColor here
                        // would add a second semi-transparent layer on top, double-stacking the color
                        // and making the eraser unable to match the correct composited background.
                        mainDrawingCanvasView(geo: geo)

                        // Render all layers in z-order: drawings and stamps fully interleaved
                        ForEach(layerOrder) { entry in
                            layerEntryView(entry)
                        }

                        // Gesture-only overlay: transparent UIKit stamp interaction
                        ZStack {
                        StampCanvasView(
                            stamps: $placedStamps,
                            selectedStampId: $selectedStampId,
                            showStampMagicMenu: $showStampMagicMenu,
                            canvasSize: canvasSize,
                            rotatingId: $stampRotatingId,
                            layerOrder: layerOrder,
                            onBeforeStampChange: { pushUndoSnapshot() },
                            onStampDuped: { dupe in appendStampToLayer(dupe) },
                            onStampDeleted: { id in removeStampFromLayerOrder(id) }
                        )
                        .frame(width: canvasSize.width, height: canvasSize.height)
                        // Same reasoning as mainDrawingCanvasView's drawingEnabled above — the
                        // playback overlay sits visually on top, but hit-testing is a separate
                        // concern from z-order and needs its own explicit gate.
                        .allowsHitTesting(!showBeatPlayback)
                        // Selection indicator — snug bounding rect
                        snugRectOverlay
                        // Magic menu renders on top of all stamps
                        activeMagicMenuView
                        // Window-level pinch + long press + instant stamp pan
                        windowPinchView
                        } // end stamps ZStack
                        .coordinateSpace(name: "stampCanvas")
                        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
                        .fixedSize()
                        .clipped()

                        // Live playback — see beatPlaybackOverlay's own doc comment. Last
                        // sibling in this GeometryReader so it renders on top of everything
                        // else (background, drawing, stamps) when active, matching the
                        // existing top-leading sizing convention the stamps ZStack above uses.
                        beatPlaybackOverlay
                            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
                        } // end !isLiveFaceCanvasEnabled
                    }
                    .cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.25), lineWidth: 1))
                    .overlay(alignment: .top) { debugPressureOverlay }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    voiceStatusStrip
                        // Eddie's correction: "if its not recognized dont do anything... just
                        // leave the last thing there... flash what they said for 3-5 seconds
                        // with the 2nd line saying unrecognized... then go back to the last
                        // thing." So this no longer touches voiceMenuDisplay at all — it just
                        // shows a temporary flash ON TOP (see voiceStatusStrip's render
                        // priority) that clears itself, restoring whatever was underneath.
                        .onChange(of: voiceCommands.showNotRecognized) { _, isUnrecognized in
                            guard isUnrecognized else { return }
                            voiceUnrecognizedFlashText = voiceCommands.lastHeardText
                            voiceUnrecognizedFlashToken += 1
                            let myToken = voiceUnrecognizedFlashToken
                            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                                guard myToken == voiceUnrecognizedFlashToken else { return }
                                voiceUnrecognizedFlashText = nil
                            }
                        }

                    beatsBar

                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            // Video timeline / chapter editor
                            videoTimelineButton
                                .padding(.leading, 16)

                            // Background color button — slightly larger, clearly different
                            canvasColorButton

                            // Eraser — prominently placed next to background button
                            ZStack {
                                Circle()
                                    .fill(isEraser ? Color.blue.opacity(0.15) : Color(white: 0.95))
                                    .frame(width: 38, height: 38)
                                    .overlay(Circle().stroke(isEraser ? Color.blue : Color.gray.opacity(0.4),
                                                             lineWidth: isEraser ? 2.5 : 1))
                                Image(systemName: "eraser.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(isEraser ? .blue : .gray)
                            }
                            .onTapGesture {
                                if !isEraser { swap(&lineWidth, &otherWidth) }
                                isEraser = true
                            }

                            ScrollViewReader { colorRowProxy in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        // + opens system ColorPicker
                                        Button {
                                            penPickerColor = currentColor
                                            // Force false→true even if stuck true (stale-picker
                                            // state from cancelled-swipe + X-tap sequence) so
                                            // updateUIView fires and the stale guard in
                                            // _ColorPickerPresenter clears the stuck state.
                                            showPenColorPicker = false
                                            DispatchQueue.main.async { showPenColorPicker = true }
                                        } label: {
                                            ZStack {
                                                Circle().fill(Color(UIColor.secondarySystemBackground))
                                                    .frame(width: 30, height: 30)
                                                Image(systemName: "plus.circle.fill")
                                                    .font(.system(size: 22))
                                                    .foregroundColor(.blue)
                                            }
                                        }
                                        .id(colorRowStartID)
                                        .colorPickerSheet(isPresented: $showPenColorPicker, color: $penPickerColor) { picked in
                                            recentColors = RecentColors.add(picked)
                                            selectedColorIndex = 0
                                            if isEraser { swap(&lineWidth, &otherWidth) }
                                            isEraser = false
                                        }
                                        ForEach(recentColors, id: \.self) { color in
                                            colorCircle(color)
                                        }
                                    }
                                    .padding(.leading, 9)
                                    .padding(.trailing, 16)
                                    .padding(.vertical, 8)
                                }
                                .onChange(of: colorRowScrollTrigger) { _, _ in
                                    withAnimation { colorRowProxy.scrollTo(colorRowStartID, anchor: .leading) }
                                }
                            }
                            .padding(.trailing, 4)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            // Text stamp button — "T"
                            Button {
                                showTextComposer = true
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(UIColor.secondarySystemBackground))
                                        .frame(width: 38, height: 38)
                                        .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 1))
                                    Text("T")
                                        .font(.system(size: 20, weight: .bold, design: .serif))
                                        .foregroundColor(.primary)
                                }
                            }

                            // Stamp button — LEFT of pen, enters/exits stamp mode or opens picker.
                            // Aug 16, stamps-on-mesh v1: this same button/picker is shared with
                            // face mode (it lives outside the `if !isLiveFaceCanvasEnabled` block,
                            // same as the rest of this toolbar row) — these three callbacks branch
                            // on isLiveFaceCanvasEnabled so picking a stamp arms it for a tap on
                            // the mesh instead of silently placing a PlacedStamp on the real,
                            // hidden canvas (the same category of bug the Clear button had before
                            // it got fixed). Multi-select in face mode is deliberately narrowed to
                            // "arm the last one picked" rather than staggering several at once —
                            // there's no flat canvas to stagger them across.
                            StampToolButton(
                                selectedStamp: $selectedStamp,
                                placedStamps: $placedStamps,
                                stampUndoStack: $stampUndoStack,
                                selectedCustomStampId: $lastCustomStampIdString,
                                isCustomStampMode: $isCustomStampMode,
                                canvasSize: canvasSize,
                                onPlace: {
                                    guard isLiveFaceCanvasEnabled else { autoPlaceStamp(); return }
                                    if isCustomStampMode, let customId = UUID(uuidString: lastCustomStampIdString),
                                       let img = CustomStampManager.shared.stamps.first(where: { $0.id == customId })?.image {
                                        pendingFaceStampImage = img
                                        pendingFaceStampEmoji = nil
                                    } else {
                                        pendingFaceStampEmoji = selectedStamp
                                        pendingFaceStampImage = nil
                                    }
                                },
                                onPlaceMultipleStamps: { ids in
                                    guard isLiveFaceCanvasEnabled else { placeFullPhotoStamps(ids); return }
                                    if let lastId = ids.last, let img = CustomStampManager.shared.stamps.first(where: { $0.id == lastId })?.image {
                                        pendingFaceStampImage = img
                                        pendingFaceStampEmoji = nil
                                    }
                                },
                                onPlaceMultipleEmojis: { emojis in
                                    guard isLiveFaceCanvasEnabled else { placeMultipleEmojis(emojis); return }
                                    if let last = emojis.last {
                                        pendingFaceStampEmoji = last
                                        pendingFaceStampImage = nil
                                    }
                                },
                                voiceOpenTrigger: voiceOpenStampsTrigger
                            )

                            // Pen Studio button — always just opens pen studio
                            Button(action: {
                                showPenStudio = true
                            }) {
                                ZStack {
                                    Circle()
                                        .fill(Color(UIColor.secondarySystemBackground))
                                        .frame(width: 34, height: 34)
                                        .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 1))
                                    Image(systemName: currentPenType.icon)
                                        .font(.system(size: 20))
                                        .foregroundColor(.primary)
                                }
                            }
                            .sheet(isPresented: $showPenStudio) {
                                PenStudioSheet(penType: $currentPenType, colorB: $dualToneColorB, currentColor: currentColor)
                                    .presentationDragIndicator(.visible)
                            }
                            .sheet(isPresented: $showTextComposer, onDismiss: {
                                editingStampId = nil
                            }) {
                                TextComposerSheet(
                                    initialText: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.stampText
                                    },
                                    initialFontStyle: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.fontStyle
                                    },
                                    initialAlignment: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.textAlignment
                                    },
                                    initialTextColor: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.textColor
                                    },
                                    initialTextBgColor: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.textBgColor
                                    },
                                    initialShadowEnabled: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.shadowEnabled
                                    },
                                    initialShadowColor: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.shadowColor
                                    },
                                    initialShadowBlur: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.shadowBlur
                                    },
                                    initialShadowOffsetX: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.shadowOffsetX
                                    },
                                    initialShadowOffsetY: editingStampId.flatMap { id in
                                        placedStamps.first(where: { $0.id == id })?.shadowOffsetY
                                    },
                                    onPlace: { text, fontId, fontStyle, alignment, color, bgColor, shEnabled, shColor, shBlur, shOffX, shOffY in
                                        if let editId = editingStampId,
                                           let idx = placedStamps.firstIndex(where: { $0.id == editId }) {
                                            // Edit existing — update in place, recompute dimensions
                                            undoStack.append(CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation))
                                            redoStack = []
                                            let (natW, natH, baseFontSize) = naturalTextStampSize(text: text, fontId: fontId, fontStyle: fontStyle, maxWidth: canvasSize.width * 0.7)
                                            let existingSize = placedStamps[idx].size
                                            let scale = existingSize / baseFontSize
                                            placedStamps[idx].stampText = text
                                            placedStamps[idx].fontName = fontId
                                            placedStamps[idx].fontStyle = fontStyle
                                            placedStamps[idx].textAlignment = alignment
                                            placedStamps[idx].textColor = color
                                            placedStamps[idx].textBgColor = bgColor
                                            placedStamps[idx].shadowEnabled = shEnabled
                                            placedStamps[idx].shadowColor = shColor
                                            placedStamps[idx].shadowBlur = shBlur
                                            placedStamps[idx].shadowOffsetX = shOffX
                                            placedStamps[idx].shadowOffsetY = shOffY
                                            placedStamps[idx].stampWidth = natW * scale
                                            placedStamps[idx].stampHeight = natH * scale
                                            selectedStampId = editId
                                            showStampMagicMenu = true
                                        } else {
                                            placeTextStamp(text: text, fontId: fontId, fontStyle: fontStyle, alignment: alignment, color: color, bgColor: bgColor, shadowEnabled: shEnabled, shadowColor: shColor, shadowBlur: shBlur, shadowOffsetX: shOffX, shadowOffsetY: shOffY)
                                        }
                                        showTextComposer = false
                                        editingStampId = nil
                                    }
                                )
                            }

                            // v1 voice commands toggle — experimental, see CLAUDE.md.
                            Button {
                                if voiceCommands.isListening {
                                    voiceCommands.stop()
                                } else {
                                    voiceCommands.onCommand = { token in handleVoiceCommand(token) }
                                    voiceCommands.start()
                                    if let toolsCategory = VoiceCommandManager.voiceMenuCategories["menuTools"] {
                                        voiceMenuDisplay = (category: toolsCategory, categoryKey: "menuTools", highlightedToken: nil)
                                    }
                                }
                            } label: {
                                Image(systemName: voiceCommands.isListening ? "mic.fill" : "mic.slash")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(voiceCommands.isListening ? .red : .secondary)
                            }

                            // v1 live face canvas toggle — experimental, temporary placement
                            // (Eddie: "put it anywhere u can find room"). Not guarded by
                            // LiveFaceCanvasTracker.isSupported yet since this is a dev-only
                            // test pass — worth adding before this goes anywhere near a release.
                            Button {
                                isLiveFaceCanvasEnabled.toggle()
                                if isLiveFaceCanvasEnabled {
                                    liveFaceCanvas.start()
                                } else {
                                    liveFaceCanvas.stop()
                                    // Always re-enter face mode live, not
                                    // still frozen from whatever state it
                                    // was left in last time.
                                    isFaceMeshFrozen = false
                                }
                            } label: {
                                Image(systemName: isLiveFaceCanvasEnabled ? "face.smiling.inverse" : "face.smiling")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(isLiveFaceCanvasEnabled ? .blue : .secondary)
                            }

                            // Aug 16, second pass — Eddie: "suspend camera updating but let
                            // you draw on that static mesh." Only meaningful while face mode
                            // is on; hidden otherwise rather than shown-but-disabled, since it
                            // has nothing to act on outside face mode.
                            if isLiveFaceCanvasEnabled {
                                Button {
                                    isFaceMeshFrozen.toggle()
                                } label: {
                                    Image(systemName: isFaceMeshFrozen ? "snowflake.circle.fill" : "snowflake")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundColor(isFaceMeshFrozen ? .blue : .secondary)
                                }
                            }

                            Button {
                                showThicknessPicker.toggle()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(UIColor.secondarySystemBackground))
                                        .frame(width: 34, height: 34)
                                    Circle()
                                        .fill(Color.primary)
                                        .frame(width: min(lineWidth, 24), height: min(lineWidth, 24))
                                }
                            }
                            Button(action: {
                                guard !undoStack.isEmpty else { return }
                                let cur = CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)
                                redoStack.append(cur)
                                let last = undoStack.removeLast()
                                drawingLayers = last.drawingLayers
                                placedStamps = last.stamps
                                layerOrder = last.layerOrder
                                canvasBackgroundImage = last.backgroundImage
                                backgroundOffset = last.backgroundOffset
                                bgOpacity = last.bgOpacity
                                bgBlur = last.bgBlur
                                bgBrightness = last.bgBrightness
                                bgSaturation = last.bgSaturation
                                // Revalidate selection — restored state may not have the previously selected layer/stamp
                                if let sid = selectedStampId, !placedStamps.contains(where: { $0.id == sid }) {
                                    selectedStampId = nil; showStampMagicMenu = false
                                }
                                ensureLayerSelection()
                            }) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(undoStack.isEmpty ? .gray.opacity(0.4) : .blue)
                            }
                            .disabled(undoStack.isEmpty)
                            Button(action: {
                                guard !redoStack.isEmpty else { return }
                                let cur = CanvasSnapshot(drawingLayers: drawingLayers, stamps: placedStamps, layerOrder: layerOrder, backgroundImage: canvasBackgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)
                                undoStack.append(cur)
                                let last = redoStack.removeLast()
                                drawingLayers = last.drawingLayers
                                placedStamps = last.stamps
                                layerOrder = last.layerOrder
                                canvasBackgroundImage = last.backgroundImage
                                backgroundOffset = last.backgroundOffset
                                bgOpacity = last.bgOpacity
                                bgBlur = last.bgBlur
                                bgBrightness = last.bgBrightness
                                bgSaturation = last.bgSaturation
                                if let sid = selectedStampId, !placedStamps.contains(where: { $0.id == sid }) {
                                    selectedStampId = nil; showStampMagicMenu = false
                                }
                                ensureLayerSelection()
                            }) {
                                Image(systemName: "arrow.uturn.forward")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(redoStack.isEmpty ? .gray.opacity(0.4) : .blue)
                            }
                            .disabled(redoStack.isEmpty)
                            Button("Clear") {
                                // Face mode: the real canvas (drawingLayers/placedStamps/
                                // canvasBackgroundImage) is hidden and untouched while face
                                // mode is on — Clear has nothing to do with it. Bumping this
                                // token is what actually resets the visible thing, the live
                                // paint texture on the mesh. See LiveFaceCanvasView.clearToken.
                                guard !isLiveFaceCanvasEnabled else {
                                    faceCanvasClearToken += 1
                                    return
                                }
                                let thingCount = (allLinesEmpty ? 0 : 1) + (placedStamps.isEmpty ? 0 : 1) + (canvasBackgroundImage != nil ? 1 : 0)
                                if thingCount == 1 {
                                    // Only one thing — clear it directly, no sheet
                                    pushUndoSnapshot()
                                    if canvasBackgroundImage != nil {
                                        canvasBackgroundImage = nil; backgroundOffset = .zero; backgroundZoom = 1.0
                                    } else if !allLinesEmpty {
                                        // Remove all drawing layers. Stamps keep their relative order.
                                        // First stroke after clear lazily creates a fresh drawing layer.
                                        let stampEntries = layerOrder.filter { if case .stamp = $0 { return true } else { return false } }
                                        drawingLayers = []
                                        layerOrder = stampEntries
                                        hiddenLayerIds = hiddenLayerIds.intersection(Set(placedStamps.map { $0.id }))
                                        userSelectedLayerId = nil
                                        lastStrokeWasEraser = false
                                        chapterBreaks = []
                                        targetContentDurationSeconds = 20
                                    } else if !placedStamps.isEmpty {
                                        // Only stamps — remove all stamps. Canvas is empty; first stroke creates a layer.
                                        placedStamps = []
                                        drawingLayers = []
                                        layerOrder = []
                                        stampUndoStack = []; stampRedoStack = []
                                        hiddenLayerIds = []
                                        selectedStampId = nil; showStampMagicMenu = false
                                        userSelectedLayerId = nil
                                        lastStrokeWasEraser = false
                                        chapterBreaks = []
                                        targetContentDurationSeconds = 20
                                    }
                                    // Canvas is now fully empty either way — see
                                    // resetBeatsIfActive()'s doc comment for why Beats resets too.
                                    resetBeatsIfActive()
                                } else {
                                    showClearSheet = true
                                }
                            }
                            // Face mode: always enabled/red rather than gated on the real
                            // canvas's (irrelevant, hidden) empty state — there's no cheap way
                            // to know whether the live paint texture actually has anything on
                            // it, and tapping Clear on an already-blank mask is harmless.
                            .foregroundColor(isLiveFaceCanvasEnabled || !(allLinesEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil) ? .red : .gray.opacity(0.4))
                            .font(.system(size: 16, weight: .medium))
                            .disabled(!isLiveFaceCanvasEnabled && allLinesEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil)
                            .confirmationDialog("Clear Canvas", isPresented: $showClearSheet, titleVisibility: .visible) {
                                // Sheet only shown when 2+ things exist — Clear All always relevant
                                Button("Clear All", role: .destructive) {
                                    pushUndoSnapshot()
                                    drawingLayers = []
                                    layerOrder = []
                                    placedStamps = []
                                    stampUndoStack = []; stampRedoStack = []
                                    canvasBackgroundImage = nil
                                    backgroundOffset = .zero
                                    backgroundZoom = 1.0
                                    hiddenLayerIds = []
                                    selectedStampId = nil; showStampMagicMenu = false
                                    userSelectedLayerId = nil
                                    lastStrokeWasEraser = false
                                    chapterBreaks = []
                                    targetContentDurationSeconds = 20
                                    resetBeatsIfActive()
                                }
                                if canvasBackgroundImage != nil {
                                    Button("Clear Background", role: .destructive) {
                                        pushUndoSnapshot()
                                        canvasBackgroundImage = nil
                                        backgroundOffset = .zero
                                        backgroundZoom = 1.0
                                    }
                                }
                                if !allLinesEmpty {
                                    Button("Clear Drawing", role: .destructive) {
                                        pushUndoSnapshot()
                                        // Remove all drawing layers. Stamps keep their relative order.
                                        // First stroke lazily creates a fresh drawing layer.
                                        let stampEntries = layerOrder.filter { if case .stamp = $0 { return true } else { return false } }
                                        drawingLayers = []
                                        layerOrder = stampEntries
                                        hiddenLayerIds = hiddenLayerIds.intersection(Set(placedStamps.map { $0.id }))
                                        userSelectedLayerId = nil
                                        lastStrokeWasEraser = false
                                        chapterBreaks = []
                                        targetContentDurationSeconds = 20
                                    }
                                }
                                if !placedStamps.isEmpty {
                                    Button("Clear Stamps", role: .destructive) {
                                        pushUndoSnapshot()
                                        placedStamps = []
                                        stampUndoStack = []; stampRedoStack = []
                                        // Remove stamp entries from layerOrder, keep drawing layers
                                        layerOrder = layerOrder.filter {
                                            if case .stamp = $0 { return false }
                                            return true
                                        }
                                        // Remove stamp IDs from hidden set
                                        hiddenLayerIds = hiddenLayerIds.intersection(Set(drawingLayers.map { $0.id }))
                                        selectedStampId = nil; showStampMagicMenu = false
                                    }
                                }
                                Button("Cancel", role: .cancel) {}
                            }

                            // Layers panel toggle
                            Button {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    showLayersPanel.toggle()
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(showLayersPanel ? Color.yellow : Color(UIColor.secondarySystemBackground))
                                        .frame(width: 38, height: 38)
                                        .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 1))
                                    Image(systemName: "square.3.layers.3d")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundColor(showLayersPanel ? .black : .primary)
                                }
                            }

                        }
                        .padding(.horizontal, 16)
                        // Centers the row when it's narrower than the screen (iPad, plenty of
                        // room — Eddie's ask) while leaving iPhone's scrolling completely
                        // unaffected: minWidth only ever grows the row, never shrinks it, so
                        // once real content outgrows the screen (iPhone) it just scrolls same
                        // as before. Deliberately not device-conditional — this one line works
                        // correctly on both without needing to branch/duplicate the button row.
                        .frame(minWidth: UIScreen.main.bounds.width, alignment: .center)
                        }
                        .padding(.bottom, 10)
                    }
                    .padding(.top, 10)
                    // Eddie: "have selecting any controls invisibly switch to edit mode?" —
                    // a single tap anywhere in this toolbar (color row, eraser, stamp/text
                    // buttons, mic, thickness, undo/redo/clear, layers toggle) both stops
                    // playback AND lets whatever control was actually tapped fire its own
                    // normal action, in the same touch. .simultaneousGesture (not .gesture) is
                    // what makes that possible — it recognizes alongside each Button's own tap
                    // rather than intercepting/replacing it, so nothing about how any of these
                    // buttons already work needed to change. stopPlaybackForToolInteraction()
                    // itself no-ops when playback isn't running, so this is harmless during
                    // ordinary editing too. Pairs with blockGestures gaining showBeatPlayback
                    // above (windowPinchView) — without that, the window-level gesture
                    // recognizers were very likely swallowing these taps before they ever got
                    // here in the first place.
                    .simultaneousGesture(TapGesture().onEnded { stopPlaybackForToolInteraction() })
                }

                // Layers side panel
                layersPanelView

                // Legacy import banner
                if showLegacyImportBanner {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle")
                            Text("Original layers aren't available — opened as background image")
                                .font(.system(size: 13, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { withAnimation { showLegacyImportBanner = false } } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.orange.opacity(0.92))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        Spacer()
                    }
                    .zIndex(5)
                    .allowsHitTesting(true)
                }

                // Dimming overlay when result card is showing
                if showResultCard || isGeneratingCaption {
                    Color.black.opacity(0.4)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }

                // "WHAT IF?" dimming + suggestion cards — experimental, independent of the
                // result-card flow above. See handleWhatIf() and CLAUDE.md.
                if showWhatIfCards {
                    Color.black.opacity(0.4)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { showWhatIfCards = false }

                    VStack(spacing: 16) {
                        Text("WHAT IF…")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .opacity(0.8)

                        if isLoadingWhatIf {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.3)
                                .padding(.vertical, 24)
                        } else if whatIfSuggestions.isEmpty {
                            Text("Couldn't come up with anything — try again?")
                                .font(.system(size: 15))
                                .foregroundColor(.white.opacity(0.8))
                                .multilineTextAlignment(.center)
                                .padding(.vertical, 24)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(whatIfSuggestions, id: \.self) { idea in
                                    Button {
                                        selectedWhatIfIdea = idea
                                        showWhatIfCards = false
                                    } label: {
                                        Text(idea)
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundColor(.primary)
                                            .multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 14)
                                            .padding(.horizontal, 16)
                                            .background(Color(uiColor: .secondarySystemBackground))
                                            .clipShape(RoundedRectangle(cornerRadius: 14))
                                    }
                                }
                            }
                        }

                        HStack(spacing: 24) {
                            Button("AGAIN") { handleWhatIf() }
                                .disabled(isLoadingWhatIf)
                            Button("CANCEL") { showWhatIfCards = false }
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.top, 4)
                    }
                    .padding(20)
                    .frame(maxWidth: 340)
                    .transition(.scale.combined(with: .opacity))
                }

                // Selected "WHAT IF?" idea pill — stays visible while the user keeps
                // drawing toward it. Tap to dismiss. Purely a reminder; nothing reads
                // this value back (no auto-generation), matching the v0.1 scope.
                if let idea = selectedWhatIfIdea, !showWhatIfCards {
                    VStack {
                        Button {
                            selectedWhatIfIdea = nil
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "lightbulb.fill")
                                    .font(.system(size: 12))
                                Text(idea)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .opacity(0.6)
                            }
                            .foregroundColor(.primary)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 14)
                            .background(.thinMaterial)
                            .clipShape(Capsule())
                        }
                        .padding(.top, 6)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(true)
                }

                // Generating spinner overlay
                if isGeneratingCaption {
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.5)
                            .tint(.white)
                        Text("Processing...")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white)
                    }
                }

                // Result card
                if showResultCard {
                    VStack {
                        Spacer()
                        VStack(spacing: 20) {
                            // Caption row
                            HStack(alignment: .center, spacing: 10) {
                                if isEditingCaption {
                                    TextField(aiFailed ? "Add a caption..." : resultCaption, text: $resultCaption)
                                        .font(.system(size: 18, weight: .semibold))
                                        .multilineTextAlignment(.center)
                                        .focused($captionFocused)
                                        .onAppear {
                                            if aiFailed {
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                                    captionFocused = true
                                                }
                                            }
                                        }
                                } else {
                                    Text(resultCaption.isEmpty ? "Untitled" : resultCaption)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(.primary)
                                        .multilineTextAlignment(.center)
                                }
                                Button(action: {
                                    isEditingCaption = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                        captionFocused = true
                                    }
                                }) {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 14))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 24)

                            // Save options — always-saved note (not a toggle, just a fact,
                            // like browser history) plus two independent, freely-combinable
                            // toggles, plus one Save button that commits whichever combination
                            // is selected. Replaces the old three mutually-exclusive buttons
                            // (Post to Community / Keep Private / Submit to Today's Challenge),
                            // which couldn't express "post publicly AND submit to today's
                            // challenge" at the same time.
                            VStack(spacing: 16) {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13))
                                    Text("Always saved to your gallery")
                                        .font(.system(size: 13))
                                }
                                .foregroundColor(.secondary)

                                VStack(spacing: 10) {
                                    Toggle(isOn: $wantsPublicPost) {
                                        HStack(spacing: 10) {
                                            Image(systemName: "globe")
                                            Text("Post to Community")
                                        }
                                        .font(.system(size: 16, weight: .medium))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color(.systemGray6))
                                    .cornerRadius(14)

                                    // Only offered when there's an actual today's challenge left
                                    // to enter — hidden once signed out or already submitted
                                    // today. Closes the gap where drawing a brand-new doodle via
                                    // "Open Canvas" had no direct path into the Daily Doodle;
                                    // previously you had to save it, then go back through
                                    // DailyPostPickerSheet to pick it from the gallery.
                                    if auth.isSignedIn && daily.myEntryToday == nil {
                                        Toggle(isOn: $wantsDailySubmit) {
                                            HStack(spacing: 10) {
                                                Image(systemName: "star.fill")
                                                Text("Submit to Today's Challenge")
                                            }
                                            .font(.system(size: 16, weight: .medium))
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                        .background(Color(.systemGray6))
                                        .cornerRadius(14)
                                    }
                                }

                                Button(action: { saveResult() }) {
                                    HStack {
                                        if isSaving {
                                            ProgressView().tint(.white)
                                        } else {
                                            Image(systemName: "checkmark")
                                        }
                                        Text(isSaving ? "Saving..." : "Save")
                                    }
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(Color.purple)
                                    .cornerRadius(14)
                                }
                                .disabled(isSaving)
                            }
                            .padding(.horizontal, 24)
                            .padding(.bottom, 32)
                        }
                        .background(Color(.systemBackground))
                        .cornerRadius(24)
                        .shadow(color: .black.opacity(0.15), radius: 20, x: 0, y: -4)
                        .padding(.horizontal, 0)
                    }
                    .transition(.move(edge: .bottom))
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: showResultCard)
                }
                // Thickness picker — last in ZStack so it renders above everything
                if showThicknessPicker {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { showThicknessPicker = false }
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            ThicknessPanel(lineWidth: $lineWidth, storageKey: isEraser ? "lastEraserWidth" : "lastLineWidth", onSelect: { showThicknessPicker = false })
                                .frame(width: 160)
                            Spacer()
                        }
                        .padding(.bottom, 175)
                    }
                }
            }
            // Shows today's subject instead of the generic title when this session
            // was opened via TodayTab's "Open Canvas" — dailySubmitIntent is set
            // true only in that path (see ContentView's .todaySwitchToNew handler).
            .navigationTitle(dailySubmitIntent ? daily.todaySubject : "New Doodle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        if showResultCard {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                                showResultCard = false
                            }
                        } else {
                            // Save unfinished work so it can be resumed next session
                            let hasContent = !drawingLayers.isEmpty || !placedStamps.isEmpty || canvasBackgroundImage != nil
                            if hasContent, let data = saveSkadoodleData() {
                                try? data.write(to: FileManager.currentSkadoodleURL)
                            } else {
                                // Canvas is empty — delete any stale auto-save so it won't
                                // be offered for resume (e.g. user deleted the only stamp).
                                try? FileManager.default.removeItem(at: FileManager.currentSkadoodleURL)
                            }
                            isPresented = false
                        }
                    }
                    .disabled(isGeneratingCaption)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !isGeneratingCaption && !showResultCard {
                        // Plain single-tap Button. A double-tap variant was tried here
                        // (chained .onTapGesture(count:2)/(count:1) on a plain Image) but
                        // never actually fired on device — stacked SwiftUI tap-count
                        // gestures are unreliable inside a navigation-bar toolbar item.
                        // The "extract all as stamps" shortcut now lives as a 3-finger
                        // tap on the canvas instead (see WindowPinchView.onThreeFingerTap),
                        // which sidesteps the whole disambiguation problem since it's a
                        // distinct touch count from every other canvas gesture.
                        Button {
                            isStampMode.toggle()
                            if isStampMode {
                                // Entering stamp mode — deselect any active stamp to start clean
                                selectedStampId = nil
                                showStampMagicMenu = false
                            }
                        } label: {
                            Image(systemName: isStampMode ? "hand.point.up.left.fill" : "pencil.and.scribble")
                                .foregroundStyle(isStampMode ? Color.accentColor : .primary)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    // Experimental "WHAT IF?" entry point — see handleWhatIf().
                    if !isGeneratingCaption && !showResultCard {
                        Button {
                            handleWhatIf()
                        } label: {
                            Image(systemName: "lightbulb.fill")
                                .foregroundStyle(.yellow)
                        }
                        .disabled(allLinesEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if isGeneratingCaption {
                        ProgressView().scaleEffect(0.8)
                    } else if !showResultCard {
                        Button("Done") { handleDone() }
                            .disabled(allLinesEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil)
                            .fontWeight(.bold)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isGeneratingCaption)
            .animation(.easeInOut(duration: 0.2), value: showResultCard)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showWhatIfCards)
            .animation(.easeInOut(duration: 0.2), value: selectedWhatIfIdea)
            .sheet(isPresented: $showSignInForPost) {
                SignInView(onComplete: {
                    saveResult()
                }, showCancel: true)
            }
            .alert("Something Went Wrong", isPresented: $showActionErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionErrorMessage ?? "Unknown error")
            }
        }
        .interactiveDismissDisabled(true)
        // Auto-save when app goes to background
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            let hasContent = !drawingLayers.isEmpty || !placedStamps.isEmpty || canvasBackgroundImage != nil
            guard hasContent else { return }
            if let data = saveSkadoodleData() {
                try? data.write(to: FileManager.currentSkadoodleURL)
            }
        }
        // Load entry for re-edit, or offer to restore last auto-saved session
        .onAppear {
            // Defensive — TodayTab normally fetches this first, but a canvas
            // session can in principle start before that ever ran this app
            // launch. Cheap/no-op if already cached for today (see
            // DailyManager.fetchTodaySubject()).
            daily.fetchTodaySubject()
            if let entry = entryToEdit {
                if entry.hasSkadoodleFile, let data = try? Data(contentsOf: entry.skadoodleURL) {
                    // Full layer restore — v2.2+ doodle
                    restoreSkadoodleData(data)
                } else {
                    // Legacy doodle — load flat image as canvas background
                    if let img = UIImage(contentsOfFile: entry.imageURL.path) {
                        canvasBackgroundImage = img
                    }
                    showLegacyImportBanner = true
                }
            } else {
                let url = FileManager.currentSkadoodleURL
                let isEmpty = drawingLayers.isEmpty && placedStamps.isEmpty && canvasBackgroundImage == nil
                if isEmpty && FileManager.default.fileExists(atPath: url.path) {
                    showRestoreAlert = true
                }
            }
        }
        .alert("Resume Last Doodle?", isPresented: $showRestoreAlert) {
            Button("Resume") {
                if let data = try? Data(contentsOf: FileManager.currentSkadoodleURL) {
                    restoreSkadoodleData(data)
                }
            }
            Button("Discard", role: .cancel) {
                try? FileManager.default.removeItem(at: FileManager.currentSkadoodleURL)
            }
        } message: {
            Text("You have an unfinished doodle from your last session.")
        }
        // Real device bug, from Eddie's own log: two independently-incrementing session
        // counters running at once (e.g. "session #61...67" interleaved with "session
        // #80...85", a constant ~19 apart, both stuck in an endless silence-timeout restart
        // loop, mic picking up nothing real). Root cause: voiceCommands.stop() previously
        // only ran from the mic button's own tap — if the mic was left ON and this DrawScreen
        // went away without the user explicitly tapping it off first (navigating to another
        // doodle, going back to a list, etc.), the OLD instance's VoiceCommandManager kept
        // running in the background indefinitely, still holding the mic/AVAudioEngine. A NEW
        // DrawScreen (its own fresh voiceCommands @StateObject) turning ITS mic on then had
        // two real engines fighting over the same physical microphone/audio session — both
        // getting immediate "No speech detected" from the contention, forever. stop() is safe
        // to call unconditionally (VoiceCommandManager.stop() is a no-op if already stopped).
        .onDisappear {
            voiceCommands.stop()
            liveFaceCanvas.stop()
        }
    }
}

// MARK: - Stamp Pinch View
// Pass-through view that only intercepts multi-touch (pinch), lets single touch fall through to SwiftUI
class PassThroughView: UIView {}

// MARK: - Window Level Pinch
// Attaches UIPinchGestureRecognizer to the window, bypassing hitTest completely
struct WindowPinchView: UIViewRepresentable {
    @Binding var placedStamps: [PlacedStamp]
    @Binding var stampResizeStartSize: CGFloat
    @Binding var stampResizeTargetId: UUID?
    @Binding var stampRotatingId: UUID?
    var canvasOrigin: CGPoint
    var canvasSize: CGSize
    var selectedStamp: String
    var onLongPress: (CGPoint) -> Void
    @Binding var isLongPressing: Bool
    var showLayersPanel: Bool = false
    var suppressCanvasTap: Bool = false
    var isStampMode: Bool = false          // hand tool — longpress delay collapses to near-zero
    var layerOrder: [LayerEntry] = []
    var selectedStampId: UUID? = nil
    var onLongPressStamp: ((UUID) -> Void)? = nil
    var onStampDragEnd: ((UUID) -> Void)? = nil   // called after long-press drag ends; re-shows menu
    var onStampPanBegan: (() -> Void)? = nil       // instant-drag: push undo on first move
    var onStampPanMove: ((UUID, CGPoint) -> Void)? = nil  // instant-drag: update stamp position
    var onStampPanEnded: (() -> Void)? = nil       // instant-drag: fires on lift, for palette-restore
    var onStampTap: ((UUID) -> Void)? = nil
    var onCanvasTap: (() -> Void)? = nil
    var onBeforeStampChange: (() -> Void)? = nil
    var onBackgroundPanBegan: (() -> Void)? = nil
    var onBackgroundPan: ((CGSize) -> Void)? = nil
    var onBackgroundDoubleTap: (() -> Void)? = nil
    var onThreeFingerTap: (() -> Void)? = nil   // 3-finger tap anywhere on canvas — Extract All as Stamps shortcut
    var blockGestures: Bool = false     // true when any sheet/picker is open over the canvas
    var blockCanvasTap: Bool = false    // true when precision tweak panel is open; suppresses onCanvasTap without blocking pinch/rotation

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async {
            if let window = view.window {
                let pinch = UIPinchGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handlePinch(_:))
                )
                pinch.delegate = context.coordinator
                window.addGestureRecognizer(pinch)
                context.coordinator.pinchRecognizer = pinch

                let pan = UIPanGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleBackgroundPan(_:))
                )
                pan.minimumNumberOfTouches = 2
                pan.maximumNumberOfTouches = 2
                pan.delegate = context.coordinator
                pan.cancelsTouchesInView = false
                window.addGestureRecognizer(pan)
                context.coordinator.backgroundPanRecognizer = pan

                let rotation = UIRotationGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleRotation(_:))
                )
                rotation.delegate = context.coordinator
                window.addGestureRecognizer(rotation)
                context.coordinator.rotationRecognizer = rotation

                let longPress = UILongPressGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleLongPress(_:))
                )
                longPress.minimumPressDuration = 0.4
                longPress.allowableMovement = 30
                longPress.cancelsTouchesInView = false
                longPress.delegate = context.coordinator
                window.addGestureRecognizer(longPress)
                context.coordinator.longPressRecognizer = longPress

                // 1-finger stamp pan — fires on first movement (no hold required).
                // gestureRecognizerShouldBegin returns false unless over a stamp,
                // so empty-canvas touches fall through to the drawing canvas normally.
                let stampPan = UIPanGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleStampPan(_:))
                )
                stampPan.minimumNumberOfTouches = 1
                stampPan.maximumNumberOfTouches = 1
                stampPan.cancelsTouchesInView = false
                stampPan.delegate = context.coordinator
                window.addGestureRecognizer(stampPan)
                context.coordinator.stampPanRecognizer = stampPan

                let doubleTap = UITapGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleWindowDoubleTap(_:))
                )
                doubleTap.numberOfTapsRequired = 2
                doubleTap.cancelsTouchesInView = false
                doubleTap.delegate = context.coordinator
                window.addGestureRecognizer(doubleTap)
                context.coordinator.doubleTapRecognizer = doubleTap

                let tap = UITapGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleWindowTap(_:))
                )
                tap.numberOfTapsRequired = 1
                tap.cancelsTouchesInView = false
                tap.delegate = context.coordinator
                tap.require(toFail: doubleTap)
                window.addGestureRecognizer(tap)
                context.coordinator.tapRecognizer = tap

                // 3-finger tap anywhere on canvas — Extract All as Stamps shortcut.
                // Distinct touch count from every other recognizer here (1-finger draw/
                // tap/stamp-pan, 2-finger pinch/pan/rotate), so no require(toFail:) or
                // simultaneous-recognition juggling is needed to disambiguate it — UIKit
                // already won't recognize this until a 3rd finger is down.
                let threeFingerTap = UITapGestureRecognizer(
                    target: context.coordinator,
                    action: #selector(Coordinator.handleThreeFingerTap(_:))
                )
                threeFingerTap.numberOfTouchesRequired = 3
                threeFingerTap.cancelsTouchesInView = false
                threeFingerTap.delegate = context.coordinator
                window.addGestureRecognizer(threeFingerTap)
                context.coordinator.threeFingerTapRecognizer = threeFingerTap
            }
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        // In stamp/hand mode, collapse longpress delay so stamps drag immediately.
        // Stamp mode: 0.3s — long enough for the instant pan to fire first on a drag,
        // short enough to feel responsive for deliberate LP select+drag.
        context.coordinator.longPressRecognizer?.minimumPressDuration = isStampMode ? 0.3 : 0.4
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        if let window = uiView.window ?? UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first {
            if let pinch = coordinator.pinchRecognizer {
                window.removeGestureRecognizer(pinch)
            }
            if let rotation = coordinator.rotationRecognizer {
                window.removeGestureRecognizer(rotation)
            }
            if let longPress = coordinator.longPressRecognizer {
                window.removeGestureRecognizer(longPress)
            }
            if let bgPan = coordinator.backgroundPanRecognizer {
                window.removeGestureRecognizer(bgPan)
            }
            if let stampPan = coordinator.stampPanRecognizer {
                window.removeGestureRecognizer(stampPan)
            }
            if let tap = coordinator.tapRecognizer {
                window.removeGestureRecognizer(tap)
            }
            if let doubleTap = coordinator.doubleTapRecognizer {
                window.removeGestureRecognizer(doubleTap)
            }
        }
    }

    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: WindowPinchView
        var pinchRecognizer: UIPinchGestureRecognizer?
        var rotationRecognizer: UIRotationGestureRecognizer?
        var longPressRecognizer: UILongPressGestureRecognizer?
        var tapRecognizer: UITapGestureRecognizer?
        var doubleTapRecognizer: UITapGestureRecognizer?
        var threeFingerTapRecognizer: UITapGestureRecognizer?
        var backgroundPanRecognizer: UIPanGestureRecognizer?
        var stampPanRecognizer: UIPanGestureRecognizer?
        private var lastPanTranslation: CGPoint = .zero
        // Instant stamp-pan state (no hold required, no selection)
        var stampPanStampId: UUID? = nil
        var stampPanStartLoc: CGPoint? = nil
        var stampPanStartPos: CGPoint? = nil
        var startCentroid: CGPoint = .zero
        var startPosition: CGPoint = .zero
        var startSize: CGFloat = 0
        var startWidth: CGFloat = 0
        var startHeight: CGFloat = 0
        var targetId: UUID? = nil
        var startRotation: Double = 0
        var longPressStampId: UUID? = nil
        var longPressStartLocation: CGPoint? = nil
        var longPressDragStartPos: CGPoint? = nil
        var longPressDragStarted: Bool = false

        init(_ parent: WindowPinchView) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { return true }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === stampPanRecognizer else { return true }
            guard parent.isStampMode else { return false }
            guard !parent.blockGestures else { return false }
            let windowPt = gestureRecognizer.location(in: nil)
            let canvasX = windowPt.x - parent.canvasOrigin.x
            let canvasY = windowPt.y - parent.canvasOrigin.y
            guard canvasX >= 0 && canvasY >= 0 &&
                  canvasX <= parent.canvasSize.width &&
                  canvasY <= parent.canvasSize.height else {
                return false
            }
            let loc = CGPoint(x: canvasX, y: canvasY)
            let hit = topmostStampHit(at: loc, layerOrder: parent.layerOrder, stamps: parent.placedStamps)
            // Block instant pan only on the stamp that already has the magic menu open —
            // prevents palette drag from accidentally dragging its own stamp underneath.
            // Other stamps can still be instant-dragged even while one is selected.
            if let selectedId = parent.selectedStampId, hit?.id == selectedId {
                return false
            }
            return hit != nil
        }

        // Pencil touches go straight to DrawingCanvas — never intercepted at window level.
        // Window-level recognizers (pinch, rotation, pan, long press) are finger-only.
        // Exception: stampPanRecognizer. In stamp mode there's nothing for the pencil to
        // draw (drawingEnabled is already false there), so a pencil touch on an unselected
        // stamp should instant-drag it exactly like a finger does instead of doing nothing
        // until the stamp is selected first. gestureRecognizerShouldBegin still independently
        // gates this on parent.isStampMode + an actual stamp hit, so pencil drawing in draw
        // mode is completely unaffected — this only ever lets the recognizer through when it
        // was already going to be a no-op for anything else.
        // For the tap recognizer: also reject taps that land on interactive UIKit/SwiftUI
        // elements (picker cells, buttons, scroll views) so they never reach handleWindowTap.
        // This prevents picker taps from deselecting a just-placed stamp — no SwiftUI state
        // or render-cycle timing involved; shouldReceive fires before the gesture begins.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.type == .pencil || touch.type == .stylus {
                guard gestureRecognizer === stampPanRecognizer else { return false }
            }
            // Block all window-level gestures when a sheet or picker is open over the canvas.
            if parent.blockGestures { return false }
            var view: UIView? = touch.view
            while let v = view {
                // UICollectionView / UITableView are the concrete backing views for SwiftUI List.
                // Block ALL gesture recognizers (tap, pinch, rotation, pan) when a touch
                // lands inside one — this covers the layers panel for multi-finger gestures.
                if v is UICollectionView || v is UITableView { return false }
                // Button / Control checks only needed for the tap recognizer.
                if gestureRecognizer === tapRecognizer {
                    let name = String(describing: type(of: v))
                    if name.contains("Button") || name.contains("Control") { return false }
                }
                view = v.superview
            }
            return true
        }

        @objc func handleBackgroundPan(_ g: UIPanGestureRecognizer) {
            // Only pan background if no stamp is being resized
            guard parent.stampResizeTargetId == nil else { return }
            switch g.state {
            case .began:
                lastPanTranslation = g.translation(in: g.view)
                parent.onBackgroundPanBegan?()
            case .changed:
                let t = g.translation(in: g.view)
                let delta = CGSize(width: t.x - lastPanTranslation.x, height: t.y - lastPanTranslation.y)
                parent.onBackgroundPan?(delta)
                lastPanTranslation = t
            default: break
            }
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began:
                let c = centroid(g)
                // Always use alpha-aware hit testing — even for the selected stamp.
                // This prevents transparent padding around a stamp from being targetable.
                var touchPoints: [CGPoint] = []
                for i in 0..<g.numberOfTouches {
                    let wp = g.location(ofTouch: i, in: nil)
                    touchPoints.append(CGPoint(x: wp.x - parent.canvasOrigin.x, y: wp.y - parent.canvasOrigin.y))
                }
                var votes: [UUID: Int] = [:]
                for pt in touchPoints {
                    if let winner = topmostStampHit(at: pt, layerOrder: parent.layerOrder, stamps: parent.placedStamps) {
                        votes[winner.id, default: 0] += 1
                    }
                }
                let targetId2 = votes.max(by: { $0.value < $1.value })?.key
                let target = parent.placedStamps.first(where: { $0.id == targetId2 })
                if let stamp = target {
                    cancelAllStampPans()
                    targetId = stamp.id
                    startSize = stamp.size
                    startWidth = stamp.stampWidth
                    startHeight = stamp.stampHeight
                    startCentroid = c
                    startPosition = stamp.position
                    parent.stampResizeStartSize = stamp.size
                    parent.stampResizeTargetId = stamp.id
                    g.scale = 1.0
                }
            case .changed:
                guard g.numberOfTouches >= 2, let id = targetId,
                      let idx = parent.placedStamps.firstIndex(where: { $0.id == id }) else { return }
                let current = centroid(g)
                // Pinch controls size and position via centroid.
                // Safe now that UIPanGestureRecognizer is 1-finger only — no conflict.
                parent.placedStamps[idx].size = max(startSize * g.scale, 20)
                if startWidth > 0 {
                    parent.placedStamps[idx].stampWidth = max(startWidth * g.scale, 40)
                    parent.placedStamps[idx].stampHeight = max(startHeight * g.scale, 20)
                }
                parent.placedStamps[idx].position = CGPoint(
                    x: startPosition.x + (current.x - startCentroid.x),
                    y: startPosition.y + (current.y - startCentroid.y)
                )
            case .ended, .cancelled:
                if let window = g.view {
                    func findStampViews(_ view: UIView) -> [StampItemUIView] {
                        var found = view.subviews.compactMap { $0 as? StampItemUIView }
                        for sub in view.subviews { found += findStampViews(sub) }
                        return found
                    }
                    for sv in findStampViews(window) {
                        sv.recentlyPinched = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            sv.recentlyPinched = false
                        }
                    }
                }
                targetId = nil
                parent.stampResizeStartSize = 0
                parent.stampResizeTargetId = nil
            default: break
            }
        }

        @objc func handleRotation(_ g: UIRotationGestureRecognizer) {
            switch g.state {
            case .began:
                let c = rotationCentroid(g)
                // Always use alpha-aware hit testing (same as pinch).
                var touchPoints: [CGPoint] = []
                for i in 0..<g.numberOfTouches {
                    let wp = g.location(ofTouch: i, in: nil)
                    touchPoints.append(CGPoint(x: wp.x - parent.canvasOrigin.x, y: wp.y - parent.canvasOrigin.y))
                }
                var votes: [UUID: Int] = [:]
                for pt in touchPoints {
                    if let winner = topmostStampHit(at: pt, layerOrder: parent.layerOrder, stamps: parent.placedStamps) {
                        votes[winner.id, default: 0] += 1
                    }
                }
                let targetId2 = votes.max(by: { $0.value < $1.value })?.key
                let target = parent.placedStamps.first(where: { $0.id == targetId2 })
                if let stamp = target {
                    cancelAllStampPans()
                    targetId = stamp.id
                    startRotation = stamp.rotation
                    startPosition = stamp.position
                    startCentroid = c
                    parent.stampRotatingId = stamp.id
                    g.rotation = 0
                }
            case .changed:
                guard let id = targetId,
                      let idx = parent.placedStamps.firstIndex(where: { $0.id == id }) else { return }
                parent.placedStamps[idx].rotation = startRotation + Double(g.rotation) * 180 / .pi
            case .ended, .cancelled:
                if let id = targetId, let _ = parent.placedStamps.first(where: { $0.id == id }) {
                }
                parent.stampRotatingId = nil
                targetId = nil
            default: break
            }
        }

        // Instant stamp drag — no hold required, no selection change.
        // gestureRecognizerShouldBegin already confirmed we're over a stamp in stamp mode.
        @objc func handleStampPan(_ g: UIPanGestureRecognizer) {
            guard parent.isStampMode else { return }
            let windowPt = g.location(in: nil)
            let loc = CGPoint(x: windowPt.x - parent.canvasOrigin.x, y: windowPt.y - parent.canvasOrigin.y)

            switch g.state {
            case .began:
                // If LP snuck in before movement was detected, clear all LP state now.
                // Pan owns the touch for position; LP is only for deliberate select+drag.
                if longPressStampId != nil {
                    longPressStampId = nil
                    longPressStartLocation = nil
                    longPressDragStartPos = nil
                    longPressDragStarted = false
                    parent.isLongPressing = false
                }
                let hit = topmostStampHit(at: loc, layerOrder: parent.layerOrder, stamps: parent.placedStamps)
                guard let stamp = hit else { return }
                // If LP set selectedStampId on this stamp before pan took over, clear it —
                // instant drag should leave stamps unselected.
                if parent.selectedStampId == stamp.id {
                    parent.onCanvasTap?()   // deselects + cleans up menu state
                }
                stampPanStampId = stamp.id
                stampPanStartLoc = loc
                stampPanStartPos = stamp.position
                parent.onStampPanBegan?()   // push undo snapshot
            case .changed:
                guard let stampId = stampPanStampId,
                      let startLoc = stampPanStartLoc,
                      let startPos = stampPanStartPos else { return }
                let newPos = CGPoint(
                    x: startPos.x + (loc.x - startLoc.x),
                    y: startPos.y + (loc.y - startLoc.y)
                )
                parent.onStampPanMove?(stampId, newPos)
            case .ended, .cancelled, .failed:
                stampPanStampId = nil
                stampPanStartLoc = nil
                stampPanStartPos = nil
                parent.onStampPanEnded?()
            default: break
            }
        }

        @objc func handleWindowDoubleTap(_ g: UITapGestureRecognizer) {
            guard !parent.showLayersPanel else { return }
            let windowPt = g.location(in: nil)
            let canvasX = windowPt.x - parent.canvasOrigin.x
            let canvasY = windowPt.y - parent.canvasOrigin.y
            guard canvasX >= 0 && canvasY >= 0 &&
                  canvasX <= parent.canvasSize.width &&
                  canvasY <= parent.canvasSize.height else { return }
            let loc = CGPoint(x: canvasX, y: canvasY)
            // Only fire on background — never when a stamp is under the tap
            guard topmostStampHit(at: loc, layerOrder: parent.layerOrder, stamps: parent.placedStamps) == nil else { return }
            parent.onBackgroundDoubleTap?()
        }

        @objc func handleThreeFingerTap(_ g: UITapGestureRecognizer) {
            guard !parent.showLayersPanel else { return }
            let windowPt = g.location(in: nil)
            let canvasX = windowPt.x - parent.canvasOrigin.x
            let canvasY = windowPt.y - parent.canvasOrigin.y
            guard canvasX >= 0 && canvasY >= 0 &&
                  canvasX <= parent.canvasSize.width &&
                  canvasY <= parent.canvasSize.height else { return }
            parent.onThreeFingerTap?()
        }

        @objc func handleWindowTap(_ g: UITapGestureRecognizer) {
            guard !parent.showLayersPanel else { return }
            let windowPt = g.location(in: nil)
            let canvasX = windowPt.x - parent.canvasOrigin.x
            let canvasY = windowPt.y - parent.canvasOrigin.y
            guard canvasX >= 0 && canvasY >= 0 &&
                  canvasX <= parent.canvasSize.width &&
                  canvasY <= parent.canvasSize.height else { return }
            let loc = CGPoint(x: canvasX, y: canvasY)
            if let hit = topmostStampHit(at: loc, layerOrder: parent.layerOrder, stamps: parent.placedStamps) {
                parent.onStampTap?(hit.id)
            } else {
                guard !parent.suppressCanvasTap else { return }
                guard !parent.blockCanvasTap else { return }
                parent.onCanvasTap?()
            }
        }

        @objc func handleLongPress(_ g: UILongPressGestureRecognizer) {
            // Always clean up on end/cancel regardless of touch location.
            // Only call onCanvasTap if a stamp drag was actually in progress —
            // prevents long-pressing UI elements (e.g. TweakRepeatButton) from
            // dismissing the magic menu when the press is released.
            if g.state == .ended || g.state == .cancelled {
                let draggedStampId = longPressStampId
                parent.isLongPressing = false
                longPressStampId = nil
                longPressStartLocation = nil
                longPressDragStartPos = nil
                longPressDragStarted = false
                // Re-show the magic strip for the stamp that was dragged (don't deselect).
                if let stampId = draggedStampId { parent.onStampDragEnd?(stampId) }
                return
            }

            let windowPt = g.location(in: nil)
            let canvasX = windowPt.x - parent.canvasOrigin.x
            let canvasY = windowPt.y - parent.canvasOrigin.y
            let loc = CGPoint(x: canvasX, y: canvasY)

            guard canvasX >= 0 && canvasY >= 0 &&
                  canvasX <= parent.canvasSize.width &&
                  canvasY <= parent.canvasSize.height else { return }

            switch g.state {
            case .began:
                // Don't start a stamp drag when the precision tweak panel is open —
                // holding a TweakRepeatButton would otherwise trigger a 0.4s long-press
                // that hits onLongPressStamp → showStampMagicMenu = false, closing the panel.
                guard !parent.blockCanvasTap else { return }
                // Instant stamp pan already owns this touch — don't show snug rect.
                guard stampPanStampId == nil else { return }
                let hit = topmostStampHit(at: loc, layerOrder: parent.layerOrder, stamps: parent.placedStamps)
                guard let hitStamp = hit else { return }
                // Block LP only when touching the stamp that already has the magic menu open —
                // prevents palette drag from dragging its own stamp underneath.
                // LP on any OTHER stamp (to drag it) is allowed even while one is selected.
                guard hitStamp.id != parent.selectedStampId else { return }
                parent.isLongPressing = true
                longPressStampId = hitStamp.id
                longPressStartLocation = loc
                longPressDragStartPos = hitStamp.position
                longPressDragStarted = false
                parent.onLongPressStamp?(hitStamp.id)

            case .changed:
                guard let id = longPressStampId,
                      let idx = parent.placedStamps.firstIndex(where: { $0.id == id }),
                      let startLoc = longPressStartLocation,
                      let startPos = longPressDragStartPos else { return }
                if !longPressDragStarted {
                    longPressDragStarted = true
                    parent.onBeforeStampChange?()
                }
                parent.placedStamps[idx].position = CGPoint(
                    x: startPos.x + loc.x - startLoc.x,
                    y: startPos.y + loc.y - startLoc.y
                )

            default: break
            }
        }

        /// Cancels all active pan gestures on StampItemUIViews so they don't
        /// fight with a window-level pinch/rotation.
        func cancelAllStampPans() {
            guard let window = pinchRecognizer?.view else { return }
            func findStampViews(_ view: UIView) -> [StampItemUIView] {
                var found = view.subviews.compactMap { $0 as? StampItemUIView }
                for sub in view.subviews { found += findStampViews(sub) }
                return found
            }
            for sv in findStampViews(window) {
                for gr in sv.gestureRecognizers ?? [] {
                    if let pan = gr as? UIPanGestureRecognizer {
                        pan.isEnabled = false
                        pan.isEnabled = true   // disable+enable cancels an in-flight gesture
                    }
                }
            }
        }

        /// Returns true if canvasPt lands on an opaque pixel of stamp,
        /// falling back to bounding box if no image is available.
        func stampHit(stamp: PlacedStamp, canvasPt: CGPoint) -> Bool {
            stampHitTest(stamp: stamp, canvasPt: canvasPt)
        }

        func rotationCentroid(_ g: UIRotationGestureRecognizer) -> CGPoint {
            guard g.numberOfTouches >= 2 else { return .zero }
            let p0 = g.location(ofTouch: 0, in: nil)
            let p1 = g.location(ofTouch: 1, in: nil)
            let inWindow = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
            return CGPoint(x: inWindow.x - parent.canvasOrigin.x, y: inWindow.y - parent.canvasOrigin.y)
        }

        func centroid(_ g: UIPinchGestureRecognizer) -> CGPoint {
            let inWindow: CGPoint
            if g.numberOfTouches >= 2 {
                let p0 = g.location(ofTouch: 0, in: nil)
                let p1 = g.location(ofTouch: 1, in: nil)
                inWindow = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
            } else if g.numberOfTouches == 1 {
                inWindow = g.location(ofTouch: 0, in: nil)
            } else {
                return .zero
            }
            return CGPoint(x: inWindow.x - parent.canvasOrigin.x, y: inWindow.y - parent.canvasOrigin.y)
        }
    }
}

// Synchronous flag readable by both .updating and .onEnded without going through
// SwiftUI state (which requires async dispatch and causes race conditions)
// UIView that overrides hitTest to skip transparent pixels on stamps.
// Wraps the stamps ZStack so touches on transparent areas fall through
// to the stamp below — something SwiftUI gesture system can't do.

private final class StampDragState {
    var isOpaque: Bool = true
    var startLocation: CGPoint? = nil
}

// MARK: - Stamp Item View
struct StampItemView: View {
    @Binding var stamp: PlacedStamp
    @Binding var selectedStampId: UUID?
    @Binding var showStampMagicMenu: Bool
    @Binding var stampResizeStartSize: CGFloat
    @Binding var stampResizeTargetId: UUID?
    var onBeforeChange: (() -> Void)? = nil
    @Binding var placedStamps: [PlacedStamp]
    let canvasSize: CGSize
    @Binding var draggingStampId: UUID?

    // @GestureState updates the view on every frame during drag — the SwiftUI way
    @GestureState private var dragOffset: CGSize = .zero
    private let dragState = StampDragState()
    @State private var emojiImage: UIImage? = nil
    @State private var lastTapTime: TimeInterval = 0
    @State private var lastTouchWasOpaque: Bool = true

    var isSelected: Bool { selectedStampId == stamp.id }

    // Render the emoji to a UIImage at the stamp's current size for alpha testing
    func hitTestImage() -> UIImage? {
        if let customId = stamp.customImageId,
           let customStamp = CustomStampManager.shared.stamps.first(where: { $0.id == customId }) {
            return customStamp.image
        }
        return emojiImage
    }

    func renderEmojiImage(size: CGFloat) -> UIImage {
        let s = CGSize(width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: s)
        return renderer.image { _ in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size * 0.85)
            ]
            let str = stamp.emoji as NSString
            let strSize = str.size(withAttributes: attrs)
            let origin = CGPoint(x: (size - strSize.width) / 2, y: (size - strSize.height) / 2)
            str.draw(at: origin, withAttributes: attrs)
        }
    }

    @ViewBuilder
    var stampContent: some View {
        if let customId = stamp.customImageId,
           let customStamp = CustomStampManager.shared.stamps.first(where: { $0.id == customId }),
           let img = customStamp.image {
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
        } else if let text = stamp.stampText {
            Text(text)
                .font(textStampSwiftUIFont(fontId: stamp.fontName, fontStyle: stamp.fontStyle, size: stamp.size * 0.55))
                .foregroundColor(stamp.textColor)
                .multilineTextAlignment(stamp.textAlignment == "left" ? .leading : stamp.textAlignment == "right" ? .trailing : .center)
                .lineLimit(nil)
                .minimumScaleFactor(0.3)
                .frame(width: stamp.size, height: stamp.size)
                .background(stamp.textBgColor == .clear ? Color.clear : stamp.textBgColor)
                .cornerRadius(stamp.textBgColor == .clear ? 0 : 8)
                .shadow(color: stamp.shadowEnabled ? stamp.shadowColor : .clear,
                        radius: stamp.shadowBlur,
                        x: stamp.shadowOffsetX,
                        y: stamp.shadowOffsetY)
        } else {
            Text(stamp.emoji)
                .font(.system(size: stamp.size))
        }
    }

    func textStampSwiftUIFont(fontId: String?, fontStyle: String, size: CGFloat) -> Font {
        let isBold   = fontStyle == "bold"   || fontStyle == "bolditalic"
        let isItalic = fontStyle == "italic" || fontStyle == "bolditalic"

        func apply(_ base: Font) -> Font {
            var f = base
            if isBold   { f = f.bold() }
            if isItalic { f = f.italic() }
            return f
        }

        switch fontId {
        case "system":      return apply(.system(size: size))
        case "rounded":     return apply(.system(size: size, weight: .regular, design: .rounded))
        case "serif":       return apply(.custom("Georgia", size: size))
        case "mono":        return apply(.system(size: size, design: .monospaced))
        case "handwriting": return apply(.custom("SnellRoundhand", size: size))
        case "futura":      return apply(.custom("Futura-Medium", size: size))
        case "typewriter":  return apply(.custom("AmericanTypewriter", size: size))
        case "avenir":      return apply(.custom("Avenir-Book", size: size))
        case "chalkboard":  return apply(.custom("ChalkboardSE-Regular", size: size))
        case "didot":       return apply(.custom("Didot", size: size))
        case "marker":      return apply(.custom("MarkerFelt-Thin", size: size))
        case "gillsans":    return apply(.custom("GillSans", size: size))
        default:            return apply(.system(size: size))
        }
    }

    func isOpaqueAt(_ canvasPt: CGPoint, in image: UIImage) -> Bool {
        let dx = canvasPt.x - stamp.position.x
        let dy = canvasPt.y - stamp.position.y
        let angle = -stamp.rotation * .pi / 180
        let ux = dx * cos(angle) - dy * sin(angle)
        let uy = dx * sin(angle) + dy * cos(angle)
        let lx = ux + stamp.size / 2
        let ly = uy + stamp.size / 2
        guard let cgImage = image.cgImage else { return true }
        let imgPixelW = CGFloat(cgImage.width)
        let imgPixelH = CGFloat(cgImage.height)
        let px = Int(lx / stamp.size * imgPixelW)
        let pyUI = Int(ly / stamp.size * imgPixelH)
        let pyCG = Int(imgPixelH) - pyUI - 1
        guard px >= 0, pyCG >= 0, px < Int(imgPixelW), pyCG < Int(imgPixelH) else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1,
                                   bitsPerComponent: 8, bytesPerRow: 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return true }
        ctx.draw(cgImage, in: CGRect(x: -CGFloat(px), y: -CGFloat(pyCG), width: imgPixelW, height: imgPixelH))
        return pixel[3] > 25
    }

    var body: some View {
        // Single unified gesture handles tap, double-tap, and drag.
        // minimumDistance: 8 so pencil/finger drawing passes through untouched.
        // startLocation captured in updating so onEnded has it for alpha check.
        let dragGesture = DragGesture(minimumDistance: 8, coordinateSpace: .named("stampCanvas"))
            .updating($dragOffset) { val, state, _ in
                if let img = hitTestImage() {
                    let opaque = isOpaqueAt(val.startLocation, in: img)
                    dragState.isOpaque = opaque
                    if dragState.startLocation == nil {
                        DispatchQueue.main.async {
                            dragState.startLocation = val.startLocation
                            self.lastTouchWasOpaque = opaque
                        }
                    }
                    guard opaque else { return }
                } else {
                    dragState.isOpaque = true
                }
                state = val.translation
                if draggingStampId == nil {
                    DispatchQueue.main.async { draggingStampId = stamp.id }
                }
            }
            .onEnded { val in
                draggingStampId = nil
                dragState.startLocation = nil
                guard dragState.isOpaque else {
                    dragState.isOpaque = true
                    return
                }
                let vx = val.predictedEndTranslation.width - val.translation.width
                let vy = val.predictedEndTranslation.height - val.translation.height
                let speed = hypot(vx, vy)
                let stampId = stamp.id
                if speed > 200 {
                    if let idx = placedStamps.firstIndex(where: { $0.id == stampId }) {
                        if abs(vx) > abs(vy) {
                            placedStamps[idx].flipX.toggle()
                        } else {
                            placedStamps[idx].flipY.toggle()
                        }
                    }
                } else {
                    if let idx = placedStamps.firstIndex(where: { $0.id == stampId }) {
                        placedStamps[idx].position = CGPoint(
                            x: placedStamps[idx].position.x + val.translation.width,
                            y: placedStamps[idx].position.y + val.translation.height
                        )
                    }
                }
            }

        ZStack {
            stampContent
                .scaleEffect(x: stamp.flipX ? -1 : 1, y: stamp.flipY ? -1 : 1)
                .rotationEffect(.degrees(stamp.rotation))
                .frame(width: stamp.displayWidth, height: stamp.displayHeight)
                .contentShape(Rectangle())
                .gesture(dragGesture)
                .gesture(TapGesture(count: 2).onEnded {
                    guard lastTouchWasOpaque else { return }
                    onBeforeChange?()
                    placedStamps.removeAll { $0.id == stamp.id }
                    selectedStampId = nil
                    showStampMagicMenu = false
                })
                .simultaneousGesture(TapGesture(count: 1).onEnded {
                    let now = Date().timeIntervalSinceReferenceDate
                    let isDouble = (now - lastTapTime) < 0.35
                    lastTapTime = now
                    if isDouble { return }
                    guard lastTouchWasOpaque else {
                        selectedStampId = nil
                        showStampMagicMenu = false
                        return
                    }
                    selectedStampId = stamp.id
                    showStampMagicMenu = true
                    bringToFront()
                })
                .onAppear {
                    if stamp.customImageId == nil {
                        emojiImage = renderEmojiImage(size: stamp.size)
                    }
                }
                .position(CGPoint(
                    x: stamp.position.x + dragOffset.width,
                    y: stamp.position.y + dragOffset.height
                ))
            if isSelected && showStampMagicMenu {
                stampContent
                    .scaleEffect(x: stamp.flipX ? -1 : 1, y: stamp.flipY ? -1 : 1)
                    .rotationEffect(.degrees(stamp.rotation))
                    .frame(width: stamp.displayWidth, height: stamp.displayHeight)
                    .colorMultiply(Color(red: 0.45, green: 0.85, blue: 1.0))
                    .opacity(0.55)
                    .allowsHitTesting(false)
                    .position(CGPoint(
                        x: stamp.position.x + dragOffset.width,
                        y: stamp.position.y + dragOffset.height
                    ))
            }
        }
    }

    func bringToFront() {
        guard let idx = placedStamps.firstIndex(where: { $0.id == stamp.id }),
              idx != placedStamps.count - 1 else { return }
        let s = placedStamps.remove(at: idx)
        placedStamps.append(s)
    }
}


// MARK: - Detail / Swipe View
// Single consolidated view for viewing doodles.
// Pass a list of entries (full gallery or just one day) and a starting index.
// Swipe left/right to navigate within that list.

