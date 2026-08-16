// DoodleFormat.swift
// Codable conformances for the .skadoodle file format.
// Handles non-Codable types: Color (encoded as RGBA), CGPoint (as x/y doubles),
// UIImage (as PNG data), and PenType (custom enum with associated value).

import SwiftUI

// MARK: - CodableColor

/// Bridges SwiftUI Color ↔ JSON as four RGBA doubles.
struct CodableColor: Codable, Equatable {
    var r: Double, g: Double, b: Double, a: Double

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.r = Double(r); self.g = Double(g); self.b = Double(b); self.a = Double(a)
    }

    var color: Color { Color(red: r, green: g, blue: b, opacity: a) }
}

// MARK: - DualToneStyle no longer exists as a public concept — the former
// "Dual Tone" sub-styles are now plain flat PenType cases (see PenType's own
// declaration in DrawingEngine.swift). The .style CodingKey below is decode-
// only now, kept solely to read pre-flattening .skadoodle files that used the
// old "dualTone" type + separate style field.

// MARK: - PenType Codable

extension PenType: Codable {
    private enum CodingKeys: String, CodingKey { case type, style }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pencil:      try c.encode("pencil",      forKey: .type)
        case .ink:         try c.encode("ink",         forKey: .type)
        case .brush:       try c.encode("brush",       forKey: .type)
        case .marker:      try c.encode("marker",      forKey: .type)
        case .chalk:       try c.encode("chalk",       forKey: .type)
        case .neon:        try c.encode("neon",        forKey: .type)
        case .spray:       try c.encode("spray",       forKey: .type)
        case .watercolor:  try c.encode("watercolor",  forKey: .type)
        case .dotted:      try c.encode("dotted",      forKey: .type)
        case .calligraphy: try c.encode("calligraphy", forKey: .type)
        case .confetti:    try c.encode("confetti",    forKey: .type)
        case .airbrush:    try c.encode("airbrush",    forKey: .type)
        case .dashed:      try c.encode("dashed",      forKey: .type)
        case .hearts:      try c.encode("hearts",      forKey: .type)
        case .sparkle:     try c.encode("sparkle",     forKey: .type)
        case .splatter:    try c.encode("splatter",    forKey: .type)
        // Former Dual Tone sub-styles — now plain flat cases, each writes its
        // own type string directly. .style key is still declared (below, in
        // CodingKeys) but only ever read now, for decoding pre-flattening
        // .skadoodle files that used the old "dualTone" + separate style field.
        case .gradient:    try c.encode("gradient",    forKey: .type)
        case .split:       try c.encode("split",       forKey: .type)
        case .reactive:    try c.encode("reactive",    forKey: .type)
        case .alternating: try c.encode("alternating", forKey: .type)
        case .braid:       try c.encode("braid",       forKey: .type)
        case .trim:        try c.encode("trim",        forKey: .type)
        case .hairy:       try c.encode("hairy",       forKey: .type)
        case .thorns:      try c.encode("thorns",      forKey: .type)
        case .bubble:      try c.encode("bubble",      forKey: .type)
        case .stars:       try c.encode("stars",       forKey: .type)
        case .tube:        try c.encode("tube",        forKey: .type)
        case .vine:        try c.encode("vine",        forKey: .type)
        case .rainbow:     try c.encode("rainbow",     forKey: .type)
        case .smoke:       try c.encode("smoke",       forKey: .type)
        case .ladder:      try c.encode("ladder",      forKey: .type)
        case .chain:       try c.encode("chain",       forKey: .type)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "ink":        self = .ink
        case "brush":      self = .brush
        case "marker":     self = .marker
        case "chalk":      self = .chalk
        case "neon":       self = .neon
        case "spray":      self = .spray
        case "watercolor": self = .watercolor
        case "dotted":     self = .dotted
        case "calligraphy": self = .calligraphy
        case "confetti":    self = .confetti
        case "airbrush":    self = .airbrush
        case "dashed":      self = .dashed
        case "hearts":      self = .hearts
        case "chevron":     self = .sparkle  // legacy .skadoodle files with old Chevron strokes decode as Sparkle
        case "sparkle":     self = .sparkle
        case "splatter":    self = .splatter
        // Former Dual Tone sub-styles — now their own flat type strings.
        case "gradient":    self = .gradient
        case "split":       self = .split
        case "reactive":    self = .reactive
        case "alternating": self = .alternating
        case "braid":       self = .braid
        case "trim":        self = .trim
        case "hairy":       self = .hairy
        case "thorns":      self = .thorns
        case "bubble":      self = .bubble
        case "stars":       self = .stars
        case "tube":        self = .tube
        case "vine":        self = .vine
        case "rainbow":     self = .rainbow
        case "smoke":       self = .smoke
        case "ladder":      self = .ladder
        case "chain":       self = .chain
        // Legacy: .skadoodle files saved before the Dual Tone flattening used
        // type "dualTone" + a separate "style" field (rawValue like "Gradient",
        // "Split", etc.) — map those old raw strings onto the matching new
        // flat case so old files still decode correctly, never silently reset
        // to Pencil.
        case "dualTone":
            let raw = try c.decode(String.self, forKey: .style)
            switch raw {
            case "Gradient":    self = .gradient
            case "Split":       self = .split
            case "Reactive":    self = .reactive
            case "Alternating": self = .alternating
            case "Braid":       self = .braid
            case "Trim":        self = .trim
            case "Hairy":       self = .hairy
            case "Thorns":      self = .thorns
            case "Bubble":      self = .bubble
            case "Stars":       self = .stars
            case "Tube":        self = .tube
            default:            self = .gradient
            }
        default:           self = .pencil
        }
    }
}

