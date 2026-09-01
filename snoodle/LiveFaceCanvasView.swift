//
//  LiveFaceCanvasView.swift
//  Skadoodle
//
//  Fourth pass, per Eddie's direction (Aug 16): the mesh is no longer a
//  drawing surface layered into the normal canvas — it's the ENTIRE canvas
//  while face mode is on. The whole point, in Eddie's words: "the canvas is
//  always in animation mode" once your face is part of it, working toward a
//  future record toggle that captures this as video. That's a mode switch,
//  not an additive layer — DrawScreen now renders none of the normal
//  layered canvas (background image, drawing layers, stamps, undo) while
//  face mode is active; this view is the only thing on screen. See
//  DrawScreen.swift's body, the `if !isLiveFaceCanvasEnabled` wrapper around
//  everything else in the canvas GeometryReader.
//
//  Direct consequence: the whole-canvas flat/mesh hybrid built earlier today
//  (FlatLiveCanvasTexture, the dual-layer container, per-segment on-mesh/
//  off-mesh classification) is gone, deliberately, not kept around unused —
//  there's no flat canvas to hand off to anymore, so it had no reason to
//  exist. Painting is mesh-space only again, same as the v2 pass, just with
//  today's on-device fixes kept: camera passthrough hidden, view mirrored,
//  UV mapping flipped, face scaled up. "Canvas is unusable until the mask
//  appears" (Eddie's framing) is already true for free — touches before
//  ARKit finds a face just don't do anything, since paintTexture stays nil
//  until nodeFor(anchor:) fires.
//
//  Deliberately NOT built this pass: the 90×90-into-100×100 viewport clamp
//  Eddie floated (constraining the mesh so it can never leave a gap at the
//  canvas edges) — explicitly deferred, his own call: "that can come after -
//  we may not even want/need it." Without it, if the tracked face doesn't
//  currently cover some sliver of the canvas (far from camera, near an
//  edge), touching there is simply a no-op — an honest, simple failure mode
//  now that there's no flat surface to fall back to, not a confusing mix of
//  two behaviors. Also not built: stamps mapped to the mesh (the next,
//  separate piece of this — stamps need their own mesh-native placement
//  path, the same way paint has one here, rather than reusing the old
//  flat-canvas placedStamps system that no longer applies while face mode
//  is on).
//
//  Third pass (kept from here): a pan gesture on the mesh hit-tests into the
//  live ARSCNFaceGeometry, resolves a UV coordinate, and stamps that stroke
//  into a texture that's re-applied to the material every segment — so ink
//  lands in the mesh's own UV space, not screen space, and rides along with
//  the face as it moves/deforms. Same "assign a UV-mapped texture to the
//  live mesh" primitive FaceMask/FacePhotoAligner proved out on the
//  Wuzamata side (see FaceMask.apply(to:...)), just written into
//  incrementally instead of assigned once — the same technique Eddie used
//  for mapping photos onto the live mesh there.
//
//  Deliberately narrow: freehand strokes only (no taper/pressure physics, no
//  pen-type variety — just current color/width/eraser from the normal
//  toolbar, which stays live and visible while face mode is on even though
//  the rest of the canvas UI doesn't), nothing persisted/saved/undo-able.
//

import SwiftUI
import ARKit
import SceneKit

