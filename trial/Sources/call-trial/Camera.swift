import AVFoundation
import CoreImage
import CoreMediaIO
import Trial

/// The cameras of this Mac. Each picture becomes one average colour where it arrives, and goes no further.
/// No camera setting is asked for: the system decides everything about the pictures.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  private let queue = DispatchQueue(label: "camera")  // the session is only touched here
  private let pictures = DispatchQueue(label: "pictures")
  private let context = CIContext(options: [.cacheIntermediates: false])
  private let lock = NSLock()
  private var arrived: [Colour] = []
  private var session: AVCaptureSession?

  func listed() -> [Listed] {
    let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
    return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices.map {
      let kind: Listed.Kind = $0.deviceType == .builtInWideAngleCamera ? .builtIn : $0.deviceType == .external ? .external : .other
      let code = UInt32(bitPattern: $0.transportType)
      let transport = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
      return Listed(id: $0.uniqueID, kind: kind, isPhone: $0.isContinuityCamera, transport: transport)
    }
  }

  func start(_ id: String) {
    lock.withLock { arrived = [] }
    queue.async { [self] in
      guard let device = AVCaptureDevice(uniqueID: id), let input = try? AVCaptureDeviceInput(device: device) else { return }
      let session = AVCaptureSession()
      let output = AVCaptureVideoDataOutput()
      guard session.canAddInput(input), session.canAddOutput(output) else { return }
      session.addInput(input)
      session.addOutput(output)
      output.setSampleBufferDelegate(self, queue: pictures)
      self.session = session
      session.startRunning()
    }
  }

  /// Returns once the camera is released.
  func stop() {
    queue.sync {
      session?.stopRunning()
      session?.inputs.forEach { session?.removeInput($0) }
      session = nil
    }
  }

  func colours() -> [Colour] {
    lock.withLock {
      defer { arrived = [] }
      return arrived
    }
  }

  func captureOutput(_: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from _: AVCaptureConnection) {
    guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
    let picture = CIImage(cvImageBuffer: pixels)
    let average = picture.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: picture.extent)])
    var rgba = [UInt8](repeating: 0, count: 4)
    context.render(
      average, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8,
      colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    let colour = Colour(red: Double(rgba[0]) / 255, green: Double(rgba[1]) / 255, blue: Double(rgba[2]) / 255)
    lock.withLock { arrived.append(colour) }
  }

  func reads(_ sign: Sign, _ id: String) -> Bool {
    switch sign {
    case .usedByAnother: AVCaptureDevice(uniqueID: id)?.isInUseByAnotherApplication ?? false
    case .running: isRunningSomewhere(id)
    }
  }

  private func isRunningSomewhere(_ id: String) -> Bool {
    func address(_ selector: Int) -> CMIOObjectPropertyAddress {
      CMIOObjectPropertyAddress(
        mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
        mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    let system = CMIOObjectID(kCMIOObjectSystemObject)
    var (size, used) = (UInt32(0), UInt32(0))
    var all = address(kCMIOHardwarePropertyDevices)
    guard CMIOObjectGetPropertyDataSize(system, &all, 0, nil, &size) == 0 else { return false }
    var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    guard CMIOObjectGetPropertyData(system, &all, 0, nil, size, &used, &devices) == 0 else { return false }
    return devices.contains { device in
      var (name, running) = (nil as Unmanaged<CFString>?, UInt32(0))
      var (uid, isRunning) = (address(kCMIODevicePropertyDeviceUID), address(kCMIODevicePropertyDeviceIsRunningSomewhere))
      let nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard CMIOObjectGetPropertyData(device, &uid, 0, nil, nameSize, &used, &name) == 0,
        let name = name?.takeRetainedValue() as String?, name == id
      else { return false }
      return CMIOObjectGetPropertyData(device, &isRunning, 0, nil, 4, &used, &running) == 0 && running != 0
    }
  }
}
