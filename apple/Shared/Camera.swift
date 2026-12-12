import AVFoundation
import Vision
import SwiftUI

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var enabled = false
    @Published private(set) var hint = "Camera off"
    @Published var error: String?
    private let queue = DispatchQueue(label: "gesture.camera")
    private let session = AVCaptureSession()
    private var detector = Detector(.head, 8)
    private var generation = UUID()
    private var runningID: UUID?
    #if os(iOS)
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?
    #endif
    private var last = -Double.infinity
    private var turn: ((Int) -> Void)?
    private let hands = VNDetectHumanHandPoseRequest()
    private let faces = VNDetectFaceLandmarksRequest()

    func start(_ mode: Method, degrees: Double, onTurn: @escaping (Int) -> Void) {
        stop()
        enabled = true
        hint = "Starting…"
        turn = onTurn
        let token = generation
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, token == self.generation else { return }
                guard granted else {
                    self.stop()
                    self.error = "Allow Camera access in System Settings to enable gestures."
                    return
                }
                self.queue.async { self.configure(mode, degrees, token) }
            }
        }
    }

    func stop() {
        generation = UUID()
        enabled = false
        hint = "Camera off"
        turn = nil
        queue.async { [self] in
            #if os(iOS)
            observation = nil
            rotation = nil
            #endif
            runningID = nil
            session.stopRunning()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
        }
    }

    private func configure(_ mode: Method, _ degrees: Double, _ token: UUID) {
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
        let output = AVCaptureVideoDataOutput()
        guard let device, let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else {
            fail(token)
            return
        }
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        if let connection = output.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            #if os(iOS)
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            rotation = coordinator
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: .new) { [weak self] _, change in
                guard let angle = change.newValue else { return }
                self?.queue.async { [weak self] in
                    guard let self, self.runningID == token, connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                    self.detector = Detector(mode, degrees)
                }
            }
            #endif
        }
        session.commitConfiguration()
        detector = Detector(mode, degrees)
        last = -.infinity
        hands.maximumHandCount = 1
        runningID = token
        session.startRunning()
        if !session.isRunning { fail(token) }
    }

    private func fail(_ token: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            self.stop()
            self.error = "Camera unavailable. Check your camera and enable gestures again."
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard let token = runningID, now - last >= 0.03,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = now
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
        do {
            let result: Int
            if detector.method == .head {
                try handler.perform([faces])
                let face = faces.results?.max { $0.boundingBox.width < $1.boundingBox.width }
                let roll = face.flatMap { eyeAngle($0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) }
                result = detector.push(roll.flatMap { abs($0) <= 45 ? $0 : nil }, time: now)
            } else {
                try handler.perform([hands])
                let hand = hands.results?.first.flatMap(palm)
                result = detector.push(hand.map { Double($0.x) }, y: Double(hand?.y ?? 0), time: now)
            }
            let message = detector.hint
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                if self.hint != message { self.hint = message }
                if result != 0 { self.turn?(result) }
            }
        } catch { fail(token) }
    }

    private func eyeAngle(_ face: VNFaceObservation, width: Int, height: Int) -> Double? {
        func middle(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let region, region.pointCount > 0 else { return nil }
            let points = region.pointsInImage(imageSize: CGSize(width: width, height: height))
            let count = CGFloat(points.count)
            return CGPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
        }
        guard let a = middle(face.landmarks?.leftEye), let b = middle(face.landmarks?.rightEye) else { return nil }
        let (l, r) = a.x < b.x ? (a, b) : (b, a)
        let dx = Double(r.x - l.x), dy = Double(r.y - l.y)
        // Vision uses a lower-left origin. An unmirrored right tilt lifts the image-right eye.
        return hypot(dx, dy) >= 24 ? atan2(dy, dx) * 180 / .pi : nil
    }

    private func palm(_ hand: VNHumanHandPoseObservation) -> CGPoint? {
        guard let points = try? hand.recognizedPoints(.all),
              let wrist = points[.wrist], wrist.confidence > 0.3 else { return nil }
        let joints: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] =
            [(.indexMCP,.indexTip), (.middleMCP,.middleTip), (.ringMCP,.ringTip), (.littleMCP,.littleTip)]
        func distance(_ p: VNRecognizedPoint) -> Double {
            hypot(p.location.x - wrist.location.x, p.location.y - wrist.location.y)
        }
        var count = 0
        var center = wrist.location
        for (base, tip) in joints {
            guard let b = points[base], b.confidence > 0.2 else { return nil }
            center.x += b.location.x
            center.y += b.location.y
            if let t = points[tip], t.confidence > 0.2, distance(t) > distance(b) * 1.35 { count += 1 }
        }
        return count >= 3 ? CGPoint(x: 1 - center.x / 5, y: center.y / 5) : nil
    }
}
