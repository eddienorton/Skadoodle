import Foundation
import Speech
import AVFoundation
import Combine

/// Minimal, always-on-while-active spoken command listener for hands-free drawing controls.
///
/// v1 scope, per Eddie's explicit call (see CLAUDE.md): prove out whether voice commands are
/// worth pursuing at all before investing in anything fancier — fuzzy phrase matching, true
/// AI interpretation of loose speech, etc. Exact-word matching only, on purpose.
///
/// Fully on-device recognition (`recognitionRequest.requiresOnDeviceRecognition = true`) — no
/// audio or transcribed text ever leaves the device, no network dependency, no per-use cost.
@MainActor
final class VoiceCommandManager: NSObject, ObservableObject {

    /// Fixed v1 vocabulary. Each entry: the exact phrase to listen for, and the command
    /// token handed back via `onCommand`. DrawScreen owns what each token actually does —
    /// this class only knows how to recognize speech and match it against this list.
    static let commandWords: [String: String] = [
        "undo": "undo",
        "red": "red",
        "read": "red",  // homophone — SFSpeechRecognizer favors "read" over "red" in practice
        "blue": "blue",
        "green": "green",
        "black": "black",
        "yellow": "yellow",
        // Rest of the real 24-color app palette (paletteColors, DrawingEngine.swift) — same
        // one the pen/canvas color pickers already use, mirrored exactly rather than inventing
        // voice-only colors. "dark X"/"light X" phrases are longer than their plain-color
        // counterpart, so sortedCommandWords' longest-first order already protects them (same
        // mechanism that protects "pencil" from "pen").
        "white": "white",
        "orange": "orange",
        "purple": "purple",
        "light blue": "lightBlue",
        "brown": "brown",
        "flesh": "flesh",
        "gray": "gray",
        "pink": "pink",
        "violet": "violet",
        "teal": "teal",
        "dark teal": "darkTeal",
        "forest green": "forestGreen",
        "lime": "lime",
        "navy": "navy",
        "maroon": "maroon",
        "gold": "gold",
        "dark gold": "darkGold",
        "dark gray": "darkGray",
        "light gray": "lightGray",
        "thicker": "thicker",
        "thinner": "thinner",
        "new layer": "newLayer",
        "top layer": "topLayer",
        "bottom layer": "bottomLayer",
        // Synonym phrasings for the same two topLayer/bottomLayer actions above — "level" as
        // an alternate word for "layer", plus reordered/"up"-"down" phrasings. Deliberately
        // all fire the SAME token as their "layer" counterpart, not new behavior.
        "top level": "topLayer",
        "level top": "topLayer",
        "level up": "topLayer",
        "up level": "topLayer",
        "bottom level": "bottomLayer",
        "level bottom": "bottomLayer",
        "level down": "bottomLayer",
        "down level": "bottomLayer",
        // Eddie's ask: the ones you'd actually reach for without the palette even open —
        // "front"/"top" for "draw on top of everything" (topLayer), "back"/"bottom" for the
        // opposite (bottomLayer). "front"/"back" freed up by renaming Stamps' Order versions
        // to "stamp front"/"stamp back" below (see that entry's comment) — global uniqueness
        // means only one side could keep the bare word, and Layers is the priority right now.
        "front": "topLayer",
        "top": "topLayer",
        "back": "bottomLayer",
        "bottom": "bottomLayer",
        // "Move one step" synonyms for the existing moveLayerUp/moveLayerDown ("move up"/"move
        // down" below still work unchanged) — Eddie's own wording for "front/back by one",
        // distinct from Move Front/Move Back (moveLayerFront/moveLayerBack), which jump all
        // the way to the extreme.
        "one front": "moveLayerUp",
        "one back": "moveLayerDown",
        // Step/jump reorder for the current DRAWING layer (as opposed to Stamps' own Forward/
        // Backward, which reorder a selected STAMP) — "move" prefix specifically because bare
        // "front"/"back" now mean topLayer/bottomLayer (above) and bare "up" is tree-nav;
        // "move X" is a distinct phrase from all of them, no collision.
        "move front": "moveLayerFront",
        "move back": "moveLayerBack",
        "move up": "moveLayerUp",
        "move down": "moveLayerDown",
        // Open/close the REAL layers palette UI (showLayersPanel) — distinct from bare
        // "layers", which shows the voice discovery readout, not the actual on-screen panel.
        "open layers": "openLayers",
        "close layers": "closeLayers",
        // Pure SELECTION — changes which layer is current (where the next stroke/stamp
        // lands), same as tapping a chip in the real panel. Distinct from Move Up/Down/Front/
        // Back above, which reorder the selected layer's actual stack position — these don't
        // move anything, just change what's targeted. Can't reuse "Top Layer"/"Bottom Layer"
        // wording — those already mean "create a new layer at the extreme," a different action.
        "select up": "selectUp",
        "select down": "selectDown",
        "select top": "selectTop",
        "select bottom": "selectBottom",
        // "Highlight" synonyms — Eddie's own suggested wording ("hilite"), reads more clearly
        // distinct from "Move" than "Select" does on its own. Spelled the real, standard way
        // here rather than the shorthand "hilite" — SFSpeechRecognizer transcribes what you
        // say phonetically to real English words/phrases, so saying "hilite" (or "hilight")
        // comes out as "highlight" in the transcript every time, same class of mismatch as
        // "pencil" -> "pen". A dictionary key spelled "hilite" could never actually match real
        // speech, so it's not kept alongside this as a dead alternative.
        "highlight up": "selectUp",
        "highlight down": "selectDown",
        "highlight top": "selectTop",
        "highlight bottom": "selectBottom",
        // Rest of the real per-layer-chip actions (the "···" menu + swipe-to-delete in the
        // real panel) — all act on whichever DRAWING layer is currently selected
        // (userSelectedLayerId). Delete/Hide/Show bared down per Eddie's ask — freed up by
        // renaming the words that used to collide with them: Stamps' bare "Delete" is now
        // "delete stamp" (see that entry's comment), and Hide All/Show All/Hide Others/Show
        // Others below are reordered to lead with "all"/"others" instead of "hide"/"show" —
        // without that reorder, saying "hide all" would misfire bare "hide" the instant
        // "hide" alone is heard (matching's whole-utterance loop fires on the FIRST partial
        // that matches ANY phrase, before "all" ever arrives) — same race class as the
        // original "delete layer" bug, just one word shorter this time.
        "delete": "deleteLayer",
        "hide": "hideLayer",
        "show": "showLayer",
        "layer duplicate": "duplicateLayer",
        "layer extract": "extractLayer",
        // Bulk visibility — span every layerOrder entry (drawing layers AND stamps, same as
        // hiddenLayerIds itself already does), not just the selected one. Reordered (see
        // comment above) so bare Hide/Show could go to the single-item actions instead.
        "all show": "showAll",
        "all hide": "hideAll",
        "others hide": "hideOthers",
        "others show": "showOthers",
        // Opacity — "opaque"/"transparent" bare words are already Background's (bgOpacity),
        // so these need the "layer" qualifier to stay distinct; steps the SELECTED layer's own
        // opacity directly rather than opening the real Opacity sheet, same "step, don't open a
        // manual UI" choice already made for Background's sliders.
        "layer opaque": "layerOpaque",
        "layer transparent": "layerTransparent",
        // "eraser"/"pen" retired — "pen" turned out to be exactly what SFSpeechRecognizer
        // kept hearing "pencil" collapse into (same class of thing as "red" -> "read"), and
        // unlike that case there's no way to alias around it since "pen" already meant
        // something else. Longer, more distinct phrases instead — Eddie's call.
        "eraser on": "eraserOn",
        "eraser off": "eraserOff",
        // Mirrors the real toolbar "Clear" button 1:1, including its own conditional
        // behavior — see handleVoiceCommand's "clear" case for the full logic (DrawScreen.swift).
        "clear": "clear",
        // Pen *style* words — a handful to get a feel for the concept, not the full PenType
        // list. Token == phrase, same convention as color words. Grouped into Basic/Paint/
        // Pattern below (VoiceMenuCategory) — the app's own real PenCategory tabs from
        // PenStudioSheet, not an invented voice-only grouping.
        "pencil": "pencil",
        "ink": "ink",
        "marker": "marker",
        "neon": "neon",
        "hairy": "hairy",
        "vine": "vine",
        // Paint tab had no voice pen yet — brush is the simplest single-color one (no colorB
        // plumbing needed, unlike hairy/vine which are dual-tone pens under the hood).
        "brush": "brush",
        // Rest of the real pen list (PenStudioSheet.penCategories, DrawScreen.swift) — every
        // remaining PenType case, grouped the same way the real tabs already group them.
        // Dual-tone ones (colorB) need no extra plumbing — setVoicePenType already carries
        // through whatever colorB is currently set, same as hairy/vine already do.
        "chalk": "chalk",
        "calligraphy": "calligraphy",
        "gradient": "gradient",
        "alternating": "alternating",
        "reactive": "reactive",
        "rainbow": "rainbow",
        "watercolor": "watercolor",
        "spray": "spray",
        "airbrush": "airbrush",
        "smoke": "smoke",
        "split": "split",
        "trim": "trim",
        "tube": "tube",
        "braid": "braid",
        "thorns": "thorns",
        "ladder": "ladder",
        "chain": "chain",
        "splatter": "splatter",
        "confetti": "confetti",
        "hearts": "hearts",
        "sparkle": "sparkle",
        "dotted": "dotted",
        "dashed": "dashed",
        "bubble": "bubble",
        "stars": "stars",
        // Menu/category words — Eddie's discoverability concept: say a category name, see a
        // temporary on-screen list of the leaf words inside it (like opening a menu to see
        // what a hotkey is before you've memorized it). These are purely a discovery aid —
        // every leaf word above already works standalone, said directly, with no category
        // word required. See VoiceMenuCategory below and DrawScreen.handleVoiceCommand.
        //
        // Originally "pen colors"/"pen styles" — Eddie reported SFSpeechRecognizer struggled
        // with it, usually hearing just "pen"/"pens" instead. Shortened to single words.
        // "colors" is ambiguous with a hypothetical future "background colors" category —
        // deliberately deferred (Eddie's call: "we will deal with the background colors
        // later") rather than solved preemptively.
        "colors": "menuColors",
        "styles": "menuStyles",
        // Styles' own sub-categories (first 3-tier part of the tree: Styles -> a style
        // category -> individual pens). Independently reachable standalone, same as every
        // other category word — saying "basic" cuts straight there without needing to say
        // "styles" first.
        "basic": "menuStylesBasic",
        "paint": "menuStylesPaint",
        "pattern": "menuStylesPattern",
        "layers": "menuLayers",
        "tools": "menuTools",
        "misc": "menuMisc",
        // Tree navigation, not a category word or a leaf command — handled specially in
        // DrawScreen.handleVoiceCommand (checked before the categorized-token guard). Steps
        // the currently-displayed category up to its parent (e.g. Styles -> Tools), or shows
        // Tools if nothing/already-root is displayed. Safe from "up level"/"level up" (topLayer
        // synonyms) since sortedCommandWords checks longer phrases first.
        "up": "up",
        "go up": "up",
        "last": "up",
        // Stamps — all act on whichever stamp is currently SELECTED on canvas (tapped) —
        // voice doesn't pick the stamp itself, only manipulates one already selected. Every
        // action mirrors a real, existing StampMagicMenu button 1:1 (DrawScreen.swift), not
        // invented behavior. No collisions with anything above, so all bare single words —
        // no category prefix needed (see CLAUDE.md's Stamps/Background entry for why).
        "stamps": "menuStamps",
        // Transform/Order are Stamps' own sub-categories (see VoiceMenuCategory below) — these
        // two words were missed when the category tree was first built: the tokens existed as
        // tappable entries, but with no spoken phrase actually mapped to them, saying "transform"
        // or "order" matched nothing at all. Confirmed via a real device log (heard "transform"/
        // "order" clearly, no MATCHED line for either, session timed out).
        "transform": "menuStampsTransform",
        "order": "menuStampsOrder",
        "flip": "flip",
        "rotate": "rotate",
        "bigger": "bigger",
        "smaller": "smaller",
        "forward": "forward",
        "backward": "backward",
        // Renamed from bare "front"/"back" — Eddie's ask reassigned those two words to Layers
        // (draw-on-top / draw-on-bottom, see the Layers section above), and this is a flat,
        // globally-unique-phrase list, so only one side can keep the bare word. Layers is the
        // stated priority right now; Stamps keeps working, just needs the extra word to reach
        // it by voice. Tapping the "Front"/"Back" items in the Stamps > Order menu is
        // unaffected either way — taps dispatch straight to the token, not through this list.
        "stamp front": "front",
        "stamp back": "back",
        // Renamed from bare "delete" — Eddie's ask reassigned that word to Layers (see the
        // Layers section above), same one-side-keeps-it tradeoff as front/back above.
        "delete stamp": "delete",
        "duplicate": "duplicate",
        // SFSpeechRecognizer mishears "duplicate" as "dupe" (confirmed via device log), and
        // "dupe" happens to contain "up" as a literal substring — without this entry, saying
        // "duplicate" would get transcribed as "dupe" and then incorrectly fire the tree-nav
        // "up" command instead (same class of bug as "pencil" -> "pen"). "dupe" (4 chars) sorts
        // ahead of "up" (2 chars) in sortedCommandWords' longest-first order, so this wins.
        "dupe": "duplicate",
        // Mirrors the real stamp/draw mode toggle button — voice-only entry, no "close stamps"
        // requested (unlike Layers' open/close pair), so only the one direction is wired up.
        "open stamps": "openStamps",
        // Background — mirrors BackgroundEditorView's real sliders (bgOpacity/bgBlur/
        // bgBrightness/bgSaturation) as stepped nudges, same pattern as thicker/thinner.
        // Distinct natural words per slider instead of reusable "more"/"less" — three sliders
        // can't share one "more" as a global phrase, and these read more naturally anyway.
        "background": "menuBackground",
        "opaque": "opaque",
        "transparent": "transparent",
        "blurrier": "blurrier",
        "clearer": "clearer",
        "brighter": "brighter",
        "darker": "darker",
        "vivid": "vivid",
        "dull": "dull",
        "remove": "removeBackground",
        "camera roll": "cameraRoll",
    ]