struct LiveFaceCanvasView: UIViewRepresentable {
    let tracker: LiveFaceCanvasTracker
    var strokeColor: Color
    var lineWidth: CGFloat
    var isEraser: Bool
    /// Aug 16, second pass: Eddie's "suspend camera updating but let you draw
    /// on that static mesh" ask. When true, the mesh simply stops re-syncing
    /// its shape/position from new ARFaceAnchor updates (see Coordinator's
    /// `didUpdate node:for anchor:` below) — it holds whatever expression/
    /// pose it was in the instant this flipped true, and stays there like a
    /// frozen photo you can paint onto without chasing a moving target.
    /// Deliberately NOT implemented as pausing the AR session itself
    /// (ARSession.pause()) — that would also risk stalling ARSCNView's own
    /// render loop, which is what redraws the paint texture as you draw on
    /// the now-static mesh; leaving the session running and just skipping
    /// the geometry/transform sync keeps rendering guaranteed live while the
    /// tracked data itself goes still. Untested on device — first thing to
    /// check if drawing looks broken after toggling this off again.
    var isMeshFrozen: Bool
    /// Bumped by DrawScreen's Clear button when face mode is active (see its
    /// action, and clearPaint() below) — a plain Int counter rather than a
    /// Bool/trigger enum so two Clear taps in a row both register even if
    /// SwiftUI coalesces state updates between them.
    var clearToken: Int
    /// Aug 16, stamps-on-mesh v1: set by DrawScreen's StampToolButton
    /// onPlace closure when a stamp is picked while face mode is active.
    /// Exactly one of these two is ever non-nil at a time. The NEXT tap on
    /// the mesh (Coordinator.handlePan's .began case) bakes it into the
    /// paint texture at that spot via FaceLiveTexture.stampImage, then
    /// clears both back to nil through onStampPlaced. Bindings rather than
    /// plain values since this view needs to clear DrawScreen's own state
    /// once the stamp lands, not just read it.
    @Binding var pendingStampEmoji: String?
    @Binding var pendingStampImage: UIImage?
    /// Aug 16, stamps-on-mesh sizing fix: the committed size (as of the last
    /// pinch gesture's .onEnded on DrawScreen's preview) to bake the pending
    /// stamp at — see FaceLiveTexture.stampImage's sizeFraction param, same
    /// units. Previously hardcoded to that method's own default, which is
    /// exactly why every stamp came out the same small size regardless of
    /// what was picked or how the user tried to size it — there was no path
    /// for a chosen size to ever reach handleStampTap at all.
    @Binding var pendingStampSizeFraction: CGFloat

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = tracker.session
        view.scene = SCNScene()
        view.backgroundColor = .clear
        // ARSCNView would otherwise draw the live camera feed as the scene
        // background automatically once the session is running — that's
        // suppressed every frame in renderer(_:updateAtTime:) below, per
        // Eddie's call to show only the mask/mesh, not the raw video.
        view.isOpaque = false
        view.delegate = context.coordinator
        context.coordinator.sceneView = view

        // Aug 16, third pass: REMOVED. The theory going in (front camera/
        // face content renders "true"/un-mirrored by default, so flip the
        // whole view to get a normal selfie-mirror feel) turned out to be
        // backwards in practice — Eddie confirmed on device the mesh was
        // mirrored the wrong way with this transform applied ("still
        // mirrored (flipped left/right)"). Removing it entirely rather than
        // flipping the sign again: ARSCNView's own point-of-view camera for
        // a front-facing ARFaceTrackingConfiguration session already renders
        // the tracked geometry in the correct selfie-mirror orientation with
        // no extra transform needed — this extra flip was double-mirroring
        // it back to wrong. If this reads backwards again on device, the
        // next thing to check is UIKit's own interfaceOrientation handling
        // of the ARSCNView, not re-adding this transform.
        // (was: view.transform = CGAffineTransform(scaleX: -1, y: 1))

