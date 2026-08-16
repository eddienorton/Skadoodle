//
//  LiveFaceCanvasPaint.swift
//  Skadoodle
//
//  Owns the mutable "paint" that gets textured onto the live face mesh —
//  this is what turns the silk-sheet look (LiveFaceCanvasView) from a static
//  material into something you can actually draw into. A plain CGContext-
//  backed bitmap, redrawn by stroking a line segment per pan-gesture tick —
//  not a real bezier path with joins across a whole stroke, and no pen-type
//  taper/pressure physics. Matches this feature's own established scoping:
//  first pass, tune once it's actually seen on-device.
//
//  Deliberately ephemeral: this texture lives only as long as one
//  LiveFaceCanvasView instance does. Toggling isLiveFaceCanvasEnabled off in
//  DrawScreen tears the whole SwiftUI view (and this texture with it) down;
//  toggling back on starts from a blank sheet again. Nothing here is saved
//  to a .skadoodle file, exported, or reachable from undo — same "scratch,
//  not saved data" posture as the WHAT IF experiment. Revisit once face mode
//  itself is past the dev-toggle stage.
//
//  Why stamps aren't part of this pass, even though Eddie's framing covers
//  them too ("pen strokes and stamps are tied... to the mesh grid"): a
//  placed stamp in this app is a live, independently draggable/rotatable/
//  resizable object (StampCanvasView, WindowPinchView) — anchoring one of
//  those to a specific point on a deforming face mesh, so it rides along
//  with an expression the same way a stroke painted into this texture does,
//  is a materially different problem (tracking a UV-anchored point across a
//  moving mesh and re-projecting an interactive SwiftUI/UIKit object there
//  every frame, vs. just rasterizing color into a texture once and letting
//  SceneKit's own geometry update carry it). Real next step, not bundled in
//  here to avoid shipping a half-built version of both.
//

import UIKit
import CoreGraphics

final class FaceLiveTexture {
    let size: Int
    private let context: CGContext
    private(set) var image: UIImage

    /// The same pale, mostly-transparent tint LiveFaceCanvasView's silk
    /// material starts with — baked in as a real fill here (not left
    /// transparent) so the whole face still reads as "sheet" before a
    /// single stroke lands, and so erasing has something correct to repaint
    /// back to (see strokeSegment below) instead of punching a hole in it.
    private static let baseFill = UIColor(white: 0.97, alpha: 1.0)

    init(size: Int) {
        self.size = size
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        // A raw CGContext bitmap (not UIGraphicsImageRenderer) is bottom-
        // left origin by default — the same convention FacePhotoAligner.swift
        // already established SceneKit's own UV space uses ("bottom-left
        // origin, matching both Vision's and SceneKit's UV convention, so no
        // flipping is needed elsewhere"). That's why pixel(_:) below maps UV
        // straight through with no y-flip. Worth confirming the very first
        // time this is seen on-device — if strokes land mirrored vertically
        // relative to the touch, flip pixel.y to (size - y) there.
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("FaceLiveTexture: failed to create backing CGContext")
        }
        context = ctx
        context.setFillColor(Self.baseFill.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        image = Self.makeImage(from: context)
    }

    /// Draws one segment of a stroke. `from`/`to` are in the mesh's own UV
    /// space (0...1), as returned by SCNHitTestResult.textureCoordinates —
    /// see LiveFaceCanvasView.Coordinator.faceUV(at:in:). Passing the same
    /// point for both draws a single dot (round line cap), which is how a
    /// plain tap gets a visible mark. Erasing repaints the base fill rather
    /// than clearing to transparent, so an erased patch still reads as
    /// "sheet," not a hole straight through to the raw camera feed.
    func strokeSegment(from: CGPoint, to: CGPoint, color: UIColor, width: CGFloat, erase: Bool) {
        let p1 = pixel(from)
        let p2 = pixel(to)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // Texture-space width is a rough scale-up from the on-canvas
        // lineWidth, which is tuned for the ~300-400pt flat drawing canvas,
        // not a 768px texture wrapping an entire face. 3x is a first guess —
        // there's no exact relationship between the two spaces to derive it
        // from, so this gets tuned by eye once seen on-device, same as
        // everything else marked "first guess" in this feature.
        context.setLineWidth(max(width * 3, 2))
        context.setStrokeColor((erase ? Self.baseFill : color).cgColor)
        context.beginPath()
        context.move(to: p1)
        context.addLine(to: p2)
        context.strokePath()
        image = Self.makeImage(from: context)
    }

    private func pixel(_ uv: CGPoint) -> CGPoint {
        CGPoint(x: uv.x * CGFloat(size), y: uv.y * CGFloat(size))
    }

    private static func makeImage(from context: CGContext) -> UIImage {
        guard let cgImage = context.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage)
    }
}