    /// One entry per option within a category — display text plus a token. Two kinds, told
    /// apart by whether that token also happens to be a key in voiceMenuCategories below:
    /// a LEAF (token is a real, independently-firing command like "marker") or a nested
    /// SUB-CATEGORY reference (token is another category's own key, e.g. "menuColors") —
    /// arbitrary tree depth this way, per Eddie's ask, without needing a separate item type.
    /// Sub-category items reuse that category's own self-mapping in tokenToCategoryKey below,
    /// so saying "colors" always cuts straight to Colors directly, whether said standalone or
    /// as one of Tools' own listed items — never "belongs to" whichever parent references it.
    struct VoiceMenuItem: Equatable {
        let display: String
        let token: String
    }

    /// One entry per menu/category word above. Every item's `token` is one of the real,
    /// independently-firing command tokens elsewhere in this file (e.g. "marker") — items
    /// are display groupings on top of those, not a separate matching path.
    struct VoiceMenuCategory: Equatable {
        let name: String
        let items: [VoiceMenuItem]
    }
    static let voiceMenuCategories: [String: VoiceMenuCategory] = [
        // Full real palette now (paletteColors, DrawingEngine.swift) — order matches that
        // array's own index order, not alphabetical, so the voice list reads the same way the
        // actual color picker grid does.
        "menuColors": VoiceMenuCategory(name: "Colors", items: [
            VoiceMenuItem(display: "Black", token: "black"),
            VoiceMenuItem(display: "White", token: "white"),
            VoiceMenuItem(display: "Red", token: "red"),
            VoiceMenuItem(display: "Orange", token: "orange"),
            VoiceMenuItem(display: "Yellow", token: "yellow"),
            VoiceMenuItem(display: "Green", token: "green"),
            VoiceMenuItem(display: "Blue", token: "blue"),
            VoiceMenuItem(display: "Purple", token: "purple"),
            VoiceMenuItem(display: "Light Blue", token: "lightBlue"),
            VoiceMenuItem(display: "Brown", token: "brown"),
            VoiceMenuItem(display: "Flesh", token: "flesh"),
            VoiceMenuItem(display: "Gray", token: "gray"),
            VoiceMenuItem(display: "Pink", token: "pink"),
            VoiceMenuItem(display: "Violet", token: "violet"),
            VoiceMenuItem(display: "Teal", token: "teal"),
            VoiceMenuItem(display: "Dark Teal", token: "darkTeal"),
            VoiceMenuItem(display: "Forest Green", token: "forestGreen"),
            VoiceMenuItem(display: "Lime", token: "lime"),
            VoiceMenuItem(display: "Navy", token: "navy"),
            VoiceMenuItem(display: "Maroon", token: "maroon"),
            VoiceMenuItem(display: "Gold", token: "gold"),
            VoiceMenuItem(display: "Dark Gold", token: "darkGold"),
            VoiceMenuItem(display: "Dark Gray", token: "darkGray"),
            VoiceMenuItem(display: "Light Gray", token: "lightGray"),
        ]),
        // Styles is now a mid-tier category, not a flat pen list — its items are 3
        // SUB-CATEGORY references (see VoiceMenuItem doc comment), matching the app's own
        // real PenCategory tabs from PenStudioSheet (Basic/Paint/Pattern), not an invented
        // voice-only grouping. Individual pens now live one level deeper, in whichever of
        // the three sub-categories below actually holds them.
        "menuStyles": VoiceMenuCategory(name: "Styles", items: [
            VoiceMenuItem(display: "Basic", token: "menuStylesBasic"),
            VoiceMenuItem(display: "Paint", token: "menuStylesPaint"),
            VoiceMenuItem(display: "Pattern", token: "menuStylesPattern"),
        ]),
        // Full real pen lists now — matches PenStudioSheet.penCategories exactly, same order.
        "menuStylesBasic": VoiceMenuCategory(name: "Basic", items: [
            VoiceMenuItem(display: "Pencil", token: "pencil"),
            VoiceMenuItem(display: "Ink", token: "ink"),
            VoiceMenuItem(display: "Marker", token: "marker"),
            VoiceMenuItem(display: "Chalk", token: "chalk"),
            VoiceMenuItem(display: "Calligraphy", token: "calligraphy"),
            VoiceMenuItem(display: "Neon", token: "neon"),
            VoiceMenuItem(display: "Gradient", token: "gradient"),
            VoiceMenuItem(display: "Alternating", token: "alternating"),
            VoiceMenuItem(display: "Reactive", token: "reactive"),
            VoiceMenuItem(display: "Rainbow", token: "rainbow"),
        ]),
        "menuStylesPaint": VoiceMenuCategory(name: "Paint", items: [
            VoiceMenuItem(display: "Brush", token: "brush"),
            VoiceMenuItem(display: "Watercolor", token: "watercolor"),
            VoiceMenuItem(display: "Spray", token: "spray"),
            VoiceMenuItem(display: "Airbrush", token: "airbrush"),
            VoiceMenuItem(display: "Smoke", token: "smoke"),
            VoiceMenuItem(display: "Split", token: "split"),
            VoiceMenuItem(display: "Trim", token: "trim"),
            VoiceMenuItem(display: "Tube", token: "tube"),
        ]),
        "menuStylesPattern": VoiceMenuCategory(name: "Pattern", items: [
            VoiceMenuItem(display: "Braid", token: "braid"),
            VoiceMenuItem(display: "Hairy", token: "hairy"),
            VoiceMenuItem(display: "Thorns", token: "thorns"),
            VoiceMenuItem(display: "Vine", token: "vine"),
            VoiceMenuItem(display: "Ladder", token: "ladder"),
            VoiceMenuItem(display: "Chain Link", token: "chain"),
            VoiceMenuItem(display: "Splatter", token: "splatter"),
            VoiceMenuItem(display: "Confetti", token: "confetti"),
            VoiceMenuItem(display: "Hearts", token: "hearts"),
            VoiceMenuItem(display: "Sparkle", token: "sparkle"),
            VoiceMenuItem(display: "Dotted", token: "dotted"),
            VoiceMenuItem(display: "Dashed", token: "dashed"),
            VoiceMenuItem(display: "Bubble", token: "bubble"),
            VoiceMenuItem(display: "Stars", token: "stars"),
        ]),
        "menuLayers": VoiceMenuCategory(name: "Layers", items: [
            VoiceMenuItem(display: "New Layer", token: "newLayer"),
            VoiceMenuItem(display: "Front", token: "topLayer"),
            VoiceMenuItem(display: "Back", token: "bottomLayer"),
            VoiceMenuItem(display: "Highlight Up", token: "selectUp"),
            VoiceMenuItem(display: "Highlight Down", token: "selectDown"),
            VoiceMenuItem(display: "Highlight Top", token: "selectTop"),
            VoiceMenuItem(display: "Highlight Bottom", token: "selectBottom"),
            VoiceMenuItem(display: "Move Front", token: "moveLayerFront"),
            VoiceMenuItem(display: "Move Back", token: "moveLayerBack"),
            VoiceMenuItem(display: "Move Up", token: "moveLayerUp"),
            VoiceMenuItem(display: "Move Down", token: "moveLayerDown"),
            VoiceMenuItem(display: "Delete", token: "deleteLayer"),
            VoiceMenuItem(display: "Hide", token: "hideLayer"),
            VoiceMenuItem(display: "Show", token: "showLayer"),
            VoiceMenuItem(display: "All Hide", token: "hideAll"),
            VoiceMenuItem(display: "All Show", token: "showAll"),
            VoiceMenuItem(display: "Others Hide", token: "hideOthers"),
            VoiceMenuItem(display: "Others Show", token: "showOthers"),
            VoiceMenuItem(display: "Layer Opaque", token: "layerOpaque"),
            VoiceMenuItem(display: "Layer Transparent", token: "layerTransparent"),
            VoiceMenuItem(display: "Layer Duplicate", token: "duplicateLayer"),
            VoiceMenuItem(display: "Layer Extract", token: "extractLayer"),
            VoiceMenuItem(display: "Open Layers", token: "openLayers"),
            VoiceMenuItem(display: "Close Layers", token: "closeLayers"),
        ]),
        // Everything that isn't Colors/Styles/Layers/a category itself. Originally lived
        // directly under "Tools" — moved into its own category per Eddie's restructure:
        // Tools became the root of the whole tree, Misc holds what doesn't have a home yet.
        "menuMisc": VoiceMenuCategory(name: "Misc", items: [
            VoiceMenuItem(display: "Undo", token: "undo"),
            VoiceMenuItem(display: "Thicker", token: "thicker"),
            VoiceMenuItem(display: "Thinner", token: "thinner"),
            VoiceMenuItem(display: "Eraser On", token: "eraserOn"),
            VoiceMenuItem(display: "Eraser Off", token: "eraserOff"),
            VoiceMenuItem(display: "Clear", token: "clear"),
        ]),
        // Root of the whole tree — Eddie's ask: "we need a top category that holds all other
        // categories... you should be able to get to anywhere from the tools." Its items are
        // all SUB-CATEGORY references (see VoiceMenuItem doc comment), not leaf commands —
        // saying "tools" shows this list; saying any item in it (e.g. "colors") drills
        // straight into that category directly, exactly as if said standalone, not just
        // highlighted within Tools' own list. Stamps deliberately not added yet — Eddie's own
        // scoping call, proof of concept still being validated, revisit once further along.
        "menuTools": VoiceMenuCategory(name: "Tools", items: [
            VoiceMenuItem(display: "Colors", token: "menuColors"),
            VoiceMenuItem(display: "Styles", token: "menuStyles"),
            VoiceMenuItem(display: "Layers", token: "menuLayers"),
            VoiceMenuItem(display: "Stamps", token: "menuStamps"),
            VoiceMenuItem(display: "Background", token: "menuBackground"),
            VoiceMenuItem(display: "Misc", token: "menuMisc"),
        ]),
        // Acts on whichever stamp is currently selected on canvas — every leaf action mirrors
        // a real StampMagicMenu button (DrawScreen.swift) 1:1. Transform/Order are their own
        // sub-categories purely for discovery/organization — every leaf word inside them is
        // still a bare, independently-unique word (Flip/Rotate/etc.), same as everywhere else.
        "menuStamps": VoiceMenuCategory(name: "Stamps", items: [
            VoiceMenuItem(display: "Open Stamps", token: "openStamps"),
            VoiceMenuItem(display: "Transform", token: "menuStampsTransform"),
            VoiceMenuItem(display: "Order", token: "menuStampsOrder"),
            VoiceMenuItem(display: "Delete Stamp", token: "delete"),
            VoiceMenuItem(display: "Duplicate", token: "duplicate"),
        ]),
        "menuStampsTransform": VoiceMenuCategory(name: "Transform", items: [
            VoiceMenuItem(display: "Flip", token: "flip"),
            VoiceMenuItem(display: "Rotate", token: "rotate"),
            VoiceMenuItem(display: "Bigger", token: "bigger"),
            VoiceMenuItem(display: "Smaller", token: "smaller"),
        ]),
        "menuStampsOrder": VoiceMenuCategory(name: "Order", items: [
            VoiceMenuItem(display: "Forward", token: "forward"),
            VoiceMenuItem(display: "Backward", token: "backward"),
            VoiceMenuItem(display: "Stamp Front", token: "front"),
            VoiceMenuItem(display: "Stamp Back", token: "back"),
        ]),
        // Mirrors BackgroundEditorView's real sliders as stepped nudges (same pattern as
        // Thicker/Thinner) plus Remove (mirrors the real "Clear Background" action) and
        // Camera Roll (opens the real background photo picker — you still tap the photo).
        "menuBackground": VoiceMenuCategory(name: "Background", items: [
            VoiceMenuItem(display: "Opaque", token: "opaque"),
            VoiceMenuItem(display: "Transparent", token: "transparent"),
            VoiceMenuItem(display: "Blurrier", token: "blurrier"),
            VoiceMenuItem(display: "Clearer", token: "clearer"),
            VoiceMenuItem(display: "Brighter", token: "brighter"),
            VoiceMenuItem(display: "Darker", token: "darker"),
            VoiceMenuItem(display: "Vivid", token: "vivid"),
            VoiceMenuItem(display: "Dull", token: "dull"),
            VoiceMenuItem(display: "Remove", token: "removeBackground"),
            VoiceMenuItem(display: "Camera Roll", token: "cameraRoll"),
        ]),
    ]