        // A single-touch pan is the whole drawing gesture for this pass —
        // .began places a dot (covers a plain tap), .changed draws segments
        // between consecutive hit-tested points. Attached directly to the
        // ARSCNView itself (not via a SwiftUI gesture modifier) since this
        // view needs real hit-testing against the live scene, which only
        // UIKit's own sceneView.hitTest(_:) can do.
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        // Aug 16, stamps-on-mesh fix: stamp placement needs its own
        // UITapGestureRecognizer, separate from the pan above. Root cause of
        // "stamps are not showing up at all" — UIPanGestureRecognizer only
        // transitions to .began after the touch has moved a real distance
        // (Apple doesn't document the exact threshold, but it's not
        // negligible); a genuine, still tap — exactly the natural way to
        // place a stamp precisely, especially with the mesh frozen — could
        // easily never satisfy that and never fire .began at all. A plain
        // tap gesture has no such movement requirement, so it's a much more
        // reliable place to hang "was this a tap" logic than piggybacking on
        // pan's .began the way the original attempt did.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleStampTap(_:)))
        view.addGestureRecognizer(tap)

        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        // DrawScreen's normal toolbar (color swatches, thickness, eraser
        // toggle) drives this directly — same tools, different surface.
        context.coordinator.strokeColor = UIColor(strokeColor)
        context.coordinator.lineWidth = lineWidth
        context.coordinator.isEraser = isEraser
        context.coordinator.isMeshFrozen = isMeshFrozen
        // Edge-triggered on the token changing, not a plain assignment —
        // clearPaint() mutates the texture in place, so this only fires once
        // per Clear tap rather than every single body re-evaluation.
        if context.coordinator.lastClearToken != clearToken {
            context.coordinator.lastClearToken = clearToken
            context.coordinator.clearPaint()
        }
        context.coordinator.pendingStampEmoji = pendingStampEmoji
        context.coordinator.pendingStampImage = pendingStampImage
        context.coordinator.pendingStampSizeFraction = pendingStampSizeFraction
        context.coordinator.onStampPlaced = {
            pendingStampEmoji = nil
            pendingStampImage = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, ARSCNViewDelegate {
        weak var sceneView: ARSCNView?
        var strokeColor: UIColor = .black
        var lineWidth: CGFloat = 4
        var isEraser: Bool = false
        var isMeshFrozen: Bool = false
        /// Mirrors LiveFaceCanvasView.clearToken — see updateUIView above.
        /// Starts at 0 to match the struct property's default, so a fresh
        /// Coordinator (a new one is made every time face mode toggles back
        /// on, same as paintTexture) doesn't spuriously clear on its first
        /// updateUIView call unless DrawScreen's own token is also 0.
        var lastClearToken: Int = 0
        /// Set from LiveFaceCanvasView.pendingStampEmoji/pendingStampImage
        /// each updateUIView — see handlePan's .began case for where these
        /// actually get consumed and baked into the texture.
        var pendingStampEmoji: String?
        var pendingStampImage: UIImage?
        /// Synced from LiveFaceCanvasView.pendingStampSizeFraction each
        /// updateUIView — the pinch-to-resize value from DrawScreen's
        /// pending-stamp banner. Defaults to stampImage's own old hardcoded
        /// fallback (0.22) so a stray tap before any pinch still places a
        /// reasonable size rather than something wild.
        var pendingStampSizeFraction: CGFloat = 0.22
        /// Clears DrawScreen's pending-stamp state once a stamp lands (or
        /// once handlePan decides not to place it — see .began below).
        var onStampPlaced: (() -> Void)?

        /// The live-painted texture, created once ARKit reports a face (see
        /// nodeFor anchor below) since it needs a material to push updates
        /// into. Stays nil until then — a touch that lands before any face
        /// has been found is simply dropped; the canvas is genuinely
        /// unusable until the mask appears, matching Eddie's framing.
        private var paintTexture: FaceLiveTexture?
        private weak var paintMaterial: SCNMaterial?

        /// Aug 16, sixth pass: v8's fix (reattach the ARKit-managed node if
        /// it gets detached) didn't hold — Eddie: "the mesh still disappears
        /// as soon as my mug is out of view," no better than before.
        /// Whatever ARKit actually does internally to its own node once
        /// tracking is lost (remove it, hide it, something else entirely),
        /// trying to detect and undo that after the fact keeps being a step
        /// behind it. Different approach: while frozen, the thing actually
        /// on screen is no longer ARKit's own tracked node at all — it's
        /// this independent clone, parented directly under the scene's root
        /// by us, that ARKit's anchor bookkeeping has no knowledge of and
        /// therefore no way to touch. `SCNNode.clone()` shares the geometry
        /// and material by reference rather than copying them, so it keeps
        /// showing whatever's currently painted, and paintMaterial stays
        /// valid since it points at that same shared material either way.
        /// Created once per freeze (see didUpdate below), torn down on
        /// unfreeze.
        private var frozenDisplayNode: SCNNode?

        /// Aug 16, fourth pass: Eddie — "the freeze does freeze the
        /// animation of the face, however, it still moves around as i move
        /// the phone around." The face node's own transform freezing (above)
        /// only holds it still relative to the WORLD — ARFaceAnchor position
        /// is reported in world space, same convention as world tracking,
        /// so a real-world-fixed face correctly stays put in the world as
        /// you move the phone around it, which means it visibly slides
        /// around the SCREEN as your viewport (the AR camera) keeps moving
        /// with the phone. That's world-space freeze working exactly as
        /// specified, just not what "static mesh you can draw on" means in
        /// practice — screen-locked, not world-locked. Fixes this by also
        /// freezing the scene's point-of-view camera itself (see
        /// updateAtTime below), which is the more literal reading of
        /// Eddie's original ask anyway: "suspend camera updating."
        private var frozenCameraTransform: SCNMatrix4?

        /// Last hit-tested UV point during an in-progress pan — nil between
        /// strokes, and also reset to nil (deliberately, not left stale)
        /// whenever a touch briefly hit-tests off the tracked mesh, so a
        /// stroke that comes back on-face doesn't draw one long segment
        /// jumping across the gap.
        private var lastUV: CGPoint?

        /// The real, ARKit-managed node for the current face anchor — kept
        /// strongly (not weakly) so `nodeFor(anchor:)` can hand the SAME
        /// node back on request (see its guard below) rather than build a
        /// new one. Aug 16, fifth pass tried using this same reference to
        /// detect when ARKit detached it and put it back — didn't hold up
        /// on device (see frozenDisplayNode's doc comment above for what
        /// replaced it). Still needed for the anti-duplicate guard below and
        /// for `didUpdate` to hide/show it against the frozen clone.
        private var faceNode: SCNNode?

        func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
            guard anchor is ARFaceAnchor else { return nil }
            // Frozen and we already have a node on hand: hand the SAME node
            // back rather than build a new one. Otherwise, if the face
            // wanders back into frame while still frozen (after having been
            // fully removed per the doc comment above), ARKit hands us a
            // brand-new anchor and this would silently create a second mesh
            // with a second blank texture, abandoning whatever was already
            // painted — instead of just continuing to show the one frozen
            // snapshot until Eddie actually unfreezes.
            if isMeshFrozen, let existing = faceNode { return existing }
            guard let sceneView = renderer as? ARSCNView,
                  let device = sceneView.device,
                  let geometry = ARSCNFaceGeometry(device: device) else {
                return nil
            }
            guard let material = geometry.firstMaterial else {
                let node = SCNNode(geometry: geometry)
                faceNode = node
                return node
            }
            Self.applySilkMaterial(material)
            // Overrides applySilkMaterial's flat diffuse.contents with the
            // real paint texture (starts pre-filled with that same pale
            // tint — see FaceLiveTexture.init — so it looks identical until
            // something is actually drawn).
            let texture = FaceLiveTexture(size: Self.textureSize)
            material.diffuse.contents = texture.image
            paintTexture = texture
            paintMaterial = material
            let node = SCNNode(geometry: geometry)
            faceNode = node
            return node
        }

        func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
            // Keeps the mesh glued to the actual tracked face shape every
            // frame — this is what makes the fabric (and now the paint on
            // it) move with real expressions instead of sitting there as a
            // static shell. Same mechanism Wuzamata's FaceMask uses for
            // photos/patterns; this is the same primitive with live,
            // incremental content instead of a texture assigned once.
            guard let faceAnchor = anchor as? ARFaceAnchor,
                  let faceGeometry = node.geometry as? ARSCNFaceGeometry else { return }

            if isMeshFrozen {
                // Sixth pass (see frozenDisplayNode's doc comment above for
                // the full history — two earlier freeze approaches, both
                // confirmed insufficient on device). On the first frame of
                // freezing: bake in the correct zoom scale one more time
                // (ARSCNView resets a tracked node's scale, bundled into its
                // transform, every frame regardless of our code — this is
                // the same correction the live path below applies every
                // frame), then hand actual visibility over to an independent
                // clone parented directly under the scene root.
                if frozenDisplayNode == nil {
                    node.scale = SCNVector3(Self.faceZoomScale, Self.faceZoomScale, Self.faceZoomScale)
                    let clone = node.clone()
                    clone.transform = node.transform
                    sceneView?.scene.rootNode.addChildNode(clone)
                    frozenDisplayNode = clone
                }
                // Fixed Aug 16, seventh pass — hiding ARKit's own node only
                // on that first frozen frame wasn't enough: Eddie saw "the
                // static mesh and... another smaller mask floating around,"
                // meaning ARKit's real node came back to life mid-freeze —
                // small (no zoom reasserted, since we return before ever
                // reaching that line again) and moving (still being live-
                // tracked, since we stopped touching this node's transform
                // once the clone took over). Best explanation: ARKit's own
                // per-frame anchor sync resets `isHidden` back to false the
                // same way it resets scale/transform, so a one-time hide
                // silently stops holding on the very next frame. Fixed by
                // re-asserting it every frame while frozen, not just once —
                // same "keep stomping it back" pattern already used for
                // scene.background.contents and the frozen camera transform.
                node.isHidden = true
                return
            }
            // Not (or no longer) frozen — tear down any leftover clone from
            // last time and make sure ARKit's own node is visible again.
            if let clone = frozenDisplayNode {
                clone.removeFromParentNode()
                frozenDisplayNode = nil
            }
            node.isHidden = false
            faceGeometry.update(from: faceAnchor.geometry)

            // Blow the tracked face up so it reads as a real "mask" instead
            // of sitting small in the middle of the frame — see
            // faceZoomScale below. ARSCNView re-syncs this node's transform
            // (position + rotation + scale) from the anchor every frame
            // before this delegate call runs, which is why scale has to be
            // re-asserted here too rather than set once: a bare transform
            // assignment would otherwise reset it back to 1 on the very next
            // frame. Uniform scale around the node's own tracked origin
            // keeps it centered without needing a separate translation.
            node.scale = SCNVector3(Self.faceZoomScale, Self.faceZoomScale, Self.faceZoomScale)
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            // ARSCNView fills scene.background with the live camera frame
            // every frame internally; overriding it here — after that
            // internal update, since delegate callbacks run after ARKit's
            // own per-frame sync — is what makes a transparent background
            // actually stick instead of getting overwritten a moment later.
            // Combined with view.isOpaque = false (see makeUIView), this is
            // what lets whatever's really behind this view (DrawScreen's
            // plain canvasColor fill, since the rest of the canvas is
            // hidden entirely while face mode is on) show through wherever
            // the mesh doesn't cover, instead of the raw camera feed.
            sceneView?.scene.background.contents = UIColor.clear

            // Screen-lock the view while frozen — see frozenCameraTransform's
            // doc comment above for why this is needed in addition to
            // freezing the face node's own transform. Same technique as the
            // background override just above: ARSCNView syncs pointOfView's
            // transform from the live tracked device pose internally before
            // delegate callbacks run each frame, so overriding it here wins
            // for this frame's render rather than getting stomped back to
            // live a moment later.
            if isMeshFrozen {
                guard let pov = sceneView?.pointOfView else { return }
                if let frozen = frozenCameraTransform {
                    pov.transform = frozen
                } else {
                    frozenCameraTransform = pov.transform
                }
            } else {
                frozenCameraTransform = nil
            }
        }

