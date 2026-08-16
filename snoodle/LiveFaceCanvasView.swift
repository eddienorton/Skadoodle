//
//  LiveFaceCanvasView.swift
//  Skadoodle
//
//  The "silk sheet" render: live front-camera passthrough with a soft,
//  translucent, smoothed face mesh laid over it — enough to read as a face,
//  and to see the eyes/mouth actually opening/closing/moving, faint enough
//  to draw on top of. Eddie's framing: "like looking at a face moving with a
//  very thin silk sheet above it — faint but viewable."
//
//  Second pass: this now actually paints. A pan gesture on the mesh hit-tests
//  into the live ARSCNFaceGeometry, resolves a UV coordinate, and stamps that
//  stroke into a texture that's re-applied to the material every segment —
//  so ink lands in the mesh's own UV space, not screen space, and rides along
//  with the face as it moves/deforms. Same "assign a UV-mapped texture to the
//  live mesh" primitive FaceMask/FacePhotoAligner proved out on the Wuzamata
//  side (see FaceMask.apply(to:...)), just written into incrementally instead
//  of assigned once.
//
//  Eddie's framing for this step: pen strokes (and eventually stamps) are
//  tied to the mesh grid, not the static canvas grid — draw on your own
//  moving face live, the same way you'd map an image onto it, except it's
//  happening stroke by stroke as you go.
//
//  Deliberately narrow for this pass, matching the same "first pass, tune on
//  device" scoping as the rest of this feature: freehand strokes only (no
//  taper/pressure physics, no pen-type variety — just current color/width/
//  eraser from the normal toolbar), no stamps yet, nothing persisted/saved/
//  undo-able. See LiveFaceCanvasPaint.swift for why stamps are a distinct,
//  later problem rather than an oversight here.
//

import SwiftUI
import ARKit
import SceneKit

struct LiveFaceCanvasView: UIViewRepresentable {
    let tracker: LiveFaceCanvasTracker
    var strokeColor: Color
    var lineWidth: CGFloat
    var isEraser: Bool

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = tracker.session
        view.scene = SCNScene()
        view.backgroundColor = .clear
        // ARSCNView draws the live camera feed as the scene background
        // automatically once the session is running — no separate video
        // layer to wire up, same as Wuzamata's ARFaceTrackingContainerView.
        view.delegate = context.coordinator
        context.coordinator.sceneView = view

        // A single-touch pan is the whole drawing gesture for this pass —
        // .began places a dot (covers a plain tap), .changed draws segments
        // between consecutive hit-tested points. Attached directly to the
        // ARSCNView itself (not via a SwiftUI gesture modifier) since this
        // view needs real hit-testing against the live scene, which only
        // UIKit's own sceneView.hitTest(_:) can do.
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        // DrawScreen's normal toolbar (color swatches, thickness, eraser
        // toggle) drives this directly — same tools, different surface.
        context.coordinator.strokeColor = UIColor(strokeColor)
        context.coordinator.lineWidth = lineWidth
        context.coordinator.isEraser = isEraser
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, ARSCNViewDelegate {
        weak var sceneView: ARSCNView?
        var strokeColor: UIColor = .black
        var lineWidth: CGFloat = 4
        var isEraser: Bool = false

        /// The live-painted texture, created once ARKit reports a face (see
        /// nodeFor anchor below) since it needs a material to push updates
        /// into. Stays nil until then — a touch that lands before any face
        /// has been found is simply dropped, nothing to paint onto yet.
        private var paintTexture: FaceLiveTexture?
        private weak var paintMaterial: SCNMaterial?

        /// Last hit-tested UV point during an in-progress pan — nil between
        /// strokes, and also reset to nil (deliberately, not left stale)
        /// whenever a touch briefly hit-tests off the tracked mesh, so a
        /// stroke that comes back on-face doesn't draw one long segment
        /// jumping across the gap.
        private var lastUV: CGPoint?

        func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
            guard anchor is ARFaceAnchor,
                  let sceneView = renderer as? ARSCNView,
                  let device = sceneView.device,
                  let geometry = ARSCNFaceGeometry(device: device) else {
                return nil
            }
            guard let material = geometry.firstMaterial else { return SCNNode(geometry: geometry) }
            Self.applySilkMaterial(material)
            // Overrides applySilkMaterial's flat diffuse.contents with the
            // real paint texture (starts pre-filled with that same pale
            // tint — see FaceLiveTexture.init — so it looks identical until
            // something is actually drawn).
            let texture = FaceLiveTexture(size: Self.textureSize)
            material.diffuse.contents = texture.image
            paintTexture = texture
            paintMaterial = material
            return SCNNode(geometry: geometry)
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
            faceGeometry.update(from: faceAnchor.geometry)
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let sceneView, let texture = paintTexture else { return }
            let point = gesture.location(in: sceneView)
            switch gesture.state {
            case .began:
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

        /// Hit-tests a screen point against the live face mesh and returns
        /// where it landed in the mesh's own UV space (0...1), or nil if the
        /// point missed the mesh entirely (finger drifted off-face).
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

        /// First-pass guess at "thin silk sheet draped over a moving face":
        /// pale, mostly-transparent, high roughness so it reads soft rather
        /// than glossy/plasticky. Eyes/mouth reading as "moving" comes from
        /// the geometry itself deforming underneath this material — no
        /// literal eye/mouth cutouts in this pass, since carving actual
        /// holes would need per-vertex region data ARKit's fixed topology
        /// doesn't hand you directly. Worth a look on-device before
        /// deciding whether that's needed or whether translucency alone
        /// sells the motion.
        ///
        /// Note: diffuse.contents gets overwritten immediately after this
        /// call (see nodeFor anchor above) with the live paint texture —
        /// this still runs first for every other property (transparency,
        /// roughness, blend mode, etc.), which the paint texture doesn't
        /// touch.
        private static func applySilkMaterial(_ material: SCNMaterial) {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = UIColor(white: 0.97, alpha: 1.0)
            material.transparency = 0.38
            material.roughness.contents = 0.9
            material.metalness.contents = 0.0
            material.isDoubleSided = true
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
        }
    }
}
