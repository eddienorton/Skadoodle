//
//  StampTools.swift
//  snoodle
//

import SwiftUI
import PhotosUI
import Foundation
import FirebaseFirestore
import FirebaseStorage
import Combine

// Wraps images for .sheet(item:) so presentation and data arrive atomically
struct SegmentationItem: Identifiable {
    let id = UUID()
    let images: [UIImage]
}

// Wraps already-processed segmentation objects for sheet(item:) — skips re-processing
struct PreProcessedSegmentation: Identifiable {
    let id = UUID()
    let objects: [SegmentedObject]
}

struct SubmitButton: View {
    let entry: SnoodleEntry
    @EnvironmentObject var store: SnoodleStore
    @ObservedObject private var auth = SnoodleAuthManager.shared
    @State private var showSignIn = false
    @State private var isSubmitting = false
    @State private var showError = false
    @State private var submitErrorMessage = ""

    var isSubmitted: Bool { entry.isSubmitted }

    var body: some View {
        Button(action: handleSubmit) {
            if isSubmitting {
                ProgressView().tint(.white)
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: isSubmitted ? "checkmark.circle.fill" : "globe")
                    .font(.system(size: 22))
                    .foregroundColor(isSubmitted ? .green : .white.opacity(0.6))
            }
        }
        .disabled(isSubmitting || isSubmitted)
        .sheet(isPresented: $showSignIn) {
            SignInView(onComplete: { handleSubmit() }, showCancel: true)
        }
        .alert("Submission Failed", isPresented: $showError) {
            Button("OK") {}
        } message: {
            Text(submitErrorMessage.isEmpty
                 ? "Could not submit to the community. Please try again."
                 : submitErrorMessage)
        }
    }

    func handleSubmit() {
        guard auth.isSignedIn else {
            showSignIn = true
            return
        }
        isSubmitting = true
        WorldGalleryManager.shared.submit(entry: entry) { docId, error in
            DispatchQueue.main.async {
                self.isSubmitting = false
                if let error = error {
                    print("🔴 Submit error: \(error)")
                    self.submitErrorMessage = error.localizedDescription
                    self.showError = true
                } else {
                    var updated = entry
                    updated.isSubmitted = true
                    updated.worldGalleryId = docId
                    store.save(updated)
                }
            }
        }
    }
}

// MARK: - Helper: Identifiable Int for fullScreenCover

struct IdentifiableInt: Identifiable, Equatable {
    var id: Int { value }
    let value: Int
}

// MARK: - Stamp Tool

struct PlacedStamp: Identifiable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var emoji: String
    var position: CGPoint
    var size: CGFloat
    var rotation: Double = 0
    var opacity: Double = 1.0
    var flipX: Bool = false
    var flipY: Bool = false
    var flipStep: Int = 0
    var customImageId: UUID? = nil  // if set, render from CustomStampManager instead of emoji
    var inlineImage: UIImage? = nil  // extracted subject — held in memory, not saved to library
    var stampText: String? = nil    // if set, render as text stamp
    var fontName: String? = nil     // font for text stamp
    var fontStyle: String = "regular"    // "regular", "bold", "italic", "bolditalic"
    var textAlignment: String = "center" // "left", "center", "right"
    var textColor: Color = .black   // color for text stamp
    var textBgColor: Color = .clear // background color for text stamp

    // Shadow settings for text stamps
    var shadowEnabled: Bool = false
    var shadowColor: Color = .black
    var shadowBlur: Double = 4.0
    var shadowOffsetX: Double = 2.0
    var shadowOffsetY: Double = 2.0

    var isTextStamp: Bool { stampText != nil }

    // For text stamps: natural content dimensions (honors line breaks, content-sized).
    // Zero means square (stamp.size x stamp.size) — used by all non-text stamps.
    var stampWidth: CGFloat = 0
    var stampHeight: CGFloat = 0

    // Effective display dimensions
    var displayWidth: CGFloat { stampWidth > 0 ? stampWidth : size }
    var displayHeight: CGFloat { stampHeight > 0 ? stampHeight : size }

    // Cached snug-rect ratios relative to `size`.
    // snugWidthRatio  = tightPixelW / max(imgW, imgH)
    // snugHeightRatio = tightPixelH / max(imgW, imgH)
    // Both are 0 until the background alpha-scan completes.
    var snugWidthRatio: CGFloat = 0
    var snugHeightRatio: CGFloat = 0

    // Text-stamp padding constants (must match rendering in StampCanvas / export).
    static let hPadding: CGFloat = 10
    static let vPadding: CGFloat = 5

    /// Tight bounding rect in canvas points at the stamp's current size.
    /// • Text stamps:   stampW/H minus padding (constant, no scan needed)
    /// • Custom/doodle: cached alpha-scan result; falls back to aspect-fit until scan done
    /// • Emoji:         square (emoji glyphs fill their frame)
    var snugSize: CGSize {
        // Text stamp: snug = content area inside the padding border
        if isTextStamp, stampWidth > 0, stampHeight > 0 {
            return CGSize(
                width:  max(1, stampWidth  - PlacedStamp.hPadding * 2),
                height: max(1, stampHeight - PlacedStamp.vPadding * 2)
            )
        }
        // Custom / doodle stamp with completed alpha scan
        if snugWidthRatio > 0 {
            return CGSize(width: snugWidthRatio * size, height: snugHeightRatio * size)
        }
        // Fallback: aspect-fit from image dimensions (available immediately)
        let img: UIImage? = inlineImage
            ?? customImageId.flatMap { id in
                CustomStampManager.shared.stamps.first(where: { $0.id == id })?.image
            }
        if let img, img.size.width > 0, img.size.height > 0 {
            let scale = min(size / img.size.width, size / img.size.height)
            return CGSize(width: img.size.width * scale, height: img.size.height * scale)
        }
        return CGSize(width: size, height: size)
    }

    /// Scans alpha channel of `image` and returns (widthRatio, heightRatio) suitable
    /// for storing in snugWidthRatio / snugHeightRatio.  Runs on any thread.
    static func computeSnugRatios(from image: UIImage) -> (CGFloat, CGFloat)? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))

        var minX = w, maxX = 0, minY = h, maxY = 0
        let threshold: UInt8 = 8   // ignore near-transparent fringe pixels
        for y in 0 ..< h {
            for x in 0 ..< w {
                if pixels[(y * w + x) * 4 + 3] > threshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let maxDim = CGFloat(max(w, h))
        return (CGFloat(maxX - minX + 1) / maxDim,
                CGFloat(maxY - minY + 1) / maxDim)
    }

    mutating func cycleFlip() {
        flipStep = (flipStep + 1) % 4
        rotation = Double(flipStep) * 90.0
    }
}

// Available fonts for text stamps
struct TextStampFont: Identifiable {
    let id: String  // font name or descriptor
    let label: String
    let font: UIFont