    /// Reverse lookup: any categorized token (a bare category word OR one of its items) ->
    /// the category key it belongs to. Category words map to themselves, so looking up
    /// "menuStyles" resolves to its own category with no specific item to highlight.
    ///
    /// Two passes, order matters. Pass 1: every category maps to itself — this must always
    /// win, since a category (e.g. Colors) should always resolve to itself directly, never to
    /// some OTHER category that merely lists it as one of ITS OWN items (e.g. Tools listing
    /// Colors as a sub-category). Pass 2 only fills in genuine LEAF items (skipping any item
    /// whose token is itself a category key — those are sub-category references, already
    /// correctly handled by pass 1, and must never be overwritten by it).
    static let tokenToCategoryKey: [String: String] = {
        var map: [String: String] = [:]
        for key in voiceMenuCategories.keys { map[key] = key }
        for (key, category) in voiceMenuCategories {
            for item in category.items where voiceMenuCategories[item.token] == nil {
                map[item.token] = key
            }
        }
        return map
    }()

    /// Reverse lookup for "up": child category key -> parent category key, built from
    /// whichever OTHER category lists it as a sub-category item (e.g. "menuStyles" ->
    /// "menuTools", since Tools' items include a reference to Styles). "menuTools" itself
    /// has no entry — it's the root, saying "up" while there just re-shows Tools.
    static let categoryParent: [String: String] = {
        var map: [String: String] = [:]
        for (key, category) in voiceMenuCategories {
            for item in category.items where voiceMenuCategories[item.token] != nil {
                map[item.token] = key
            }
        }
        return map
    }()