        /// Called from updateUIView when DrawScreen's Clear button bumps
        /// clearToken. A no-op if no face has ever been tracked yet
        /// (paintTexture still nil) — nothing to clear.
        func clearPaint() {
            guard let texture = paintTexture else { return }
            texture.reset()
            paintMaterial?.diffuse.contents = texture.image
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let sceneView, let texture = paintTexture else { return }
            let point = gesture.location(in: sceneView)
            switch gesture.state {
            case .began:
                // Stamps-on-mesh: while a stamp is armed, this recognizer
                // stays out of the way entirely rather than also painting a
                // stray dot — placement itself now happens in the dedicated
                // handleStampTap(_:) below (see makeUIView for why a plain
                // UITapGestureRecognizer, not this pan's .began, is what
                // actually places it).
                guard pendingStampEmoji == nil, pendingStampImage == nil else { return }
                let uv = faceUV(at: point, in: sceneView)
                lastUV = uv
                // A tap that never moves should still leave a mark — draw a
                // zero-length "segment" so .began alone places a dot (round
                // line cap makes this render as a dot, not nothing).
                if let uv {
                    texture.strokeSegment(from: uv, to: uv, color: strokeColor, width: lineWidth, erase: isEraser)
                    paintMaterial?.diffuse.contents = texture.image
                }
            case .changed:
                let uv = faceUV(at: point, in: sceneView)
                if let from = lastUV, let to = uv {
                    texture.strokeSegment(from: from, to: to, color: strokeColor, width: lineWidth, erase: isEraser)
                    paintMaterial?.diffuse.contents = texture.image
                }
                lastUV = uv
            case .ended, .cancelled, .failed:
                lastUV = nil
            default:
                break
            }
        }