    static let all: [TextStampFont] = [
        TextStampFont(id: "system",      label: "Default",      font: .systemFont(ofSize: 48, weight: .regular)),
        TextStampFont(id: "rounded",     label: "Rounded",      font: {
            let desc = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.rounded)!
            return UIFont(descriptor: desc, size: 48)
        }()),
        TextStampFont(id: "serif",       label: "Serif",        font: .init(name: "Georgia", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "mono",        label: "Mono",         font: .monospacedSystemFont(ofSize: 48, weight: .regular)),
        TextStampFont(id: "handwriting", label: "Script",       font: .init(name: "SnellRoundhand", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "futura",      label: "Futura",       font: .init(name: "Futura-Medium", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "typewriter",  label: "Typewriter",   font: .init(name: "AmericanTypewriter", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "avenir",      label: "Avenir",       font: .init(name: "Avenir-Book", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "chalkboard",  label: "Chalkboard",   font: .init(name: "ChalkboardSE-Regular", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "didot",       label: "Didot",        font: .init(name: "Didot", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "marker",      label: "Marker",       font: .init(name: "MarkerFelt-Thin", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "gillsans",    label: "Gill Sans",    font: .init(name: "GillSans", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "zapfino",     label: "Zapfino",      font: .init(name: "Zapfino", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "chalkduster", label: "Chalkduster",  font: .init(name: "Chalkduster", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "bradleyhand", label: "Bradley Hand", font: .init(name: "BradleyHandITCTT-Bold", size: 48) ?? .systemFont(ofSize: 48)),
        TextStampFont(id: "papyrus",     label: "Papyrus",      font: .init(name: "Papyrus", size: 48) ?? .systemFont(ofSize: 48)),
    ]

    static func font(forId id: String?, style: String = "regular") -> UIFont {
        let base = all.first(where: { $0.id == id })?.font ?? all[0].font
        var traits: UIFontDescriptor.SymbolicTraits = []
        if style == "bold" || style == "bolditalic" { traits.insert(.traitBold) }
        if style == "italic" || style == "bolditalic" { traits.insert(.traitItalic) }
        guard !traits.isEmpty,
              let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }
}

let stampEmojis: [String] = [
    // ⭐️ Magic & sparkle
    "⭐️","🌟","💫","✨","🔥","💥","🌠","🎇","🎆","🪄","☄️","🌀","🔆",
    // 😀 Faces & expressions
    "😀","😄","😂","🤣","😎","🤩","😍","🥳","😱","🤔","😏","🥹","😭",
    "🤯","😜","🤪","😇","🤠","🥺","😤","🤡","👻","💀","🎃","🤖","👾",
    "🫡","🙄","😅","😬","🤗","🫠","🥴","😒","😑","🤫","🫢","😶","🤥",
    "😌","😔","😪","😮","😯","😲","🥱","😴","🤤","😋","😛","😝","😞",
    // 👁️ Body parts
    "👁️","👀","👂","👃","👄","🦷","🫀","🧠","🦴","🦶","🦵","🫁",
    // 👍 Hands & gestures
    "👍","👎","👏","🙌","✌️","🤞","🤙","👋","🫶","🫰","🤘","🖖","💪",
    // ❤️ Hearts & love
    "❤️","🧡","💛","💚","💙","💜","🖤","🤍","🩷","🩵","💝","💖","💗",
    "💓","💞","💕","💌","🥰","😘","🌹","💍","❤️‍🔥",
    // 🐶 Animals — land
    "🐑","🐏","🐐","🦙","🐄","🐎","🐖","🐓","🦃","🐇","🦔",
    "🐶","🐱","🐭","🐹","🐰","🦊","🐻","🐼","🐨","🐯","🦁","🐮","🐷",
    "🐸","🐵","🦝","🦨","🦡","🦫","🦦","🦥","🦔","🐺","🦌","🦘","🐗",
    // 🐧 Animals — birds & sea
    "🐧","🦋","🦄","🐝","🦩","🦚","🦜","🦢","🦅","🦆","🦉","🦇","🐦",
    "🐙","🐬","🐳","🦭","🦈","🐡","🐠","🐟","🦐","🦞","🦀","🐊","🐢",
    // 🌈 Nature & weather
    "🌈","🌊","🌸","🌺","🌻","🌼","🌷","🍀","🌴","🌵","🍁","🍂","🍃",
    "⚡️","🌙","☀️","❄️","⛄️","🌤️","🌧️","🌨️","🌪️","🏔️","🌋","🏝️","🌅",
    // 🍕 Food & treats
    "🍕","🍔","🌮","🌯","🍜","🍣","🍩","🍦","🎂","🍰","🧁","🍭","🍬",
    "🍫","🍓","🍉","🍇","🍑","🥝","🍋","🍊","🍎","🥑","🧃","🍺","🧋",
    // 🎈 Celebration & fun
    "🎈","🎉","🎊","🎁","🏆","🥇","🎯","🎪","🎠","🎡","🎢","🃏","🎲",
    // 🚀 Travel & transport
    "🚀","🛸","✈️","🚂","🚗","🏎️","🚁","⛵️","🚢","🛵","🚲","🛹","🛼",
    // ⚽️ Sports & activities
    "⚽️","🏀","🏈","⚾️","🎾","🏐","🎱","🏓","⛷️","🏄","🧗","🤸","🎿",
    // 🎸 Music & art
    "🎸","🎵","🎶","🎨","🎭","🎬","🎤","🎧","🥁","🎹","🎺","🎻","🪗",
    // 👣 Feet & tracks
    "👣","🐾","👠","👡","👟","👞","🥾","🧦",
    // 🌿 Plants & nature
    "🌿","🍄","🌾","🌱","🌲","🌳","🪨","🪵","🍃","🪸","🌊","🪷","🫧",
    "🪺","🪹","🍂","🌬️","🌫️","🌦️","🌈","🌻","🌼","🌸","🏵️","💐",
    // 🏠 Places & buildings
    "🏠","🏡","🏰","🏯","🗼","🗽","⛩️","🕌","🕍","⛪️","🏟️","🏬","🏦",
    "🏨","🏩","🏪","🎠","🎡","🎢","💒","🏛️","🗺️","🧭","🏕️","🌃","🌆",
    // 🎩 Clothing & fashion
    "🎩","👒","🪖","⛑️","👑","💎","👗","👘","🥻","🩱","👙","🩲","🩳",
    "👔","👕","👖","🧣","🧤","🧢","👜","👛","💼","🎒","🧳","☂️","👓","🕶️",
    // 🔨 Tools & objects
    "🔨","⚒️","🪛","🔧","🪚","⚙️","🔩","🪤","🧲","💡","🔦","🕯️","🪔",
    "📱","💻","⌨️","🖥️","🖨️","📷","📸","📹","🎥","📡","🔭","🔬","🧪",
    "📚","📖","✏️","🖊️","📝","📌","📎","✂️","🗑️","🪣","🧹","🪠","🔑","🗝️",
    // 🐉 Fantasy & mythical
    "🐉","🐲","🦄","🧚","🧜","🧝","🧙","🧛","🧟","🧞","🧕","🪄","👹",
    "👺","👻","💀","☠️","👽","👾","🤖","🛸","🌌","⚗️","🔮","🪬","🧿",
    // ♈️ Zodiac & symbols
    "♈️","♉️","♊️","♋️","♌️","♍️","♎️","♏️","♐️","♑️","♒️","♓️",
    "☯️","☮️","✡️","☪️","✝️","🕉️","☸️","🔯","🪯","⚜️","🔱","♾️","⚛️",
    // 🕯️ Spooky & dark
    "🕯️","🪦","💀","☠️","🕸️","🕷️","🦇","🌑","🌒","🌓","🌔","🌕","🌖",
    "🌗","🌘","🔮","🪄","🧿","👁️","🗝️","⚰️","🪬","🌙","😱","👹","👺",
    // 🧁 More food & drink
    "🥐","🥖","🥨","🧀","🥚","🍳","🥞","🧇","🥓","🌭","🥪","🥙","🧆",
    "🍱","🍛","🍲","🥘","🫕","🍝","🥗","🫙","🧂","🫖","☕️","🍵","🧉",
    "🥂","🍾","🍷","🍸","🍹","🍻","🥃","🧊","🫗",
    // 👶 People & ages
    "👶","🧒","👦","👧","🧑","👱","👨","👩","🧓","👴","👵","🧔","👼",
    "🙇","💁","🙅","🙆","🤷","🤦","💆","💇","🚶","🧍","🧎","🏃","💃","🕺",
    // 🏳️ Flags
    "🏳️","🏴","🚩","🏁","🏳️‍🌈","🏳️‍⚧️","🇺🇸","🇬🇧","🇫🇷","🇩🇪","🇯🇵","🇧🇷",
    "🇮🇳","🇨🇳","🇰🇷","🇮🇹","🇪🇸","🇦🇺","🇨🇦","🇲🇽","🇷🇺","🇦🇷","🇿🇦","🇳🇬",
    // 💎 Objects & misc
    "💎","💰","🔮","🗝️","🧲","🪬","🧿","📸","🔭","🧬","🪐","🌍","🗺️"
]

// Returns first emoji for a given category marker by scanning stampEmojis array
// Since we cant inspect comments at runtime, we map category markers to their first known emoji
let categoryFirstEmoji: [String: String] = [
    "// ⭐️ Magic":     "⭐️",
    "// 😀 Faces":     "😀",
    "// 👁️ Body":      "👁️",
    "// 👍 Hands":     "👍",
    "// ❤️ Hearts":    "❤️",
    "// 🐶 Animals":   "🐑",
    "// 🐧 Animals":   "🐧",
    "// 🌈 Nature":    "🌈",
    "// 🍕 Food":      "🍕",
    "// 🎈 Celebration": "🎈",
    "// 🚀 Travel":    "🚀",
    "// ⚽️ Sports":   "⚽️",
    "// 🎸 Music":     "🎸",
    "// 👣 Feet":      "👣",
    "// 🌿 Plants":    "🌿",
    "// 🏠 Places":    "🏠",
    "// 🎩 Clothing":  "🎩",
    "// 🔨 Tools":     "🔨",
    "// 🐉 Fantasy":   "🐉",
    "// ♈️ Zodiac":   "♈️",
    "// 🕯️ Spooky":  "🕯️",
    "// 🧁 More food": "🥐",
    "// 👶 People":    "👶",
    "// 🏳️ Flags":   "🏳️",
    "// 💎 Objects":   "💎",
]

func emojisForCategory(_ marker: String) -> [String] {
    guard let first = categoryFirstEmoji[marker] else { return [] }
    return [first]
}

// Category nav data
let stampCategories: [(icon: String, label: String, marker: String)] = [
    ("⭐️", "Magic",      "// ⭐️ Magic"),
    ("😀", "Faces",      "// 😀 Faces"),
    ("👁️", "Body",       "// 👁️ Body"),
    ("👍", "Hands",      "// 👍 Hands"),
    ("❤️", "Hearts",     "// ❤️ Hearts"),
    ("🐶", "Animals",    "// 🐶 Animals"),
    ("🐧", "Birds/Sea",  "// 🐧 Animals"),
    ("🌈", "Nature",     "// 🌈 Nature"),
    ("🍕", "Food",       "// 🍕 Food"),
    ("🎈", "Party",      "// 🎈 Celebration"),
    ("🚀", "Travel",     "// 🚀 Travel"),
    ("⚽️", "Sports",    "// ⚽️ Sports"),
    ("🎸", "Music",      "// 🎸 Music"),
    ("👣", "Feet",       "// 👣 Feet"),
    ("🌿", "Plants",     "// 🌿 Plants"),
    ("🏠", "Places",     "// 🏠 Places"),
    ("🎩", "Fashion",    "// 🎩 Clothing"),
    ("🔨", "Tools",      "// 🔨 Tools"),
    ("🐉", "Fantasy",    "// 🐉 Fantasy"),
    ("♈️", "Zodiac",    "// ♈️ Zodiac"),
    ("🕯️", "Spooky",   "// 🕯️ Spooky"),
    ("🧁", "More Food",  "// 🧁 More food"),
    ("👶", "People",     "// 👶 People"),
    ("🏳️", "Flags",    "// 🏳️ Flags"),
    ("💎", "Objects",    "// 💎 Objects"),
]

struct StampToolButton: View {
    @Binding var selectedStamp: String
    @Binding var placedStamps: [PlacedStamp]
    @Binding var stampUndoStack: [[PlacedStamp]]
    @Binding var selectedCustomStampId: String
    @Binding var isCustomStampMode: Bool
    let canvasSize: CGSize
    var allowDoodleCreation: Bool = true   // false inside DoodleStampCreatorView to prevent nesting
    /// Called every time a stamp is selected — fires even if the same stamp is tapped again.
    var onPlace: (() -> Void)? = nil
    /// Called when multiple full photos are imported at once — parent places them staggered.
    var onPlaceMultipleStamps: (([UUID]) -> Void)? = nil
    /// Called when multiple emojis are selected in multi-select mode.
    var onPlaceMultipleEmojis: (([String]) -> Void)? = nil
    var onDoubleTap: (() -> Void)? = nil
    @State private var showPicker = false
    /// Purely additive, opt-in hook for DrawScreen's voice command ("open stamps") to open
    /// this same picker programmatically — defaults to false so the OTHER call site
    /// (CustomStampViews.swift, DoodleStampCreatorView) needs no changes at all. A toggled
    /// Bool rather than a one-shot flag, so firing it twice in a row (e.g. close then reopen
    /// by voice) works even if showPicker was already true/false in between.
    var voiceOpenTrigger: Bool = false
    @AppStorage("stampPickerMultiSelect_0") private var multiSelectEmoji  = false
    @AppStorage("stampPickerMultiSelect_1") private var multiSelectPhotos = false
    @AppStorage("stampPickerMultiSelect_2") private var multiSelectDoodle = false
    @State private var multiSelectedEmojis: Set<String> = []
    @State private var multiSelectedCustomIds: Set<String> = []

    var isMultiSelectMode: Bool {
        get {
            switch pickerTab { case 0: return multiSelectEmoji; case 1: return multiSelectPhotos; default: return multiSelectDoodle }
        }
        nonmutating set {
            switch pickerTab { case 0: multiSelectEmoji = newValue; case 1: multiSelectPhotos = newValue; default: multiSelectDoodle = newValue }
        }
    }
    @State private var segmentationItem: SegmentationItem? = nil  // drives sheet(item:) atomically
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var pendingSource: Int = 0  // 1 = camera, 2 = library
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var isLoadingPhotos = false
    @AppStorage("stampPickerTab") private var pickerTab = 0  // 0 = emoji, 1 = photos, 2 = doodle
    @State private var catProxy: ScrollViewProxy? = nil
    @State private var showDoodleCreator = false
    @State private var pendingPhotos: [UIImage] = []   // held between picker and import-mode dialog
    @State private var showPhotoImportMode = false     // "Extract Objects" vs "Use Full Photo"

    @ObservedObject var customManager = CustomStampManager.shared

    var body: some View {
        Button {
            showPicker = true
        } label: {
            ZStack {
                Circle()
                    .fill(Color(UIColor.secondarySystemBackground))
                    .frame(width: 38, height: 38)
                    .overlay(Circle().stroke(Color.gray.opacity(0.3), lineWidth: 1))
                if isCustomStampMode, let customId = UUID(uuidString: selectedCustomStampId),
                   let stamp = customManager.stamps.first(where: { $0.id == customId }),
                   let img = stamp.image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Text(selectedStamp)
                        .font(.system(size: 18))
                        .minimumScaleFactor(0.5)
                        .frame(width: 30, height: 30)
                }
            }
        }
        .onChange(of: voiceOpenTrigger) { _, _ in showPicker = true }
        .sheet(isPresented: $showPicker, onDismiss: {
            if pendingSource == 1 { showCamera = true }
            else if pendingSource == 2 { showPhotoPicker = true }
            pendingSource = 0
        }) {
            VStack(spacing: 0) {
                // Drag handle
                Capsule()
                    .fill(Color(UIColor.systemGray4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                // Toggle
                Picker("", selection: $pickerTab) {
                    Text("😊 Emoji").tag(0)
                    Text("📷 Photos").tag(1)
                    Text("✏️ Doodle").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .onChange(of: pickerTab) { _, _ in
                    // Each tab keeps its own Select mode; just clear in-progress selections
                    multiSelectedEmojis = []
                    multiSelectedCustomIds = []
                }

                // Select / Done bar
                HStack(spacing: 10) {
                    if isMultiSelectMode && pickerTab != 0 && !multiSelectedCustomIds.isEmpty {
                        Button {
                            let toDelete = multiSelectedCustomIds
                            multiSelectedCustomIds = []
                            for idStr in toDelete {
                                if let stamp = customManager.stamps.first(where: { $0.id.uuidString == idStr }) {
                                    customManager.delete(stamp)
                                    if selectedCustomStampId == idStr {
                                        selectedCustomStampId = ""
                                        isCustomStampMode = false
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 15))
                                .foregroundColor(.red)
                                .padding(8)
                                .background(Color.red.opacity(0.1))
                                .cornerRadius(8)
                        }
                    }
                    Spacer()
                    if isMultiSelectMode {
                        let selCount = pickerTab == 0 ? multiSelectedEmojis.count : multiSelectedCustomIds.count
                        Button("Done\(selCount > 0 ? " (\(selCount))" : "")") {
                            handleMultiSelectDone()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(selCount > 0 ? Color.purple : Color.gray)
                        .cornerRadius(8)
                        .disabled(selCount == 0)
                    }
                    Button(isMultiSelectMode ? "Select" : "Select") {
                        if isMultiSelectMode {
                            isMultiSelectMode = false
                            multiSelectedEmojis = []
                            multiSelectedCustomIds = []
                        } else {
                            isMultiSelectMode = true
                        }
                    }
                    .font(.system(size: 14, weight: isMultiSelectMode ? .semibold : .regular))
                    .foregroundColor(isMultiSelectMode ? .purple : .purple)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(isMultiSelectMode ? Color.purple.opacity(0.15) : Color.clear)
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(isMultiSelectMode ? Color.purple.opacity(0.5) : Color.clear, lineWidth: 1))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 4)

                Divider()

                Group {
                if pickerTab == 0 {
                    // Emoji picker
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(stampCategories, id: \.label) { cat in
                                Button {
                                    let catEmojis = emojisForCategory(cat.marker)
                                    if let first = catEmojis.first {
                                        withAnimation { catProxy?.scrollTo(first, anchor: .top) }
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(cat.icon).font(.system(size: 24))
                                        Text(cat.label)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundColor(.secondary)
                                    }
                                    .frame(width: 58, height: 52)
                                    .background(Color(UIColor.secondarySystemBackground))
                                    .cornerRadius(8)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .padding(.leading, UIDevice.current.userInterfaceIdiom == .pad ? 14 : 6)
                    }
                    Divider().padding(.bottom, 8)
                    ScrollViewReader { proxy in
                        ScrollView {
                            let isIPad = UIDevice.current.userInterfaceIdiom == .pad
                            let stampCols = isIPad ? 10 : 6
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: stampCols), spacing: 6) {
                                ForEach(stampEmojis, id: \.self) { emoji in
                                    let isSelected = multiSelectedEmojis.contains(emoji)
                                    let isActive = !isCustomStampMode && selectedStamp == emoji
                                    Button {
                                        if isMultiSelectMode {
                                            if isSelected { multiSelectedEmojis.remove(emoji) }
                                            else { multiSelectedEmojis.insert(emoji) }
                                        } else {
                                            selectedStamp = emoji
                                            isCustomStampMode = false
                                            selectedCustomStampId = ""
                                            onPlace?()
                                            showPicker = false
                                        }
                                    } label: {
                                        ZStack(alignment: .topTrailing) {
                                            Text(emoji)
                                                .font(.system(size: 28))
                                                .frame(width: 44, height: 44)
                                                .background((isMultiSelectMode ? isSelected : isActive) ? Color.purple.opacity(0.15) : Color.gray.opacity(0.08))
                                                .cornerRadius(8)
                                                .overlay(RoundedRectangle(cornerRadius: 8)
                                                    .stroke((isMultiSelectMode ? isSelected : isActive) ? Color.purple : Color.clear, lineWidth: 2.5))
                                            if isMultiSelectMode && isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 14))
                                                    .foregroundColor(.purple)
                                                    .offset(x: 4, y: -4)
                                            }
                                        }
                                    }
                                    .id(emoji)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .onAppear { catProxy = proxy }
                        .onAppear {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                proxy.scrollTo(selectedStamp, anchor: .center)
                            }
                        }
                    }
                } else if pickerTab == 1 {
                    // Photo stamps
                    VStack(spacing: 0) {
                        if customManager.photoStamps.isEmpty {
                            Spacer()
                            VStack(spacing: 12) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 36))
                                    .foregroundColor(.secondary)
                                Text("No photo stamps yet")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("Grab objects from your photos")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                                addPhotoButton
                            }
                            Spacer()
                        } else {
                            ScrollView {
                                let cols = [GridItem(.adaptive(minimum: 70), spacing: 10)]
                                LazyVGrid(columns: cols, spacing: 10) {
                                    // Add button — Menu avoids confirmationDialog-in-sheet presentation conflict
                                    Menu {
                                        Button {
                                            pendingSource = 1
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showPicker = false }
                                        } label: { Label("Take Photo", systemImage: "camera") }
                                        Button {
                                            pendingSource = 2
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showPicker = false }
                                        } label: { Label("Choose from Library", systemImage: "photo.on.rectangle") }
                                    } label: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 10)
                                                .fill(Color.purple.opacity(0.08))
                                                .frame(width: 70, height: 70)
                                                .overlay(RoundedRectangle(cornerRadius: 10)
                                                    .stroke(Color.purple.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [4])))
                                            Image(systemName: "plus")
                                                .font(.system(size: 20))
                                                .foregroundColor(.purple)
                                        }
                                    }
                                    ForEach(customManager.photoStamps) { stamp in
                                        if let img = stamp.image {
                                            let isSelected = multiSelectedCustomIds.contains(stamp.id.uuidString)
                                            let isActive = isCustomStampMode && selectedCustomStampId == stamp.id.uuidString
                                            Button {
                                                if isMultiSelectMode {
                                                    if isSelected { multiSelectedCustomIds.remove(stamp.id.uuidString) }
                                                    else { multiSelectedCustomIds.insert(stamp.id.uuidString) }
                                                } else {
                                                    selectedCustomStampId = stamp.id.uuidString
                                                    isCustomStampMode = true
                                                    onPlace?()
                                                    showPicker = false
                                                }
                                            } label: {
                                                ZStack(alignment: .topTrailing) {
                                                    Image(uiImage: img)
                                                        .resizable()
                                                        .scaledToFit()
                                                        .frame(width: 70, height: 70)
                                                        .background(Color.gray.opacity(0.05))
                                                        .cornerRadius(10)
                                                        .overlay(RoundedRectangle(cornerRadius: 10)
                                                            .stroke((isMultiSelectMode ? isSelected : isActive) ? Color.purple : Color.gray.opacity(0.2),
                                                                    lineWidth: (isMultiSelectMode ? isSelected : isActive) ? 2.5 : 1))
                                                    if isMultiSelectMode && isSelected {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.system(size: 16))
                                                            .foregroundColor(.purple)
                                                            .offset(x: 4, y: -4)
                                                    }
                                                }
                                            }
                                            .contextMenu {
                                                Button(role: .destructive) {
                                                    customManager.delete(stamp)
                                                    if selectedCustomStampId == stamp.id.uuidString {
                                                        selectedCustomStampId = ""
                                                        isCustomStampMode = false
                                                    }
                                                } label: {
                                                    Label("Delete", systemImage: "trash")
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(12)
                            }
                        }
                    }
                } else if pickerTab == 2 {
                    // Doodle stamps
                    VStack(spacing: 0) {
                        if customManager.doodleStamps.isEmpty {
                            Spacer()
                            VStack(spacing: 12) {
                                Image(systemName: "pencil.and.scribble")
                                    .font(.system(size: 36))
                                    .foregroundColor(.secondary)
                                Text("No doodle stamps yet")
                                    .font(.system(size: 15, weight: .semibold))
                                if allowDoodleCreation {
                                    Text("Draw something and extract objects")
                                        .font(.system(size: 13))
                                        .foregroundColor(.secondary)
                                    Button {
                                        showPicker = false
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                            showDoodleCreator = true
                                        }
                                    } label: {
                                        Label("Draw a Stamp", systemImage: "plus")
                                            .font(.system(size: 15, weight: .semibold))
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 10)
                                            .background(Color.purple)
                                            .foregroundColor(.white)
                                            .cornerRadius(10)
                                    }
                                } else {
                                    Text("Create doodle stamps from the main canvas")
                                        .font(.system(size: 13))
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 24)
                                }
                            }
                            Spacer()
                        } else {
                            ScrollView {
                                let cols = [GridItem(.adaptive(minimum: 70), spacing: 10)]
                                LazyVGrid(columns: cols, spacing: 10) {
                                    if allowDoodleCreation {
                                    Button {
                                        showPicker = false
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                            showDoodleCreator = true
                                        }
                                    } label: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 10)
                                                .fill(Color.purple.opacity(0.08))
                                                .frame(width: 70, height: 70)
                                                .overlay(RoundedRectangle(cornerRadius: 10)
                                                    .stroke(Color.purple.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [4])))
                                            Image(systemName: "plus")
                                                .font(.system(size: 20))
                                                .foregroundColor(.purple)
                                        }
                                    }
                                    }
                                    ForEach(customManager.doodleStamps) { stamp in
                                        if let img = stamp.image {
                                            let isSelected = multiSelectedCustomIds.contains(stamp.id.uuidString)
                                            let isActive = isCustomStampMode && selectedCustomStampId == stamp.id.uuidString
                                            Button {
                                                if isMultiSelectMode {
                                                    if isSelected { multiSelectedCustomIds.remove(stamp.id.uuidString) }
                                                    else { multiSelectedCustomIds.insert(stamp.id.uuidString) }
                                                } else {
                                                    selectedCustomStampId = stamp.id.uuidString
                                                    isCustomStampMode = true
                                                    onPlace?()
                                                    showPicker = false
                                                }
                                            } label: {
                                                ZStack(alignment: .topTrailing) {
                                                    ZStack {
                                                        CheckerboardView()
                                                            .frame(width: 70, height: 70)
                                                            .cornerRadius(10)
                                                        Image(uiImage: img)
                                                            .resizable()
                                                            .scaledToFit()
                                                            .frame(width: 66, height: 66)
                                                    }
                                                    .cornerRadius(10)
                                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                                        .stroke((isMultiSelectMode ? isSelected : isActive) ? Color.purple : Color.gray.opacity(0.2),
                                                                lineWidth: (isMultiSelectMode ? isSelected : isActive) ? 2.5 : 1))
                                                    if isMultiSelectMode && isSelected {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.system(size: 16))
                                                            .foregroundColor(.purple)
                                                            .offset(x: 4, y: -4)
                                                    }
                                                }
                                            }
                                            .contextMenu {
                                                Button(role: .destructive) {
                                                    customManager.delete(stamp)
                                                    if selectedCustomStampId == stamp.id.uuidString {
                                                        selectedCustomStampId = ""
                                                        isCustomStampMode = false
                                                    }
                                                } label: {
                                                    Label("Delete", systemImage: "trash")
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(12)
                            }
                        }
                    }
                }
                } // end Group
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden) // we draw our own above
            // Loading overlay inside sheet so it fills the sheet, not the tiny button
            .overlay {
                if isLoadingPhotos {
                    ZStack {
                        Color.black.opacity(0.5)
                        VStack(spacing: 14) {
                            ProgressView()
                                .scaleEffect(1.5)
                                .tint(.white)
                            Text("Loading photos…")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.white)
                        }
                        .padding(28)
                        .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 18))
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView { image in
                print("📷 StampTools: onCapture fired — image=\(image != nil ? "YES" : "NIL")")
                showCamera = false
                if let img = image {
                    // Small delay lets the fullScreenCover binding fully unwind before
                    // the import-mode dialog appears.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        pendingPhotos = [img]
                        showPhotoImportMode = true
                    }
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItems, maxSelectionCount: 10, matching: .images)
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                await MainActor.run { isLoadingPhotos = true }
                // Load every item concurrently rather than one at a time — with the
                // sequential version, each stuck/iCloud-stalled photo ate its own 15s
                // timeout back-to-back (3 bad photos = 45+ seconds). Running them in
                // parallel bounds the whole batch to ~15s no matter how many are stuck,
                // since every timeout clock starts at the same moment. Index-tagged so
                // results can be reassembled in original selection order even though
                // tasks complete in whatever order they finish.
                let loaded: [UIImage] = await withTaskGroup(of: (Int, UIImage?).self) { group in
                    for (idx, item) in items.enumerated() {
                        group.addTask {
                            if let data = await Self.loadTransferableWithTimeout(item, seconds: 15),
                               let img = UIImage(data: data) {
                                return (idx, img)
                            }
                            return (idx, nil)
                        }
                    }
                    var byIndex: [Int: UIImage] = [:]
                    for await (idx, img) in group {
                        if let img { byIndex[idx] = img }
                    }
                    return items.indices.compactMap { byIndex[$0] }
                }
                await MainActor.run {
                    isLoadingPhotos = false
                    if !loaded.isEmpty {
                        pendingPhotos = loaded
                        showPhotoImportMode = true
                    }
                    selectedPhotoItems = []
                }
            }
        }
        .sheet(item: $segmentationItem) { item in
            ObjectSegmentationSheet(images: item.images) { cutouts in
                segmentationItem = nil
                var addedIds: [UUID] = []
                for cutout in cutouts {
                    if let stamp = customManager.addStamp(image: cutout, source: .photo) {
                        addedIds.append(stamp.id)
                    }
                }
                guard !addedIds.isEmpty else { return }
                selectedCustomStampId = addedIds.last!.uuidString
                isCustomStampMode = true
                showPicker = false
                if addedIds.count == 1 {
                    onPlace?()
                } else {
                    onPlaceMultipleStamps?(addedIds)
                }
            }
        }
        .fullScreenCover(isPresented: $showDoodleCreator) {
            DoodleStampCreatorView { stampAdded in
                showDoodleCreator = false
                if stampAdded, let newest = customManager.doodleStamps.first {
                    selectedCustomStampId = newest.id.uuidString
                    isCustomStampMode = true
                    onPlace?()
                }
            }
        }
        // Import-mode choice — centered alert (not action sheet) after photo selection.
        .alert("", isPresented: $showPhotoImportMode) {
            Button(pendingPhotos.count == 1 ? "Extract Objects from Photo" : "Extract Objects from Photos") {
                segmentationItem = SegmentationItem(images: pendingPhotos)
                pendingPhotos = []
            }
            Button(pendingPhotos.count == 1 ? "Use Full Photo" : "Use Full Photos") {
                var addedIds: [UUID] = []
                for img in pendingPhotos {
                    if let stamp = customManager.addStamp(image: img, source: .photo) {
                        addedIds.append(stamp.id)
                    }
                }
                pendingPhotos = []
                guard !addedIds.isEmpty else { return }
                showPicker = false
                if addedIds.count == 1 {
                    selectedCustomStampId = addedIds[0].uuidString
                    isCustomStampMode = true
                    onPlace?()
                } else {
                    selectedCustomStampId = addedIds.last!.uuidString
                    isCustomStampMode = true
                    onPlaceMultipleStamps?(addedIds)
                }
            }
            Button("Cancel", role: .cancel) {
                pendingPhotos = []
            }
        }
    }