// MARK: - DrawingLine Codable

extension DrawingLine: Codable {
    private enum CodingKeys: String, CodingKey {
        case px, py, widths, color, colorB, lineWidth, isEraser, penType, timestamp, createdBeatIndex
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Separate x/y arrays are more compact than point objects for large arrays.
        try c.encode(points.map { Double($0.x) }, forKey: .px)
        try c.encode(points.map { Double($0.y) }, forKey: .py)
        try c.encode(widths.map { Double($0) },   forKey: .widths)
        try c.encode(CodableColor(color),          forKey: .color)
        try c.encode(CodableColor(colorB),         forKey: .colorB)
        try c.encode(Double(lineWidth),            forKey: .lineWidth)
        try c.encode(isEraser,                     forKey: .isEraser)
        try c.encode(penType,                      forKey: .penType)
        try c.encode(timestamp.timeIntervalSince1970, forKey: .timestamp)
        try c.encodeIfPresent(createdBeatIndex,    forKey: .createdBeatIndex)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let px = try c.decode([Double].self, forKey: .px)
        let py = try c.decode([Double].self, forKey: .py)
        points    = zip(px, py).map { CGPoint(x: $0, y: $1) }
        widths    = try c.decode([Double].self, forKey: .widths).map { CGFloat($0) }
        color     = try c.decode(CodableColor.self, forKey: .color).color
        colorB    = try c.decode(CodableColor.self, forKey: .colorB).color
        lineWidth = CGFloat(try c.decode(Double.self, forKey: .lineWidth))
        isEraser  = try c.decode(Bool.self, forKey: .isEraser)
        penType   = try c.decode(PenType.self, forKey: .penType)
        let ts    = try c.decodeIfPresent(Double.self, forKey: .timestamp)
        timestamp = ts.map { Date(timeIntervalSince1970: $0) } ?? Date(timeIntervalSince1970: 0)
        createdBeatIndex = try c.decodeIfPresent(Int.self, forKey: .createdBeatIndex)
    }
}

// MARK: - Notification Names

// MARK: - DrawingLayer Codable
// Custom (not synthesized) so createdAt can use decodeIfPresent for old files.
// Old files fall back to Date(timeIntervalSince1970: 0); stable sort preserves z-order for them.

extension DrawingLayer: Codable {
    private enum CodingKeys: String, CodingKey { case id, lines, opacity, createdAt }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,        forKey: .id)
        try c.encode(lines,     forKey: .lines)
        try c.encode(opacity,   forKey: .opacity)
        try c.encode(createdAt.timeIntervalSince1970, forKey: .createdAt)
    }

    init(from decoder: Decoder) throws {
        let c   = try decoder.container(keyedBy: CodingKeys.self)
        id      = try c.decode(UUID.self,         forKey: .id)
        lines   = try c.decode([DrawingLine].self, forKey: .lines)
        opacity = (try? c.decode(Double.self,     forKey: .opacity)) ?? 1.0
        let ts  = try c.decodeIfPresent(Double.self, forKey: .createdAt)
        createdAt = ts.map { Date(timeIntervalSince1970: $0) } ?? Date(timeIntervalSince1970: 0)
    }
}

