//
//  LiveFaceCanvasPaint.swift
//  Skadoodle
//
//  Owns the mutable "paint" that gets textured onto the live face mesh —
//  this is what turns the mask (LiveFaceCanvasView) from a static material
//  into something you can actually draw into. A plain CGContext-backed
//  bitmap, redrawn by stroking a line segment per pan-gesture tick — not a
//  real bezier path with joins across a whole stroke, and no pen-type
//  taper/pressure physics. Matches this feature's own established scoping:
//  first pass, tune once it's actually seen on-device.
//
//  Aug 16: this file briefly also owned a screen-space sibling class
//  (FlatLiveCanvasTexture) for a flat/mesh hybrid drawing mode. Removed the
//  same day once Eddie reframed the feature — the mesh is now the entire
//  canvas while face mode is on, not one drawing surface layered among
//  others, so there's no separate flat surface for anything to hand off to
//  anymore. See LiveFaceCanvasView.swift's header for the fuller reasoning.
//
//  Deliberately ephemeral: this texture lives only as long as one
//  LiveFaceCanvasView instance does. Toggling isLiveFaceCanvasEnabled off in
//  DrawScreen tears the whole SwiftUI view (and this texture with it) down;
//  toggling back on starts from a blank sheet again. Nothing here is saved
//  to a .skadoodle file, exported, or reachable from undo — same "scratch,
//  not saved data" posture as the WHAT IF experiment.
//
//  Why stamps aren't part of this pass, even though Eddie's framing covers
//  them too ("pen strokes and stamps are tied... to the mesh grid"): a
//  placed stamp in this app is a live, independently draggable/rotatable/
//  resizable object. With face mode now a full mode switch rather than a
//  layer, stamps in face mode will need their own mesh-native placement
//  path (hit-test onto the mesh, get a UV anchor, same idea as paint here)
//  rather than reusing the old flat-canvas placedStamps system, which
//  doesn't apply while face mode is on. Real next step, not this pass.
//

import UIKit
import CoreGraphics

final class FaceLiveTexture {
    let size: Int
    private let context: CGContext
    private(set) var image: UIImage

    /// The same pale, mostly-transparent tint LiveFaceCanvasView's mask
    /// material starts with — baked in as a real fill here (not left
    /// transparent) so the whole face still reads as "mask" before a single
    /// stroke lands, and so erasing has something correct to repaint back to
    /// (see strokeSegment below) instead of punching a hole in it.
    private static let baseFill = UIColor(white: 0.97, alpha: 1.0)