    /// Races `item.loadTransferable(type: Data.self)` against a plain timer. Needed because
    /// that call has no built-in timeout — if the picked asset is iCloud-only and the
    /// download stalls (bad network, etc.), it can hang forever with no thrown error, which
    /// would otherwise leave a multi-photo import's "Loading photos…" spinner stuck
    /// permanently on just one bad photo out of the batch. Whichever finishes first wins;
    /// the loser is cancelled. A genuine load failure and a timeout both surface as nil here,
    /// which the caller already treats identically (skip this photo, move to the next).
    static func loadTransferableWithTimeout(_ item: PhotosPickerItem, seconds: Double) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                (try? await item.loadTransferable(type: Data.self)) ?? nil
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    func handleMultiSelectDone() {
        defer {
            // Leave isMultiSelectMode as-is — user stays in select mode for next open
            multiSelectedEmojis = []
            multiSelectedCustomIds = []
            showPicker = false
        }
        if pickerTab == 0 {
            let emojis = Array(multiSelectedEmojis)
            guard !emojis.isEmpty else { return }
            selectedStamp = emojis.last!
            isCustomStampMode = false
            selectedCustomStampId = ""
            if emojis.count == 1 { onPlace?() }
            else { onPlaceMultipleEmojis?(emojis) }
        } else {
            let ids = Array(multiSelectedCustomIds).compactMap { UUID(uuidString: $0) }
            guard !ids.isEmpty else { return }
            selectedCustomStampId = ids.last!.uuidString
            isCustomStampMode = true
            if ids.count == 1 { onPlace?() }
            else { onPlaceMultipleStamps?(ids) }
        }
    }