extension Notification.Name {
    static let snoodleReEditEntry = Notification.Name("snoodleReEditEntry")
}

// MARK: - File URL

extension FileManager {
    /// URL for the auto-saved "current session" doodle in the app's Documents folder.
    static var currentSkadoodleURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("current.skadoodle")
    }
}

// MARK: - ChapterBreak

/// A user-placed pause marker in the timelapse video timeline.
/// Holds on the current frame for `holdDuration` seconds at this point in playback.
struct ChapterBreak: Codable, Identifiable {
    var id: UUID = UUID()
    var timestamp: Date               // when the break was placed (for sorting into the event timeline)
    var holdDuration: Double = 3.0    // seconds to hold (rendered as frames in the timelapse)
}

// MARK: - LayerOrderChange

/// Records an explicit user-initiated layer reorder so the timelapse video can reproduce
/// the effect at the right moment in the timeline.
/// When encountered during playback, the composite is rebuilt in the new z-order —
/// e.g. if the user moved a draw layer below a text stamp and then drew behind it,
/// the video shows exactly that: stamp visible, drawing appearing underneath it.
struct LayerOrderChange: Codable, Identifiable {
    var id: UUID = UUID()
    var timestamp: Date           // when the reorder happened
    var layerOrder: [LayerEntry]  // complete new order after this change
}

// MARK: - SkadoodleDocument

/// Top-level serializable snapshot of a complete doodle — everything needed to
/// restore DrawScreen to exactly the state it was in when saved.
struct SkadoodleDocument: Codable {
    var version: Int = 1
    var drawingLayers: [DrawingLayer]
    var placedStamps: [PlacedStamp]
    var layerOrder: [LayerEntry]
    var hiddenLayerIds: [UUID]           // Set<UUID> isn't Codable; store as array
    var canvasColorIndex: Int = 0        // Legacy — kept for backward-compat decode only
    var canvasColorRGBA: CodableColor?   // v2.3+: full RGBA canvas color; preferred over index
    var backgroundImageData: Data?       // JPEG of the background photo, nil if none
    var backgroundOffsetX: Double
    var backgroundOffsetY: Double
    var bgOpacity: Double
    var bgBlur: Double
    var bgBrightness: Double
    var bgSaturation: Double
    var chapterBreaks: [ChapterBreak] = []          // user-placed pause markers for timelapse video
    var layerOrderChanges: [LayerOrderChange] = []  // user-initiated reorder events for timelapse video playback
    // 3.1+: user-set total length (seconds) of the content portion (draw reveal + chapter
    // pauses + stamp fades combined) of the exported timelapse. Does NOT include the fixed
    // 2s finished-doodle hold or the ~4.5s branded outro — those always play after, unaffected,
    // same as a movie's runtime not counting the credits. nil = legacy behavior: draw reveal
    // is a fixed ~10s (~300 frames) regardless of pauses/stamps, exactly as before this field
    // existed. Old .skadoodle files decode this as nil automatically (synthesized Codable
    // treats a missing key on an Optional as absent, not an error).
    var targetContentDurationSeconds: Double? = nil
    // Animated-doodle "Beats" (see Skadoodle_Animation_Spec.md). Empty array
    // = today's exact behavior, no beats ever added — this is the state
    // every doodle saved before this field existed decodes into
    // automatically (synthesized Codable falls back to a property's default
    // value for a missing key), so nothing needs migrating. Stamp-only for
    // now; lines/layerOrder are not beat-aware yet.
    var beats: [Beat] = []
    // v2 per-frame stamp model (see Beat's own doc comment in BeatTween.swift for the full
    // story): once `beats` is non-empty, `placedStamps` above stops meaning "Beat 0's
    // contents" and becomes the stamp identity registry instead — frame 0's own actual
    // presence/state lives here. Empty/absent = same zero-regression path as `beats` being
    // empty; only ever consulted once beats is non-empty (see stamps(atBeat:)).
    var frame0States: [UUID: StampBeatState] = [:]
}