    /// Sorted longest-phrase-first. "pencil" contains "pen" as a literal prefix — with plain
    /// unordered Dictionary iteration, saying "pencil" could match either entry depending on
    /// iteration order, unpredictably firing the wrong command. Checking longer/more-specific
    /// phrases first guarantees "pencil" wins over "pen" whenever both would match, and
    /// generally protects against the same class of bug for any future word that happens to
    /// be a prefix of another.
    private static let sortedCommandWords: [(phrase: String, token: String)] =
        commandWords.sorted { $0.key.count > $1.key.count }.map { (phrase: $0.key, token: $0.value) }

    @Published var isListening: Bool = false
    @Published var lastHeardText: String = ""
    @Published var authorizationDenied: Bool = false
    /// Set only when a command phrase actually MATCHES and fires — distinct from
    /// lastHeardText, which is raw live transcription (often partial/noisy). This is the
    /// clear "yes, that registered" confirmation Eddie asked for, separate from "here's
    /// roughly what the mic is picking up."
    @Published var lastFiredDisplay: String = ""
    /// Set true when a session ends (silence timeout, final result, or the max-duration
    /// safety net below) and SOMETHING was heard but never matched a command this session.
    /// Reset false at the start of every new session. Lets DrawScreen show a clear "Not
    /// recognized" instead of just silently doing nothing.
    @Published var showNotRecognized: Bool = false