    var addPhotoButton: some View {
        Menu {
            Button {
                pendingSource = 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showPicker = false }
            } label: { Label("Take Photo", systemImage: "camera") }
            Button {
                pendingSource = 2
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showPicker = false }
            } label: { Label("Choose from Library", systemImage: "photo.on.rectangle") }
        } label: {
            HStack {
                Image(systemName: "plus.circle.fill")
                Text("Add from Photo Library")
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Color.purple)
            .cornerRadius(10)
        }
    }
}


func renderFontFor(stamp: PlacedStamp) -> Font {
    let s = stamp.size
    let isBold   = stamp.fontStyle == "bold"   || stamp.fontStyle == "bolditalic"
    let isItalic = stamp.fontStyle == "italic" || stamp.fontStyle == "bolditalic"
    func apply(_ base: Font) -> Font {
        var f = base
        if isBold   { f = f.bold() }
        if isItalic { f = f.italic() }
        return f
    }
    switch stamp.fontName ?? "system" {
    case "system":      return apply(.system(size: s))
    case "rounded":     return apply(.system(size: s, weight: .regular, design: .rounded))
    case "serif":       return apply(.custom("Georgia", size: s))
    case "mono":        return apply(.system(size: s, design: .monospaced))
    case "handwriting": return apply(.custom("SnellRoundhand", size: s))
    case "futura":      return apply(.custom("Futura-Medium", size: s))
    case "typewriter":  return apply(.custom("AmericanTypewriter", size: s))
    case "avenir":      return apply(.custom("Avenir-Book", size: s))
    case "chalkboard":  return apply(.custom("ChalkboardSE-Regular", size: s))
    case "didot":       return apply(.custom("Didot", size: s))
    case "marker":      return apply(.custom("MarkerFelt-Thin", size: s))
    case "gillsans":    return apply(.custom("GillSans", size: s))
    case "zapfino":     return apply(.custom("Zapfino", size: s))
    case "chalkduster": return apply(.custom("Chalkduster", size: s))
    case "bradleyhand": return apply(.custom("BradleyHandITCTT-Bold", size: s))
    case "papyrus":     return apply(.custom("Papyrus", size: s))
    default:            return apply(.system(size: s))
    }
}