// MARK: - LayerEntry Codable

extension LayerEntry: Codable {
    private enum CodingKeys: String, CodingKey { case type, id }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .drawing(let id): try c.encode("drawing", forKey: .type); try c.encode(id, forKey: .id)
        case .stamp(let id):   try c.encode("stamp",   forKey: .type); try c.encode(id, forKey: .id)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id   = try c.decode(UUID.self,   forKey: .id)
        let type = try c.decode(String.self, forKey: .type)
        self = type == "stamp" ? .stamp(id) : .drawing(id)
    }
}

// MARK: - PlacedStamp Codable

extension PlacedStamp: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, emoji, px, py, size, rotation, opacity
        case flipX, flipY, flipStep
        case customImageId, inlineImageData
        case stampText, fontName, fontStyle, textAlignment
        case textColor, textBgColor, stampWidth, stampHeight
        case snugWidthRatio, snugHeightRatio
        case shadowEnabled, shadowColor, shadowBlur, shadowOffsetX, shadowOffsetY
        case createdAt
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,              forKey: .id)
        try c.encode(emoji,           forKey: .emoji)
        try c.encode(Double(position.x), forKey: .px)
        try c.encode(Double(position.y), forKey: .py)
        try c.encode(Double(size),    forKey: .size)
        try c.encode(rotation,        forKey: .rotation)
        try c.encode(opacity,         forKey: .opacity)
        try c.encode(flipX,           forKey: .flipX)
        try c.encode(flipY,           forKey: .flipY)
        try c.encode(flipStep,        forKey: .flipStep)
        try c.encodeIfPresent(customImageId, forKey: .customImageId)
        try c.encodeIfPresent(inlineImage?.pngData(), forKey: .inlineImageData)
        try c.encodeIfPresent(stampText,    forKey: .stampText)
        try c.encodeIfPresent(fontName,     forKey: .fontName)
        try c.encode(fontStyle,             forKey: .fontStyle)
        try c.encode(textAlignment,         forKey: .textAlignment)
        try c.encode(CodableColor(textColor),   forKey: .textColor)
        try c.encode(CodableColor(textBgColor), forKey: .textBgColor)
        try c.encode(Double(stampWidth),    forKey: .stampWidth)
        try c.encode(Double(stampHeight),   forKey: .stampHeight)
        try c.encode(Double(snugWidthRatio),  forKey: .snugWidthRatio)
        try c.encode(Double(snugHeightRatio), forKey: .snugHeightRatio)
        try c.encode(shadowEnabled,               forKey: .shadowEnabled)
        try c.encode(CodableColor(shadowColor),   forKey: .shadowColor)
        try c.encode(shadowBlur,                  forKey: .shadowBlur)
        try c.encode(shadowOffsetX,               forKey: .shadowOffsetX)
        try c.encode(shadowOffsetY,               forKey: .shadowOffsetY)
        try c.encode(createdAt.timeIntervalSince1970, forKey: .createdAt)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id             = try c.decode(UUID.self,   forKey: .id)
        emoji          = try c.decode(String.self, forKey: .emoji)
        let px         = CGFloat(try c.decode(Double.self, forKey: .px))
        let py         = CGFloat(try c.decode(Double.self, forKey: .py))
        position       = CGPoint(x: px, y: py)
        size           = CGFloat(try c.decode(Double.self, forKey: .size))
        rotation       = try c.decode(Double.self, forKey: .rotation)
        opacity        = try c.decode(Double.self, forKey: .opacity)
        flipX          = try c.decode(Bool.self,   forKey: .flipX)
        flipY          = try c.decode(Bool.self,   forKey: .flipY)
        flipStep       = try c.decode(Int.self,    forKey: .flipStep)
        customImageId  = try c.decodeIfPresent(UUID.self,   forKey: .customImageId)
        if let data    = try c.decodeIfPresent(Data.self,   forKey: .inlineImageData) {
            inlineImage = UIImage(data: data)
        } else {
            inlineImage = nil
        }
        stampText      = try c.decodeIfPresent(String.self, forKey: .stampText)
        fontName       = try c.decodeIfPresent(String.self, forKey: .fontName)
        fontStyle      = try c.decode(String.self, forKey: .fontStyle)
        textAlignment  = try c.decode(String.self, forKey: .textAlignment)
        textColor      = try c.decode(CodableColor.self, forKey: .textColor).color
        textBgColor    = try c.decode(CodableColor.self, forKey: .textBgColor).color
        stampWidth     = CGFloat(try c.decode(Double.self, forKey: .stampWidth))
        stampHeight    = CGFloat(try c.decode(Double.self, forKey: .stampHeight))
        snugWidthRatio  = CGFloat(try c.decode(Double.self, forKey: .snugWidthRatio))
        snugHeightRatio = CGFloat(try c.decode(Double.self, forKey: .snugHeightRatio))
        // Shadow — decodeIfPresent so older .skadoodle files without shadow fields still load
        shadowEnabled  = try c.decodeIfPresent(Bool.self,         forKey: .shadowEnabled)  ?? false
        shadowColor    = (try c.decodeIfPresent(CodableColor.self, forKey: .shadowColor))?.color ?? .black
        shadowBlur     = try c.decodeIfPresent(Double.self,        forKey: .shadowBlur)     ?? 4.0
        shadowOffsetX  = try c.decodeIfPresent(Double.self,        forKey: .shadowOffsetX)  ?? 2.0
        shadowOffsetY  = try c.decodeIfPresent(Double.self,        forKey: .shadowOffsetY)  ?? 2.0
        let ts         = try c.decodeIfPresent(Double.self,        forKey: .createdAt)
        createdAt      = ts.map { Date(timeIntervalSince1970: $0) } ?? Date(timeIntervalSince1970: 0)
    }
}

