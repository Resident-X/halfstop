@preconcurrency import AVFoundation
import HalfstopCore
import os
import Vision

/// The only place that receives pictures. Each is read in memory, on the camera's own queue, and thrown away there. Only
/// how bright its parts are and where the eyes are go any further (OBL-CAMERA-PRIVACY). Nothing about the camera is changed
/// (DEC-NO-CAMERA-CONTROL-NEEDED).
@MainActor final class CameraPictures: Pictures {
    private var run: CameraRun?
    /// Kept, as macOS tells only a device that is still there who else uses it.
    private var device: AVCaptureDevice?

    var access: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .declined
        }
    }

    func ask(_ answered: @escaping @MainActor () -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { _ in
            DispatchQueue.main.async(execute: answered)
        }
    }

    func start(_ camera: CameraID, _ take: @escaping @MainActor (PictureReading) -> Void) {
        // Without the permission, macOS would ask for it here.
        guard access == .allowed, let device = device(camera) else { return }
        run = CameraRun(device) { [weak self] run, reading in
            if self?.run === run { take(reading) }
        }
    }

    func stop(_ stopped: @escaping @MainActor () -> Void) {
        guard let run else { return DispatchQueue.main.async(execute: stopped) }
        self.run = nil
        run.stop(stopped)
    }

    func isUsedByAnother(_ camera: CameraID) -> Bool { device(camera)?.isInUseByAnotherApplication ?? false }

    private func device(_ camera: CameraID) -> AVCaptureDevice? {
        if device?.uniqueID != camera.value || device?.isConnected != true { device = AVCaptureDevice(uniqueID: camera.value) }
        return device
    }
}

/// The camera from its start until it is let go. Everything here happens on one queue, except that it is told at once to
/// stop, so that a camera which is not on by then stays off.
private final class CameraRun: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "pictures", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let take: @MainActor (CameraRun, PictureReading) -> Void
    private var reader = PictureReader()
    private var last: Double?
    private let isStopped = OSAllocatedUnfairLock(initialState: false)

    init(_ device: AVCaptureDevice, _ take: @escaping @MainActor (CameraRun, PictureReading) -> Void) {
        self.take = take
        super.init()
        queue.async { [self] in
            guard !hasToStop, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            session.addInput(input)
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            if !hasToStop { session.startRunning() }
        }
    }

    private var hasToStop: Bool { isStopped.withLock { $0 } }

    func stop(_ stopped: @escaping @MainActor () -> Void) {
        isStopped.withLock { $0 = true }
        queue.async { [self] in
            session.stopRunning()
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
            DispatchQueue.main.async(execute: stopped)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput picture: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(picture).seconds
        // A little early counts, as the pictures do not come at just this interval.
        if let last, time >= last, time - last < 0.9 * Limits.readingPictures { return }
        guard !hasToStop, let points = CMSampleBufferGetImageBuffer(picture),
              let reading = FaceFinder.read(points, with: &reader) else { return }
        last = time
        DispatchQueue.main.async { [self] in take(self, reading) }
    }
}

/// Finds the eyes of everyone in a picture, with what macOS offers for it on this Mac.
enum FaceFinder {
    static func read(_ picture: CVPixelBuffer, with reader: inout PictureReader) -> PictureReading? {
        let faces = eyes(in: picture)
        guard CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(picture) else { return nil }
        let (height, bytesPerRow) = (CVPixelBufferGetHeight(picture), CVPixelBufferGetBytesPerRow(picture))
        return reader.read(PicturePoints(bytes: UnsafeRawBufferPointer(start: start, count: height * bytesPerRow),
                                         width: CVPixelBufferGetWidth(picture), height: height, bytesPerRow: bytesPerRow),
                           faces: faces)
    }

    static func eyes(in picture: CVPixelBuffer) -> [Eyes] {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: picture, orientation: .up).perform([request])
        let size = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        return (request.results ?? []).compactMap { face in
            guard let one = middle(face.landmarks?.leftEye, size), let other = middle(face.landmarks?.rightEye, size) else {
                return nil
            }
            return Eyes(one, other)
        }
    }

    /// From the top left, while Vision counts from the bottom left.
    private static func middle(_ region: VNFaceLandmarkRegion2D?, _ size: CGSize) -> (x: Double, y: Double)? {
        guard let points = region?.pointsInImage(imageSize: size), !points.isEmpty else { return nil }
        let count = Double(points.count)
        return (points.map(\.x).reduce(0, +) / count, size.height - points.map(\.y).reduce(0, +) / count)
    }
}