        /// Stamps-on-mesh: the real place a pending stamp gets consumed (see
        /// makeUIView's comment on why a dedicated UITapGestureRecognizer
        /// instead of handlePan's .began — a genuinely still tap, the
        /// natural way to place a stamp precisely, may never make
        /// UIPanGestureRecognizer's movement threshold at all). Fires once
        /// per completed tap; a miss (off the mesh, or no face tracked)
        /// still consumes/cancels the pending stamp rather than leaving it
        /// silently armed for some later, unrelated tap — same effect as the
        /// banner's own Cancel button.
        @objc func handleStampTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  pendingStampEmoji != nil || pendingStampImage != nil,
                  let sceneView, let texture = paintTexture else { return }
            let point = gesture.location(in: sceneView)
            if let uv = faceUV(at: point, in: sceneView) {
                if let img = pendingStampImage {
                    texture.stampImage(img, at: uv, sizeFraction: pendingStampSizeFraction)
                    paintMaterial?.diffuse.contents = texture.image
                } else if let emoji = pendingStampEmoji, let rendered = emoji.renderedAsImage(fontSize: 240) {
                    texture.stampImage(rendered, at: uv, sizeFraction: pendingStampSizeFraction)
                    paintMaterial?.diffuse.contents = texture.image
                }
            }
            // Cleared here too, synchronously, not just via onStampPlaced's
            // closure (which updates DrawScreen's @State — real, but not
            // reflected back into this Coordinator's own copies until
            // SwiftUI's next updateUIView call). Without this, if handlePan
            // also happened to fire for the same touch (some incidental
            // movement satisfying pan's own threshold), it could still see
            // a stale non-nil pendingStamp* and skip painting when it should
            // have painted normally, or vice versa.
            pendingStampEmoji = nil
            pendingStampImage = nil
            onStampPlaced?()
        }

        /// Hit-tests a screen point against the live face mesh and returns
        /// where it landed in the mesh's own UV space (0...1), or nil if the
        /// point missed the mesh entirely (off the mask, or no face tracked
        /// yet).
        private func faceUV(at point: CGPoint, in sceneView: ARSCNView) -> CGPoint? {
            let results = sceneView.hitTest(point, options: nil)
            guard let hit = results.first(where: { $0.node.geometry is ARSCNFaceGeometry }) else { return nil }
            return hit.textureCoordinates(withMappingChannel: 0)
        }

        /// Paint-texture resolution — fixed, independent of screen
        /// resolution, since this maps onto the mesh's UV space rather than
        /// screen pixels. 768 is a first guess: enough that strokes don't
        /// look blocky at typical drawing sizes without every pan-gesture
        /// tick redrawing something huge. Worth tuning once seen on-device,
        /// same as every other tunable in this file.
        static let textureSize = 768

        /// First-pass guess at "the tracked face reads as a real mask
        /// filling most of the canvas" (Eddie's ask, Aug 16). Flat
        /// multiplier on the mesh's own real-world-tracked size, not a true
        /// adaptive fit — a real face's projected screen size actually
        /// depends on how far the phone is held, which varies as you draw.
        /// No guarantee of full canvas coverage at this stage (the
        /// 90×90-into-100×100 clamp Eddie described would provide that;
        /// deliberately deferred — see this file's header). If it reads
        /// noticeably too small/large on device, this single number is the
        /// first thing to retune.
        static let faceZoomScale: Float = 1.6

        /// First-pass guess at the mask's material: pale, high roughness so
        /// it reads soft rather than glossy/plasticky. With the raw camera
        /// hidden, this needs to read clearly as a mask/mesh on its own.
        /// Eyes/mouth reading as "moving" comes from the geometry itself
        /// deforming underneath this material — no literal eye/mouth
        /// cutouts in this pass, since carving actual holes would need
        /// per-vertex region data ARKit's fixed topology doesn't hand you
        /// directly.
        ///
        /// Note: diffuse.contents gets overwritten immediately after this
        /// call (see nodeFor anchor above) with the live paint texture —
        /// this still runs first for every other property (transparency,
        /// roughness, blend mode, etc.), which the paint texture doesn't
        /// touch.
        private static func applySilkMaterial(_ material: SCNMaterial) {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = UIColor(white: 0.97, alpha: 1.0)
            material.transparency = 0.75
            material.roughness.contents = 0.9
            material.metalness.contents = 0.0
            material.isDoubleSided = true
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
        }
    }
}