/// Apply background effects (blur, brightness, saturation, opacity) to a UIImage for export.
func applyBgEffectsForExport(to image: UIImage, bgOpacity: Double, bgBlur: Double, bgBrightness: Double, bgSaturation: Double) -> UIImage {
    guard let ciImage = CIImage(image: image) else { return image }
    var output = ciImage

    if bgSaturation != 1.0 || bgBrightness != 0.0 {
        let filter = CIFilter(name: "CIColorControls")!
        filter.setValue(output, forKey: kCIInputImageKey)
        filter.setValue(Float(bgSaturation), forKey: kCIInputSaturationKey)
        filter.setValue(Float(bgBrightness), forKey: kCIInputBrightnessKey)
        if let result = filter.outputImage { output = result }
    }
    if bgBlur > 0 {
        let filter = CIFilter(name: "CIGaussianBlur")!
        filter.setValue(output, forKey: kCIInputImageKey)
        filter.setValue(Float(bgBlur * 2), forKey: kCIInputRadiusKey)
        if let result = filter.outputImage {
            output = result.clampedToExtent().cropped(to: ciImage.extent)
        }
    }

    let context = CIContext()
    guard let cgImage = context.createCGImage(output, from: ciImage.extent) else { return image }
    let processed = UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)

    if bgOpacity < 1.0 {
        UIGraphicsBeginImageContextWithOptions(processed.size, false, processed.scale)
        defer { UIGraphicsEndImageContext() }
        processed.draw(at: .zero, blendMode: .normal, alpha: CGFloat(bgOpacity))
        return UIGraphicsGetImageFromCurrentImageContext() ?? processed
    }
    return processed
}

/// Full layer-aware export: renders drawing layers and stamps in their correct z-order.
func renderCanvasWithStamps(drawingLayers: [DrawingLayer], stamps: [PlacedStamp], layerOrder: [LayerEntry], size: CGSize, canvasColor: UIColor = .white, backgroundImage: UIImage? = nil, backgroundOffset: CGSize = .zero, bgOpacity: Double = 1.0, bgBlur: Double = 0.0, bgBrightness: Double = 0.0, bgSaturation: Double = 1.0) -> UIImage {
    let canvasSwiftUI = Color(canvasColor)
    let effectiveBgImage: UIImage? = backgroundImage.map { img in
        let needsProcessing = bgOpacity < 1.0 || bgBlur > 0 || bgBrightness != 0 || bgSaturation != 1.0
        return needsProcessing ? applyBgEffectsForExport(to: img, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation) : img
    }
    // Pre-composite the background image against canvas color for eraser strokes in drawing layers.
    // effectiveBgImage may be semi-transparent (bgOpacity < 1); painting those pixels via tiledImage
    // onto a drawing layer that sits OVER the bg layer in the ZStack would double the opacity.
    // eraserBgImage is fully opaque (image at bgOpacity composited over canvasColor) so eraser pixels
    // exactly match what un-drawn areas look like without any double-opacity effect.
    let eraserBgImage: UIImage? = effectiveBgImage.flatMap { img -> UIImage? in
        guard bgOpacity < 1.0 else { return img }
        UIGraphicsBeginImageContextWithOptions(img.size, true, img.scale)
        defer { UIGraphicsEndImageContext() }
        canvasColor.setFill()
        UIRectFill(CGRect(origin: .zero, size: img.size))
        img.draw(at: .zero)  // effectiveBgImage already has bgOpacity in its alpha channel
        return UIGraphicsGetImageFromCurrentImageContext() ?? img
    }
    let view = ZStack {
        // Canvas background color + background image
        Canvas { context, canvasSize in
            context.fill(Path(CGRect(origin: .zero, size: canvasSize)), with: .color(canvasSwiftUI))
            if let bgImg = effectiveBgImage {
                let imgW = bgImg.size.width, imgH = bgImg.size.height
                guard imgW > 0, imgH > 0 else { return }
                let scale = max(canvasSize.width / imgW, canvasSize.height / imgH)
                let drawW = imgW * scale, drawH = imgH * scale
                let x = (canvasSize.width - drawW) / 2 + backgroundOffset.width
                let y = (canvasSize.height - drawH) / 2 + backgroundOffset.height
                context.draw(Image(uiImage: bgImg), in: CGRect(x: x, y: y, width: drawW, height: drawH))
            }
        }
        // Render entries in layer order
        ForEach(layerOrder) { entry in
            switch entry {
            case .drawing(let layerId):
                if let layer = drawingLayers.first(where: { $0.id == layerId }) {
                    Canvas { context, size in
                        for line in layer.lines {
                            // eraserBgImage is fully opaque (pre-composited) so eraser strokes paint
                            // the correct background pixels without double-opacity.
                            renderLine(line, in: &context, canvasColor: canvasSwiftUI,
                                       backgroundImage: eraserBgImage,
                                       backgroundOffset: backgroundOffset,
                                       canvasSize: size)
                        }
                    }
                    .opacity(layer.opacity)
                }
            case .stamp(let stampId):
                if let stamp = stamps.first(where: { $0.id == stampId }) {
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
                                .multilineTextAlignment(stamp.textAlignment == "left" ? .leading : stamp.textAlignment == "right" ? .trailing : .center)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(width: stamp.displayWidth)
                                .frame(height: stamp.displayHeight)
                                .clipped()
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
                    .scaleEffect(x: stamp.flipX ? -1 : 1, y: stamp.flipY ? -1 : 1)
                    .rotationEffect(.degrees(stamp.rotation))
                    .opacity(stamp.opacity)
                    .position(stamp.position)
                }
            }
        }
    }
    .frame(width: size.width, height: size.height)
    .background(canvasSwiftUI)

    let renderer = ImageRenderer(content: view)
    renderer.scale = UITraitCollection.current.displayScale
    renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
    if let uiImage = renderer.uiImage { return uiImage }
    // Fallback: render just the first drawing layer's lines
    let allLines = drawingLayers.flatMap { $0.lines }
    return renderCanvas(lines: allLines, size: size, canvasColor: canvasColor)
}

/// Convenience overload: flat lines + stamps (used by DoodleStampCreatorView and BackgroundEditorView preview).
/// All drawing lines render below all stamps.
func renderCanvasWithStamps(lines: [DrawingLine], stamps: [PlacedStamp], size: CGSize, canvasColor: UIColor = .white, backgroundImage: UIImage? = nil, backgroundOffset: CGSize = .zero, bgOpacity: Double = 1.0, bgBlur: Double = 0.0, bgBrightness: Double = 0.0, bgSaturation: Double = 1.0) -> UIImage {
    let layer = DrawingLayer(lines: lines)
    var order: [LayerEntry] = [.drawing(layer.id)]
    for stamp in stamps { order.append(.stamp(stamp.id)) }
    return renderCanvasWithStamps(drawingLayers: [layer], stamps: stamps, layerOrder: order, size: size, canvasColor: canvasColor, backgroundImage: backgroundImage, backgroundOffset: backgroundOffset, bgOpacity: bgOpacity, bgBlur: bgBlur, bgBrightness: bgBrightness, bgSaturation: bgSaturation)
}

// MARK: - Thickness Picker

// ThicknessPanel — rendered as an overlay in DrawScreen, no popover
struct ThicknessPanel: View {
    @Binding var lineWidth: CGFloat
    var storageKey: String = "lastLineWidth"
    var onSelect: () -> Void

    /// Single source of truth for the discrete thickness steps — also used by the "thicker"/
    /// "thinner" voice commands (DrawScreen.swift) so voice-driven changes always land exactly
    /// on a preset the palette highlights, instead of an arbitrary value nothing matches.
    static func presetSizes(isPad: Bool) -> [CGFloat] {
        isPad ? [1, 2, 4, 8, 14, 22, 36, 60, 90, 130] : [1, 2, 4, 8, 14, 22, 36, 60, 90]
    }

    var sizes: [CGFloat] { Self.presetSizes(isPad: UIDevice.current.userInterfaceIdiom == .pad) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(sizes, id: \.self) { size in
                Button {
                    lineWidth = size
                    UserDefaults.standard.set(Double(size), forKey: storageKey)
                    onSelect()
                } label: {
                    HStack(spacing: 16) {
                        Canvas { ctx, canvasSize in
                            let y = canvasSize.height / 2
                            var path = Path()
                            path.move(to: CGPoint(x: 8, y: y))
                            path.addLine(to: CGPoint(x: canvasSize.width - 8, y: y))
                            ctx.stroke(path, with: .color(.primary),
                                       style: StrokeStyle(lineWidth: size, lineCap: .round))
                        }
                        .frame(width: 100, height: max(min(size, 100) + 8, 28))
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.purple)
                            .opacity(lineWidth == size ? 1 : 0)
                            .frame(width: 24)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(lineWidth == size ? Color.purple.opacity(0.1) : Color.clear)
                }
                .buttonStyle(.plain)
                if size != sizes.last { Divider().padding(.leading, 14) }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(UIColor.systemBackground))
                .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}


// MARK: - Stamp Magic Menu

enum StampTransform {
    case flipH, flipV, rotate90
}

// Fires action immediately on press, then repeats every `interval` seconds until release.
private struct TweakRepeatButton: View {
    let label: String
    let action: () -> Void
    var interval: TimeInterval
    @State private var timer: Timer?

    init(_ label: String, interval: TimeInterval = 0.12, action: @escaping () -> Void) {
        self.label = label
        self.interval = interval
        self.action = action
    }