    /// Called on the main actor with the matched command token (e.g. "blue", "undo").
    var onCommand: ((String) -> Void)?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// Guards against the same utterance re-firing a command multiple times as more partial
    /// results stream in for the same phrase (e.g. hearing "blue" fire once, not again on
    /// every subsequent partial result that still contains "blue").
    private var lastFiredPhrase: String?
    /// True once THIS session has received any actual transcription. lastHeardText itself
    /// deliberately persists across sessions (so the display doesn't blank between restarts),
    /// but that means checking "!lastHeardText.isEmpty" to detect a real, fresh "unrecognized"
    /// case is wrong — it'd still be true from an OLD session that already succeeded, falsely
    /// flagging the next quiet session as unrecognized. This is scoped per-session instead.
    private var heardAnythingThisSession = false

    /// Bumped every time a new recognition session starts. Each session's result/error
    /// callbacks capture the token they were started with and check it against the current
    /// value before doing anything — this stops a stray callback from an already-canceled
    /// session (which can still fire *after* a new session has started) from triggering a
    /// second, overlapping restart. Without this, one real "no speech" pause could cascade
    /// into a runaway restart loop that starves the mic of any chance to hear real speech.
    private var sessionToken = 0
    /// Prevents scheduling more than one pending restart at a time.
    private var restartScheduled = false
    /// Hard ceiling on one session's length, independent of silence detection — see the doc
    /// comment at its call site in beginListening() for why this exists.
    private let maxSessionDuration: TimeInterval = 15