    init(size: Int) {
        self.size = size
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        // A raw CGContext bitmap (not UIGraphicsImageRenderer) is bottom-
        // left origin by default — the same convention FacePhotoAligner.swift
        // already established SceneKit's own UV space uses ("bottom-left
        // origin, matching both Vision's and SceneKit's UV convention").
        // Eddie's first on-device pass (Aug 16) reported paint that didn't
        // track finger direction in any consistent way — consistent with,
        // but not conclusive proof of, the flip below being the fix (the
        // un-mirrored view was a live alternative explanation, also fixed
        // the same pass — see LiveFaceCanvasView.swift). Flipping pixel.y
        // here is the current best guess; still not confirmed correct on an
        // actual device. Test next time it's running: draw a vertical line
        // from forehead to chin and see if it tracks straight. If it's
        // worse instead of better, revert this and look at whether UV space
        // is simply not linear across the mesh's own seams near where you
        // drew.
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
    /// "mask," not a hole straight through to whatever's behind the view.
    func strokeSegment(from: CGPoint, to: CGPoint, color: UIColor, width: CGFloat, erase: Bool) {
        let p1 = pixel(from)
        let p2 = pixel(to)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // Texture-space width is a rough scale-up from the on-canvas
        // lineWidth, which is tuned for the ~300-400pt flat drawing canvas,
        // not a 768px full-face texture. 3x is a first guess — there's no
        // exact relationship between the two spaces to derive it from, so
        // this gets tuned by eye once seen on-device, same as everything
        // else marked "first guess" in this feature.
        context.setLineWidth(max(width * 3, 2))
        context.setStrokeColor((erase ? Self.baseFill : color).cgColor)
        context.beginPath()
        context.move(to: p1)
        context.addLine(to: p2)
        context.strokePath()
        image = Self.makeImage(from: context)
    }

    private func pixel(_ uv: CGPoint) -> CGPoint {
        CGPoint(x: uv.x * CGFloat(size), y: (1 - uv.y) * CGFloat(size))
    }

    /// Wipes the texture back to the blank mask fill. Face-mode paint has no
    /// persisted/undo state the way the real canvas does (see this file's
    /// header — ephemeral by design), so this is a hard reset, not an undo
    /// step. Added Aug 16 so the toolbar's Clear button can actually do
    /// something while face mode is on — see
    /// LiveFaceCanvasView.Coordinator.clearPaint() and DrawScreen's Clear
    /// button, which previously only touched the (hidden, irrelevant) real
    /// canvas state and left this texture untouched.
    func reset() {
        context.setFillColor(Self.baseFill.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        image = Self.makeImage(from: context)
    }

    /// Aug 16, stamps-on-mesh v1: bakes an arbitrary image into the texture,
    /// centered at the given UV point, fit within a `sizeFraction`×`sizeFraction`
    /// box of the full texture (preserving the image's own aspect ratio,
    /// same "fit inside a bounding box" idea `defaultStampSize` uses for the
    /// flat canvas). This is the one shared primitive both emoji stamps
    /// (rendered to a UIImage first — see String.renderedAsImage below) and
    /// custom/photo/doodle stamps go through, same as how every pen stroke
    /// already goes through strokeSegment above — a stamp here is just
    /// another kind of mark baked permanently into this texture, same as a
    /// stroke: no separate drag/resize/rotate afterward (Eddie's own call —
    /// tap to place, reuse the paint pipeline, accept losing the flat
    /// canvas's post-placement adjustability in exchange for not having to
    /// build a whole new 3D-anchored draggable-object system).
    ///
    /// `UIImage.draw(in:)` assumes a top-left-origin, y-down graphics
    /// context — this raw CGBitmapContext is bottom-left-origin instead (see
    /// init's comment), so the CTM gets flipped before drawing and restored
    /// right after, the standard trick for drawing UIKit content into a
    /// manually-created CGContext. First pass, unconfirmed on device — if a
    /// stamp lands upside-down or off-center, this flip is what to revisit,
    /// same posture as every other coordinate-space guess in this feature.
    func stampImage(_ sourceImage: UIImage, at uv: CGPoint, sizeFraction: CGFloat = 0.22) {
        let center = pixel(uv)
        let side = CGFloat(size) * sizeFraction
        let imgSize = sourceImage.size
        let scale = (imgSize.width > 0 && imgSize.height > 0)
            ? min(side / imgSize.width, side / imgSize.height)
            : 1
        let drawSize = CGSize(width: imgSize.width * scale, height: imgSize.height * scale)

        UIGraphicsPushContext(context)
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        let flippedCenterY = CGFloat(size) - center.y
        let rect = CGRect(
            x: center.x - drawSize.width / 2,
            y: flippedCenterY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        sourceImage.draw(in: rect)
        context.restoreGState()
        UIGraphicsPopContext()

        image = Self.makeImage(from: context)
    }

    private static func makeImage(from context: CGContext) -> UIImage {
        guard let cgImage = context.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage)
    }
}

/// Aug 16, stamps-on-mesh v1: turns an emoji into a UIImage so it can go
/// through FaceLiveTexture.stampImage — the same generic image-stamping
/// primitive photo/doodle stamps use, rather than a separate hand-rolled
/// text-drawing-into-a-flipped-CGContext path. UIGraphicsImageRenderer
/// handles the top-left-origin/y-down convention correctly on its own,
/// which sidesteps needing to derive that flip by hand a second time.
extension String {
    func renderedAsImage(fontSize: CGFloat) -> UIImage? {
        let font = UIFont.systemFont(ofSize: fontSize)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = (self as NSString).size(withAttributes: attrs)
        guard textSize.width > 0, textSize.height > 0 else { return nil }
        let renderer = UIGraphicsImageRenderer(size: textSize)
        return renderer.image { _ in
            (self as NSString).draw(at: .zero, withAttributes: attrs)
        }
    }
}