    var body: some View {
        Text(label)
            .font(.system(size: 18, weight: .regular))
            .foregroundColor(.white.opacity(0.85))
            .frame(width: 40, height: 36)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard timer == nil else { return }
                        action()
                        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
                            action()
                        }
                    }
                    .onEnded { _ in
                        timer?.invalidate()
                        timer = nil
                    }
            )
            .onDisappear {
                timer?.invalidate()
                timer = nil
            }
    }
}

// Layer-move button: tap → selection haptic + action; long press → jump to top/bottom.
// Separate struct so it can hold @State for press-dimming without polluting StampMagicMenu.
private struct _SideLPButton: View {
    let icon: String
    let color: Color
    var isPanelDragging: Bool = false
    let onTap: () -> Void
    let onLongPress: () -> Void
    @State private var isPressed = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17))
            .foregroundColor(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(isPressed ? 0.35 : 1.0)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .onTapGesture {
                guard !isPanelDragging else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                onTap()
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                guard !isPanelDragging else { return }
                onLongPress()
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !isPressed { isPressed = true } }
                    .onEnded   { _ in isPressed = false }
            )
    }
}

struct StampMagicMenu: View {
    let stamp: PlacedStamp
    let canvasSize: CGSize
    let onDismiss: () -> Void
    let onTransform: (StampTransform) -> Void
    var onDelete: (() -> Void)? = nil
    var onDupe: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onNudge: ((CGSize) -> Void)? = nil
    var onResizeBy: ((CGFloat) -> Void)? = nil
    var onRotateBy: ((CGFloat) -> Void)? = nil
    /// Move stamp one step forward/backward in layer order; `toExtreme` jumps to front/back.
    var onMoveLayer: ((_ forward: Bool, _ toExtreme: Bool) -> Void)? = nil

    /// Toggled by the Precision Tweak / back-chevron buttons; owned by the parent so
    /// the parent can pick the correct base-Y for each mode.
    @Binding var showTweak: Bool
    /// Saved offset to restore when the panel appears (loaded from parent's @AppStorage).
    var initialOffset: CGSize = .zero
    /// Called on gesture end so the parent can persist the new position.
    var onOffsetSaved: ((CGSize) -> Void)? = nil
    /// Total committed drag from previous gesture endings.
    @State private var accDrag: CGSize = .zero
    /// In-flight translation for the current gesture only (resets to .zero at gesture end).
    @State private var liveDrag: CGSize = .zero
    /// True while a drag is in progress — suppresses button actions so drag-and-release
    /// doesn't accidentally trigger flip/rotate/delete.
    @State private var isDragging = false

