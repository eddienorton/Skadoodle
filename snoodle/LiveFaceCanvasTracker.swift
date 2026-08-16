//
//  LiveFaceCanvasTracker.swift
//  Skadoodle
//
//  v1 live face canvas — experimental, mirrors VoiceCommandManager's shape: a
//  self-contained ObservableObject DrawScreen owns as a @StateObject, toggled
//  on/off rather than always running. First step toward "draw live on your
//  own face": this manager only owns the ARKit face-tracking session itself.
//  The actual translucent "silk sheet" mesh rendering lives in
//  LiveFaceCanvasView, which reads this tracker's session.
//
//  Ported down from the Wuzamata probe project, trimmed to only what this
//  first pass needs — no blendshapes, no gaze, no expression classification
//  yet, just "is a face there and is the session running." Matches Eddie's
//  scoping: see the fabric-mesh look before anything else gets layered on.
//

import ARKit
import Combine

@MainActor
final class LiveFaceCanvasTracker: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isRunning = false
    @Published var isFaceDetected = false

    /// TrueDepth-only, same check every ARKit face-tracking entry point in
    /// Wuzamata uses — has to gate before start() is ever called, since the
    /// Simulator and non-TrueDepth devices would otherwise silently fail.
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    let session = ARSession()

    func start() {
        guard Self.isSupported, !isRunning else { return }
        session.delegate = self
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = true
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        session.pause()
        isRunning = false
        isFaceDetected = false
    }

    // ARSessionDelegate callbacks land off the main actor — hop explicitly
    // rather than marking this nonisolated func async, same reasoning as
    // Wuzamata's FaceTrackingModel.
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let detected = frame.anchors.contains { $0 is ARFaceAnchor }
        DispatchQueue.main.async { [weak self] in
            self?.isFaceDetected = detected
        }
    }
}