    // TEMP timing instrumentation — answers "where does the 1-2s latency actually go."
    // Remove once we've got real numbers and decided whether/how to optimize.
    private var sessionSetupStart: CFAbsoluteTime = 0
    private var sessionListeningStart: CFAbsoluteTime = 0
    private var loggedFirstResultThisSession = false

    func start() {
        print("[voicecmd] start() called, isListening=\(isListening)")
        guard !isListening else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                guard let self else { return }
                print("[voicecmd] speech auth status: \(authStatus.rawValue) (3 = authorized)")
                guard authStatus == .authorized else {
                    self.authorizationDenied = true
                    return
                }
                // Older, universally-available permission API (works regardless of deployment
                // target) — functionally identical to the newer AVAudioApplication equivalent.
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        print("[voicecmd] mic permission granted: \(granted)")
                        guard granted else { self.authorizationDenied = true; return }
                        self.beginListening()
                    }
                }
            }
        }
    }

    func stop() {
        isListening = false
        sessionToken += 1  // invalidates any still-in-flight callback from the last session
        restartScheduled = false
        teardownAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        print("[voicecmd] stopped")
    }

    private func teardownAudio() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }

    private func beginListening() {
        sessionSetupStart = CFAbsoluteTimeGetCurrent()
        loggedFirstResultThisSession = false
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            print("[voicecmd] beginListening: speechRecognizer unavailable (nil=\(speechRecognizer == nil), isAvailable=\(speechRecognizer?.isAvailable ?? false))")
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("[voicecmd] beginListening: AVAudioSession setup failed: \(error)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // On-device only — no audio/text leaves the device, no network dependency, no cost.
        request.requiresOnDeviceRecognition = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            print("[voicecmd] beginListening: audioEngine.start() failed: \(error)")
            return
        }

        isListening = true
        lastFiredPhrase = nil
        showNotRecognized = false
        heardAnythingThisSession = false
        sessionToken += 1
        let myToken = sessionToken
        restartScheduled = false
        sessionListeningStart = CFAbsoluteTimeGetCurrent()
        let setupMs = Int((sessionListeningStart - sessionSetupStart) * 1000)
        print("[voicecmd] listening started (session #\(myToken)) — audio setup took \(setupMs)ms")

        // Safety net for Eddie's report: a phone call (or any other audio-session disruption)
        // can leave a session receiving neither a real result nor an error indefinitely — the
        // normal restart path only fires from inside those callbacks, so if neither ever
        // comes, the mic just keeps recording forever ("it recorded everything I just said...
        // now it's stuck"). This forces a restart after a hard ceiling regardless of what the
        // recognizer is doing, independent of the normal silence-timeout path. Same
        // stale-token guard as everywhere else — a no-op if this session already restarted
        // normally before the timer fires.
        DispatchQueue.main.asyncAfter(deadline: .now() + maxSessionDuration) { [weak self] in
            guard let self, myToken == self.sessionToken, self.isListening else { return }
            print("[voicecmd] session #\(myToken) hit \(Int(self.maxSessionDuration))s max duration — forcing restart")
            self.markUnrecognizedIfNeeded()
            self.restartRecognition()
        }

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor in
                // Ignore callbacks from a session that's already been superseded — this is
                // the fix for the restart storm (see `sessionToken` doc comment above).
                guard myToken == self.sessionToken else {
                    print("[voicecmd] ignoring stale callback from session #\(myToken) (current is #\(self.sessionToken))")
                    return
                }
                if let result {
                    let text = result.bestTranscription.formattedString.lowercased()
                    self.lastHeardText = text
                    if !text.isEmpty { self.heardAnythingThisSession = true }
                    if !self.loggedFirstResultThisSession {
                        self.loggedFirstResultThisSession = true
                        let ms = Int((CFAbsoluteTimeGetCurrent() - self.sessionListeningStart) * 1000)
                        print("[voicecmd] heard: \"\(text)\" (final=\(result.isFinal)) [session #\(myToken)] — FIRST result, \(ms)ms after mic became ready")
                    } else {
                        print("[voicecmd] heard: \"\(text)\" (final=\(result.isFinal)) [session #\(myToken)]")
                    }
                    self.checkForCommand(in: text)
                    if result.isFinal {
                        self.markUnrecognizedIfNeeded()
                        self.restartRecognition()
                    }
                }
                if let error {
                    let nsError = error as NSError
                    // "No speech detected" (kAFAssistantErrorDomain 1110) is a routine timeout
                    // during a normal pause, not a real failure — still worth restarting for,
                    // just not worth treating as alarming.
                    let isRoutineSilence = nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1110
                    print("[voicecmd] recognitionTask \(isRoutineSilence ? "silence timeout" : "error"): \(error) [session #\(myToken)]")
                    self.markUnrecognizedIfNeeded()
                    self.restartRecognition()
                }
            }
        }
    }

    /// Called right before a session ends (silence timeout, final result, or the max-duration
    /// safety net) — if something was actually heard but nothing in it ever matched a
    /// command, flags showNotRecognized so DrawScreen can show a clear "Not recognized"
    /// instead of just going quiet with no feedback at all.
    private func markUnrecognizedIfNeeded() {
        if lastFiredPhrase == nil && heardAnythingThisSession {
            showNotRecognized = true
            // A stale "✓ [old command]" from a session or two ago shouldn't keep outranking a
            // failure that just happened more recently — see the display-priority comment
            // where lastFiredDisplay is set below for the other half of this.
            lastFiredDisplay = ""
        }
    }

    /// Checks the live (partial) transcription for any known command word/phrase, firing at
    /// most once per utterance so a command doesn't repeat as more partials stream in.
    private func checkForCommand(in text: String) {
        for (phrase, token) in Self.sortedCommandWords {
            if text.contains(phrase), lastFiredPhrase != phrase {
                lastFiredPhrase = phrase
                // Menu/category words (e.g. "styles") aren't real confirmed actions the way
                // "blue" or "pencil" are — they just open a discovery popup. Recording them
                // here meant that once the popup auto-dismissed, the strip would fall back to
                // showing "✓ Styles" as if that had been a real applied command, which reads
                // exactly like a stray leftover menu even though nothing on canvas changed.
                //
                // A real match always wins over a stale "Not recognized" from an earlier,
                // now-superseded failure — display priority should reflect whichever outcome
                // (success or failure) most recently actually happened, not just "has a
                // success ever occurred this listening session."
                showNotRecognized = false
                if Self.voiceMenuCategories[token] == nil {
                    lastFiredDisplay = phrase.capitalized
                }
                let ms = Int((CFAbsoluteTimeGetCurrent() - sessionListeningStart) * 1000)
                print("[voicecmd] MATCHED \"\(phrase)\" -> firing \"\(token)\" — \(ms)ms after mic became ready")
                onCommand?(token)
                // Restart immediately so the next word can be heard fresh, rather than
                // waiting for SFSpeechRecognizer to decide the whole utterance is "final".
                restartRecognition()
                return
            }
        }
    }

    private func restartRecognition() {
        guard isListening else { return }
        // Re-entrancy guard: if a restart is already queued (e.g. both a match AND a stray
        // error tried to trigger one around the same time), don't stack a second one on top —
        // this alone doesn't fully prevent the storm (the session-token check above is what
        // actually stops stray-callback pile-up), but it keeps things tidy on top of that.
        guard !restartScheduled else {
            print("[voicecmd] restart already scheduled, skipping duplicate")
            return
        }
        restartScheduled = true
        teardownAudio()
        // Long enough for AVAudioSession/AVAudioEngine to actually finish tearing down before
        // being reinitialized — 0.15s proved too tight in testing and contributed to the
        // audio engine not reliably capturing real speech right after a restart.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.restartScheduled = false
            guard self.isListening else { return }
            self.beginListening()
        }
    }
}