    /// Clamp a total panel offset so the panel can't be dragged off the canvas.
    /// Keeps at least 60pt of panel visible from each edge.
    private func clampedOffset(_ offset: CGSize) -> CGSize {
        guard canvasSize.width > 0 && canvasSize.height > 0 else { return .zero }
        let minX = -(canvasSize.width - 80)   // 80pt: keeps panel visible from left
        let maxX: CGFloat = 0                  // don't drag right past default position
        let vertLimit = canvasSize.height / 2 - 80
        return CGSize(
            width:  min(max(offset.width,  minX), maxX),
            height: min(max(offset.height, -vertLimit), vertLimit)
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {

            // ── Precision Tweak panel — appears to the LEFT of the strip when open ──
            if showTweak {
                VStack(spacing: 0) {
                    Text("Precision Tweak")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    Divider()
                    tweakPanel
                }
                .frame(width: 300)
                .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
                .shadow(color: .black.opacity(0.25), radius: 10, x: -2, y: 2)
            }

            // ── Narrow strip — always visible while stamp is selected ──
            VStack(spacing: 0) {
                stampThumb
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 20, height: 3)
                    .padding(.bottom, 8)

                Divider()

                sideButton("arrow.left.and.right")  { onTransform(.flipH) }
                sideButton("arrow.up.and.down")     { onTransform(.flipV) }
                sideButton("rotate.right")          { onTransform(.rotate90) }
                sideButton("plus.square.on.square") { onDupe?() }
                sideButtonLP("arrow.up.square",
                             onTap:       { onMoveLayer?(true, false) },
                             onLongPress: { onMoveLayer?(true, true)  })
                sideButtonLP("arrow.down.square",
                             onTap:       { onMoveLayer?(false, false) },
                             onLongPress: { onMoveLayer?(false, true)  })
                if stamp.isTextStamp {
                    sideButton("pencil")            { onEdit?() }
                }
                sideButton("slider.horizontal.3",
                           color: showTweak ? Color.accentColor : Color.white) {
                    showTweak.toggle()
                }
                Divider()
                sideButton("trash", color: Color.red.opacity(0.85)) { onDelete?() }
                Divider()
                sideButton("xmark", color: Color.white.opacity(0.45)) { onDismiss() }
                Spacer().frame(height: 10)
            }
            .frame(width: 54)
            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.25), radius: 10, x: -2, y: 2)
        }
        .offset(x: accDrag.width + liveDrag.width, y: accDrag.height + liveDrag.height)
        .animation(.none, value: liveDrag)
        .animation(.none, value: accDrag)
        .onAppear { withAnimation(.none) { accDrag = initialOffset } }
        .simultaneousGesture(
            // simultaneousGesture (not .gesture) so the drag fires alongside child button/LP
            // gestures instead of being blocked by them — fixes the "jumps on release" bug
            // when dragging the panel starting from a button rather than the top area.
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    isDragging = true
                    // Clamp so the panel can't be dragged fully off-canvas
                    let proposed = CGSize(
                        width:  accDrag.width  + value.translation.width,
                        height: accDrag.height + value.translation.height
                    )
                    let clamped = clampedOffset(proposed)
                    withAnimation(.none) {
                        liveDrag = CGSize(
                            width:  clamped.width  - accDrag.width,
                            height: clamped.height - accDrag.height
                        )
                    }
                }
                .onEnded { value in
                    let proposed = CGSize(
                        width:  accDrag.width  + value.translation.width,
                        height: accDrag.height + value.translation.height
                    )
                    withAnimation(.none) {
                        accDrag  = clampedOffset(proposed)
                        liveDrag = .zero
                    }
                    onOffsetSaved?(accDrag)
                    // Brief delay so the gesture-end doesn't race with button tap recognition
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isDragging = false }
                }
        )
    }

    // Stamp identity shown at top of narrow panel
    @ViewBuilder
    var stampThumb: some View {
        if stamp.isTextStamp {
            Text("T")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
        } else if let img = stamp.inlineImage {
            Image(uiImage: img)
                .resizable().scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        } else if let customId = stamp.customImageId,
                  let cs = CustomStampManager.shared.stamps.first(where: { $0.id == customId }),
                  let img = cs.image {
            Image(uiImage: img)
                .resizable().scaledToFit()
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        } else {
            Text(stamp.emoji).font(.system(size: 22))
        }
    }

    // Icon-only button with long-press for the narrow side panel (used for layer-move buttons)
    // Short tap: onTap + selection haptic; long press (≥0.5s): onLongPress
    // Extracted to _SideLPButton so it can carry @State for press-dimming.
    func sideButtonLP(_ icon: String, color: Color = .white,
                      onTap: @escaping () -> Void,
                      onLongPress: @escaping () -> Void) -> some View {
        _SideLPButton(icon: icon, color: color, isPanelDragging: isDragging,
                      onTap: onTap, onLongPress: onLongPress)
    }

    // Icon-only button for the narrow side panel
    func sideButton(_ icon: String, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: { guard !isDragging else { return }; action() }) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundColor(color)
                .frame(width: 54, height: 44)
                .contentShape(Rectangle())
        }
    }

    // MARK: — Precision tweak panel

    private let dpadCell: CGFloat = 44
    private let dpadCellH: CGFloat = 38

    var tweakPanel: some View {
        HStack(alignment: .top, spacing: 0) {

            // ── Left: SIZE ──────────────────────────────────────
            VStack(spacing: 6) {
                Text("SIZE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    TweakRepeatButton("−") { onResizeBy?(-3) }
                    TweakRepeatButton("+") { onResizeBy?(3)  }
                }

                Divider().padding(.top, 4)

                Text("ROTATE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    TweakRepeatButton("↺") { onRotateBy?(-3) }
                    TweakRepeatButton("↻") { onRotateBy?(3)  }
                }
            }
            .frame(width: 100)
            .padding(.vertical, 12)
            .padding(.leading, 12)

            // Vertical divider
            Rectangle()
                .fill(Color.white.opacity(0.15))
                .frame(width: 1)
                .padding(.vertical, 10)
                .padding(.horizontal, 10)

            // ── Right: MOVE (cross D-pad) ───────────────────────
            VStack(spacing: 6) {
                Text("MOVE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity)

                // Row 0: up arrow centered
                HStack(spacing: 0) {
                    Color.clear.frame(width: dpadCell, height: dpadCellH)
                    TweakRepeatButton("↑") { onNudge?(CGSize(width: 0, height: -4)) }
                        .frame(width: dpadCell, height: dpadCellH)
                    Color.clear.frame(width: dpadCell, height: dpadCellH)
                }
                // Row 1: left, (gap), right
                HStack(spacing: 0) {
                    TweakRepeatButton("←") { onNudge?(CGSize(width: -4, height: 0)) }
                        .frame(width: dpadCell, height: dpadCellH)
                    Color.clear.frame(width: dpadCell, height: dpadCellH)
                    TweakRepeatButton("→") { onNudge?(CGSize(width: 4, height: 0)) }
                        .frame(width: dpadCell, height: dpadCellH)
                }
                // Row 2: down arrow centered
                HStack(spacing: 0) {
                    Color.clear.frame(width: dpadCell, height: dpadCellH)
                    TweakRepeatButton("↓") { onNudge?(CGSize(width: 0, height: 4)) }
                        .frame(width: dpadCell, height: dpadCellH)
                    Color.clear.frame(width: dpadCell, height: dpadCellH)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .padding(.trailing, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
    }


}

// MARK: - Text Stamp Composer

struct TextStampComposer: View {
    @Binding var textInput: String
    @Binding var selectedFontId: String
    @Binding var selectedFontStyle: String       // "regular", "bold", "italic", "bolditalic"
    @Binding var selectedAlignment: String       // "left", "center", "right"
    @Binding var selectedTextColor: Color
    @Binding var selectedTextBgColor: Color      // .clear = no background
    // Shadow
    @Binding var shadowEnabled: Bool
    @Binding var shadowColor: Color
    @Binding var shadowBlur: Double
    @Binding var shadowOffsetX: Double
    @Binding var shadowOffsetY: Double
    var onPlace: (String, String, String, String, Color, Color, Bool, Color, Double, Double, Double) -> Void

    @FocusState private var isFocused: Bool
    @State private var recentColors: [Color] = RecentColors.load()
    @State private var showTextColorPicker = false
    @State private var showBgColorPicker = false
    @State private var showShadowColorPicker = false

    var body: some View {
        VStack(spacing: 0) {

            // ── Combined input / preview ──────────────────────────────────
            // TextEditor styled to match stamp output — what you type IS the preview
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(selectedTextBgColor == .clear
                          ? Color(UIColor.secondarySystemBackground)
                          : selectedTextBgColor)

                if textInput.isEmpty {
                    Text("Type your text...")
                        .font(swiftUIFont(forId: selectedFontId, size: 22, style: selectedFontStyle))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $textInput)
                    .font(swiftUIFont(forId: selectedFontId, size: 22, style: selectedFontStyle))
                    .foregroundColor(selectedTextColor)
                    .multilineTextAlignment(selectedAlignment == "left" ? .leading : selectedAlignment == "right" ? .trailing : .center)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .padding(.trailing, textInput.isEmpty ? 0 : 28)
                    .focused($isFocused)

                if !textInput.isEmpty {
                    VStack {
                        HStack {
                            Spacer()
                            Button { textInput = "" } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 18, height: 18)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(.secondary)
                                }
                                .padding(8)
                            }
                        }
                        Spacer()
                    }
                }
            }
            .frame(height: 90)
            .cornerRadius(12)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .onAppear { isFocused = true }

            Divider()

            // ── Controls (scrollable) ─────────────────────────────────────
            ScrollView {
                VStack(spacing: 16) {

                    // Font picker
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Font")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(TextStampFont.all) { f in
                                    Button {
                                        selectedFontId = f.id
                                    } label: {
                                        Text(f.label)
                                            .font(swiftUIFont(forId: f.id, size: 15, style: selectedFontStyle))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(selectedFontId == f.id ? Color.purple.opacity(0.15) : Color(UIColor.secondarySystemBackground))
                                            .foregroundColor(selectedFontId == f.id ? .purple : .primary)
                                            .cornerRadius(20)
                                            .overlay(RoundedRectangle(cornerRadius: 20)
                                                .stroke(selectedFontId == f.id ? Color.purple : Color.gray.opacity(0.2), lineWidth: 1.5))
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    // Style + Alignment
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Style")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                        HStack(spacing: 10) {
                            let isBold   = selectedFontStyle == "bold" || selectedFontStyle == "bolditalic"
                            let isItalic = selectedFontStyle == "italic" || selectedFontStyle == "bolditalic"

                            Button {
                                let nowB = !isBold
                                selectedFontStyle = nowB ? (isItalic ? "bolditalic" : "bold") : (isItalic ? "italic" : "regular")
                            } label: {
                                Text("B")
                                    .font(.system(size: 17, weight: .bold))
                                    .frame(width: 44, height: 36)
                                    .background(isBold ? Color.purple.opacity(0.15) : Color(UIColor.secondarySystemBackground))
                                    .foregroundColor(isBold ? .purple : .primary)
                                    .cornerRadius(10)
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .stroke(isBold ? Color.purple : Color.gray.opacity(0.2), lineWidth: 1.5))
                            }

                            Button {
                                let nowI = !isItalic
                                selectedFontStyle = isBold ? (nowI ? "bolditalic" : "bold") : (nowI ? "italic" : "regular")
                            } label: {
                                Text("I")
                                    .font(.system(size: 17).italic())
                                    .frame(width: 44, height: 36)
                                    .background(isItalic ? Color.purple.opacity(0.15) : Color(UIColor.secondarySystemBackground))
                                    .foregroundColor(isItalic ? .purple : .primary)
                                    .cornerRadius(10)
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .stroke(isItalic ? Color.purple : Color.gray.opacity(0.2), lineWidth: 1.5))
                            }

                            Spacer()

                            ForEach([("left","text.alignleft"),("center","text.aligncenter"),("right","text.alignright")], id: \.0) { align, icon in
                                Button { selectedAlignment = align } label: {
                                    Image(systemName: icon)
                                        .font(.system(size: 14, weight: .medium))
                                        .frame(width: 40, height: 36)
                                        .background(selectedAlignment == align ? Color.purple.opacity(0.15) : Color(UIColor.secondarySystemBackground))
                                        .foregroundColor(selectedAlignment == align ? .purple : .primary)
                                        .cornerRadius(10)
                                        .overlay(RoundedRectangle(cornerRadius: 10)
                                            .stroke(selectedAlignment == align ? Color.purple : Color.gray.opacity(0.2), lineWidth: 1.5))
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    // Text color picker
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Text Color")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                // + button opens system ColorPicker
                                Button {
                                    showTextColorPicker = true
                                } label: {
                                    ZStack {
                                        Circle().fill(Color(UIColor.secondarySystemBackground))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 22))
                                            .foregroundColor(.blue)
                                    }
                                }
                                .colorPickerSheet(isPresented: $showTextColorPicker, color: $selectedTextColor) { picked in
                                    recentColors = RecentColors.add(picked)
                                }
                                ForEach(recentColors, id: \.self) { color in
                                    Button {
                                        // No reorder on select — reorders when the stamp is
                                        // actually placed (see the Place button action below).
                                        selectedTextColor = color
                                    } label: {
                                        ColorSwatchView(color: color, size: 32,
                                                        isSelected: selectedTextColor.isApproximatelyEqual(to: color),
                                                        selectionColor: .blue)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }

                    // Background color picker
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Background")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 16)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                // None (clear)
                                Button { selectedTextBgColor = .clear } label: {
                                    ZStack {
                                        Circle()
                                            .fill(Color(UIColor.secondarySystemBackground))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: "circle.slash")
                                            .font(.system(size: 20))
                                            .foregroundColor(.secondary)
                                    }
                                    .overlay(Circle().stroke(Color.purple,
                                        lineWidth: selectedTextBgColor == .clear ? 3 : 0))
                                    .overlay(Circle().stroke(Color.gray.opacity(0.3),
                                        lineWidth: selectedTextBgColor == .clear ? 0 : 1))
                                }
                                // + button
                                Button {
                                    showBgColorPicker = true
                                } label: {
                                    ZStack {
                                        Circle().fill(Color(UIColor.secondarySystemBackground))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: "plus.circle.fill")
                                            .font(.system(size: 22))
                                            .foregroundColor(.blue)
                                    }
                                }
                                .colorPickerSheet(isPresented: $showBgColorPicker, color: $selectedTextBgColor) { picked in
                                    recentColors = RecentColors.add(picked)
                                }
                                ForEach(recentColors, id: \.self) { color in
                                    Button {
                                        // No reorder on select — reorders on actual placement.
                                        selectedTextBgColor = color
                                    } label: {
                                        ColorSwatchView(color: color, size: 32,
                                                        isSelected: selectedTextBgColor.isApproximatelyEqual(to: color),
                                                        selectionColor: .purple)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }

                    // Shadow
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Shadow")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Toggle("", isOn: $shadowEnabled)
                                .labelsHidden()
                                .tint(.purple)
                        }
                        .padding(.horizontal, 16)

                        if shadowEnabled {
                            // Shadow color row
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    Button { showShadowColorPicker = true } label: {
                                        ZStack {
                                            Circle().fill(Color(UIColor.secondarySystemBackground))
                                                .frame(width: 32, height: 32)
                                            Image(systemName: "plus.circle.fill")
                                                .font(.system(size: 22))
                                                .foregroundColor(.blue)
                                        }
                                    }
                                    .colorPickerSheet(isPresented: $showShadowColorPicker, color: $shadowColor) { picked in
                                        recentColors = RecentColors.add(picked)
                                    }
                                    ForEach(recentColors, id: \.self) { color in
                                        Button {
                                            // No reorder on select — reorders on actual placement.
                                            shadowColor = color
                                        } label: {
                                            ColorSwatchView(color: color, size: 32,
                                                            isSelected: shadowColor.isApproximatelyEqual(to: color),
                                                            selectionColor: .gray)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                            }

                            VStack(spacing: 10) {
                                HStack {
                                    Text("Blur").font(.system(size: 12)).foregroundColor(.secondary).frame(width: 52, alignment: .leading)
                                    Slider(value: $shadowBlur, in: 0...20, step: 0.5)
                                    Text(String(format: "%.1f", shadowBlur)).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 28)
                                }
                                HStack {
                                    Text("Offset X").font(.system(size: 12)).foregroundColor(.secondary).frame(width: 52, alignment: .leading)
                                    Slider(value: $shadowOffsetX, in: -15...15, step: 0.5)
                                    Text(String(format: "%.1f", shadowOffsetX)).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 28)
                                }
                                HStack {
                                    Text("Offset Y").font(.system(size: 12)).foregroundColor(.secondary).frame(width: 52, alignment: .leading)
                                    Slider(value: $shadowOffsetY, in: -15...15, step: 0.5)
                                    Text(String(format: "%.1f", shadowOffsetY)).font(.system(size: 12)).foregroundColor(.secondary).frame(width: 28)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                }
                .padding(.vertical, 12)
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Place button — always visible above keyboard
            Button {
                // Reorder recent colors only now — the stamp is actually being placed on the
                // canvas, not just previewed while composing. Matches the pen's onStrokeCommitted
                // model: selection alone never reorders, actual use does.
                recentColors = RecentColors.add(selectedTextColor)
                if selectedTextBgColor != .clear {
                    recentColors = RecentColors.add(selectedTextBgColor)
                }
                if shadowEnabled {
                    recentColors = RecentColors.add(shadowColor)
                }
                onPlace(textInput, selectedFontId, selectedFontStyle, selectedAlignment,
                        selectedTextColor, selectedTextBgColor,
                        shadowEnabled, shadowColor, shadowBlur, shadowOffsetX, shadowOffsetY)
            } label: {
                Text("Place Text Stamp")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.gray : Color.purple)
                    .cornerRadius(14)
                    .padding(.horizontal, 16)
            }
            .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.vertical, 8)
            .background(Color(UIColor.systemBackground))
        }
    }

    func swiftUIFont(forId id: String, size: CGFloat, style: String = "regular") -> Font {
        var base: Font
        switch id {
        case "rounded":     base = .system(size: size, weight: .regular, design: .rounded)
        case "serif":       base = .custom("Georgia", size: size)
        case "mono":        base = .system(size: size, design: .monospaced)
        case "handwriting": base = .custom("SnellRoundhand", size: size)
        case "futura":      base = .custom("Futura-Medium", size: size)
        case "typewriter":  base = .custom("AmericanTypewriter", size: size)
        case "avenir":      base = .custom("Avenir-Book", size: size)
        case "chalkboard":  base = .custom("ChalkboardSE-Regular", size: size)
        case "didot":       base = .custom("Didot", size: size)
        case "marker":      base = .custom("MarkerFelt-Thin", size: size)
        case "gillsans":    base = .custom("GillSans", size: size)
        case "zapfino":     base = .custom("Zapfino", size: size)
        case "chalkduster": base = .custom("Chalkduster", size: size)
        case "bradleyhand": base = .custom("BradleyHandITCTT-Bold", size: size)
        case "papyrus":     base = .custom("Papyrus", size: size)
        default:            base = .system(size: size)
        }
        if style == "bold" || style == "bolditalic" { base = base.bold() }
        if style == "italic" || style == "bolditalic" { base = base.italic() }
        return base
    }

}