// MARK: - StampBeatState / Beat Codable
//
// StampBeatState (BeatTween.swift) holds a CGPoint, which — like PlacedStamp's
// position above — is not natively Codable in this codebase, so it's broken
// into x/y doubles the same way.

extension StampBeatState: Codable {
    private enum CodingKeys: String, CodingKey {
        case px, py, size, rotation, opacity, flipX, flipY
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Double(position.x), forKey: .px)
        try c.encode(Double(position.y), forKey: .py)
        try c.encode(Double(size),       forKey: .size)
        try c.encode(rotation,           forKey: .rotation)
        try c.encode(opacity,            forKey: .opacity)
        try c.encode(flipX,              forKey: .flipX)
        try c.encode(flipY,              forKey: .flipY)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let px = CGFloat(try c.decode(Double.self, forKey: .px))
        let py = CGFloat(try c.decode(Double.self, forKey: .py))
        position = CGPoint(x: px, y: py)
        size     = CGFloat(try c.decode(Double.self, forKey: .size))
        rotation = try c.decode(Double.self, forKey: .rotation)
        opacity  = try c.decode(Double.self, forKey: .opacity)
        flipX    = try c.decode(Bool.self,   forKey: .flipX)
        flipY    = try c.decode(Bool.self,   forKey: .flipY)
    }
}

extension Beat: Codable {
    // Manual, not synthesized: Codable synthesis only fires when the
    // conformance is declared in the same file as the type itself (see
    // LayerEntry above, and StampTools.swift/DrawingEngine.swift generally —
    // type definitions live in their "home" file, Codable conformance lives
    // here). Beat is defined in BeatTween.swift, so this has to be explicit.
    // newStamps (v1 delta model) intentionally dropped — v2's stampStates alone is now a
    // beat's complete, self-contained membership. Any same-day test doodle saved under the
    // old shape simply has its newStamps key ignored on decode (decoder only reads keys
    // listed in CodingKeys); not treated as data worth migrating, since Beats is same-session
    // experimental data, not shipped.
    private enum CodingKeys: String, CodingKey { case id, duration, stampStates }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,          forKey: .id)
        try c.encode(duration,    forKey: .duration)
        try c.encode(stampStates, forKey: .stampStates)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decode(UUID.self, forKey: .id)
        duration    = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 1.0
        stampStates = try c.decodeIfPresent([UUID: StampBeatState].self, forKey: .stampStates) ?? [:]
    }
}