// MARK: - colorPickerSheet modifier + presenter

/// Presents UIColorPickerViewController directly from the window's topmost VC.
/// No SwiftUI sheet container — single animation, no white flash.
/// Usage: `.colorPickerSheet(isPresented: $show, color: $color) { picked in ... }`
extension View {
    func colorPickerSheet(
        isPresented: Binding<Bool>,
        color: Binding<Color>,
        onCommit: @escaping (Color) -> Void = { _ in }
    ) -> some View {
        self.background(
            _ColorPickerPresenter(isPresented: isPresented, color: color, onCommit: onCommit)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}

private struct _ColorPickerPresenter: UIViewRepresentable {
    @Binding var isPresented: Bool
    @Binding var color: Color
    var onCommit: (Color) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isHidden = true
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        if isPresented {
            DispatchQueue.main.async {
                context.coordinator.presentIfNeeded(from: uiView)
            }
        }
    }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        var parent: _ColorPickerPresenter
        private var picker: UIColorPickerViewController?
        private var originalColor: Color?
        private var interactiveDismiss = false

        init(_ parent: _ColorPickerPresenter) { self.parent = parent }

        func presentIfNeeded(from view: UIView) {
            // Stale-picker guard: if picker was dismissed by UIKit without going through
            // either delegate (e.g., cancelled swipe + X tap leaves interactiveDismiss
            // stuck true and didFinish early-returns), presentingViewController is nil
            // even though picker is non-nil. Clear that state so we can re-present.
            if let p = picker, p.presentingViewController == nil {
                picker = nil
                originalColor = nil
                interactiveDismiss = false
                parent.isPresented = false
            }
            guard picker == nil,
                  let root = view.window?.rootViewController else { return }
            let top = topmostVC(root)
            // Guard against the previous picker still mid-dismiss animation.
            // UIKit refuses to present on a VC that already has a presentedViewController.
            guard top.presentedViewController == nil else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.presentIfNeeded(from: view)
                }
                return
            }
            originalColor = parent.color
            interactiveDismiss = false
            let p = UIColorPickerViewController()
            p.selectedColor = UIColor(parent.color)
            p.supportsAlpha = true
            p.delegate = self
            picker = p
            // Set presentation controller delegate in completion so it's available after present.
            top.present(p, animated: true) { [weak self, weak p] in
                p?.presentationController?.delegate = self
            }
        }

        private func topmostVC(_ vc: UIViewController) -> UIViewController {
            // Skip VCs that are currently being dismissed so we land on a valid presenter.
            if let presented = vc.presentedViewController, !presented.isBeingDismissed {
                return topmostVC(presented)
            }
            if let nav = vc as? UINavigationController {
                return nav.visibleViewController.map { topmostVC($0) } ?? vc
            }
            return vc
        }

        // MARK: UIColorPickerViewControllerDelegate

        func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
            // Live preview — update color as the user moves the picker.
            // Also reset interactiveDismiss: if the user partially swiped (setting the flag)
            // then cancelled and resumed picking, the flag gets stuck true. Resetting here
            // means a subsequent X-button tap is processed correctly.
            interactiveDismiss = false
            parent.color = Color(viewController.selectedColor)
        }

        func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
            // May not fire at all for swipe/outside dismissal — those go through
            // presentationControllerDidDismiss instead. Guard against double-cleanup.
            guard picker != nil, !interactiveDismiss else { return }
            // X button — clean up BEFORE calling onCommit. If onCommit triggers a SwiftUI
            // re-render while isPresented is still true, the queued presentIfNeeded would
            // fire and re-present the picker. Clearing first prevents that.
            let finalColor = parent.color
            originalColor = nil
            picker = nil
            parent.isPresented = false
            parent.onCommit(finalColor)
        }

        // MARK: UIAdaptivePresentationControllerDelegate

        func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
            // Fires when interactive dismissal begins (swipe-down, tap-outside).
            // Does NOT fire for the X button (programmatic dismiss).
            interactiveDismiss = true
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            // Fires after interactive dismissal completes. colorPickerViewControllerDidFinish
            // may not fire for this path, so we do full cleanup here.
            guard picker != nil else { return }
            if let orig = originalColor { parent.color = orig }
            originalColor = nil
            interactiveDismiss = false
            picker = nil
            parent.isPresented = false
        }
    }
}

// MARK: - Text Composer Sheet (standalone, accessed via T button)

// UserDefaults helpers for persisting Color values (RGBA doubles stored as [Double] array).
private func _tcLoadColor(_ key: String, default def: Color) -> Color {
    guard let arr = UserDefaults.standard.array(forKey: key) as? [Double], arr.count == 4 else { return def }
    return Color(.sRGB, red: arr[0], green: arr[1], blue: arr[2], opacity: arr[3])
}
private func _tcSaveColor(_ color: Color, key: String) {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    UserDefaults.standard.set([Double(r), Double(g), Double(b), Double(a)], forKey: key)
}

struct TextComposerSheet: View {
    var initialText: String? = nil
    var initialFontStyle: String? = nil
    var initialAlignment: String? = nil
    var initialTextColor: Color? = nil
    var initialTextBgColor: Color? = nil
    var initialShadowEnabled: Bool? = nil
    var initialShadowColor: Color? = nil
    var initialShadowBlur: Double? = nil
    var initialShadowOffsetX: Double? = nil
    var initialShadowOffsetY: Double? = nil
    var onPlace: (String, String, String, String, Color, Color, Bool, Color, Double, Double, Double) -> Void

    @AppStorage("lastTextStampText")      private var textInput: String = ""
    @AppStorage("lastTextStampFontId")    private var selectedFontId: String = "system"
    @AppStorage("lastTextStampFontStyle") private var selectedFontStyle: String = "regular"
    @AppStorage("lastTextStampAlignment") private var selectedAlignment: String = "center"
    // Colors and shadow can't use @AppStorage directly — loaded from UserDefaults at init,
    // saved back to UserDefaults when the user places a stamp.
    @State private var selectedTextColor: Color = _tcLoadColor("lastTextStampFgColor", default: .black)
    @State private var selectedTextBgColor: Color = _tcLoadColor("lastTextStampBgColor", default: .clear)
    @State private var shadowEnabled: Bool = UserDefaults.standard.bool(forKey: "lastTextStampShadowOn")
    @State private var shadowColor: Color = _tcLoadColor("lastTextStampShadowColor", default: .black)
    @State private var shadowBlur: Double = {
        let v = UserDefaults.standard.double(forKey: "lastTextStampShadowBlur")
        return v > 0 ? v : 4.0
    }()
    @State private var shadowOffsetX: Double = UserDefaults.standard.double(forKey: "lastTextStampShadowOffX")
    @State private var shadowOffsetY: Double = UserDefaults.standard.double(forKey: "lastTextStampShadowOffY")
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Drag handle
            Capsule()
                .fill(Color(UIColor.systemGray4))
                .frame(width: 36, height: 5)
                .padding(.top, 8)
                .padding(.bottom, 4)

            TextStampComposer(
                textInput: $textInput,
                selectedFontId: $selectedFontId,
                selectedFontStyle: $selectedFontStyle,
                selectedAlignment: $selectedAlignment,
                selectedTextColor: $selectedTextColor,
                selectedTextBgColor: $selectedTextBgColor,
                shadowEnabled: $shadowEnabled,
                shadowColor: $shadowColor,
                shadowBlur: $shadowBlur,
                shadowOffsetX: $shadowOffsetX,
                shadowOffsetY: $shadowOffsetY,
                onPlace: { text, fontId, fontStyle, alignment, color, bgColor, shEnabled, shColor, shBlur, shOffX, shOffY in
                    // Persist color/shadow settings so the next fresh stamp open restores them.
                    _tcSaveColor(color, key: "lastTextStampFgColor")
                    _tcSaveColor(bgColor, key: "lastTextStampBgColor")
                    UserDefaults.standard.set(shEnabled, forKey: "lastTextStampShadowOn")
                    _tcSaveColor(shColor, key: "lastTextStampShadowColor")
                    UserDefaults.standard.set(shBlur, forKey: "lastTextStampShadowBlur")
                    UserDefaults.standard.set(shOffX, forKey: "lastTextStampShadowOffX")
                    UserDefaults.standard.set(shOffY, forKey: "lastTextStampShadowOffY")
                    onPlace(text, fontId, fontStyle, alignment, color, bgColor, shEnabled, shColor, shBlur, shOffX, shOffY)
                }
            )
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .onAppear {
            if let initial = initialText      { textInput       = initial }
            if let style  = initialFontStyle  { selectedFontStyle = style }
            if let align  = initialAlignment  { selectedAlignment = align }
            if let color  = initialTextColor  { selectedTextColor = color }
            if let bgCol  = initialTextBgColor  { selectedTextBgColor = bgCol }
            if let v = initialShadowEnabled  { shadowEnabled  = v }
            if let v = initialShadowColor    { shadowColor    = v }
            if let v = initialShadowBlur     { shadowBlur     = v }
            if let v = initialShadowOffsetX  { shadowOffsetX  = v }
            if let v = initialShadowOffsetY  { shadowOffsetY  = v }
        }
    }
}
