import CoreMediaIO
import Foundation
import HalfstopCore

/// Asks macOS which cameras there are and whether anything is using them. It never starts one and receives no picture,
/// so it needs no permission.
@MainActor final class CameraWatch: Cameras {
    var onChange: (() -> Void)?
    private var activity: (any NSObjectProtocol)?
    private var isFollowingList = false
    private var followed: Set<CMIOObjectID> = []

    /// Without this, macOS may slow down an application that shows no window, and a call would be noticed late. The
    /// computer may still go to sleep.
    var isWatched = false {
        didSet {
            guard isWatched != oldValue else { return }
            if isWatched {
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                 reason: "Noticing when a call starts and ends")
            } else if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        }
    }

    func read() -> [Camera] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        if !isFollowingList { isFollowingList = follow(kCMIOHardwarePropertyDevices, of: system) }
        let devices = devices(of: system)
        followed.formIntersection(devices)
        for device in devices where !followed.contains(device) {
            if follow(kCMIODevicePropertyDeviceIsRunningSomewhere, of: device) { followed.insert(device) }
        }
        return devices.compactMap { device in
            guard let identity = text(kCMIODevicePropertyDeviceUID, of: device) else { return nil }
            return Camera(id: CameraID(identity), name: text(kCMIOObjectPropertyName, of: device),
                          isInUse: isRunning(device))
        }
    }

    private func address(_ property: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(property),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private func follow(_ property: Int, of object: CMIOObjectID) -> Bool {
        var address = address(property)
        return CMIOObjectAddPropertyListenerBlock(object, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onChange?() }
        } == noErr
    }

    private func devices(of system: CMIOObjectID) -> [CMIOObjectID] {
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == noErr else { return [] }
        return Array(devices.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private func text(_ property: Int, of device: CMIOObjectID) -> String? {
        var address = address(property)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private func isRunning(_ device: CMIOObjectID) -> Bool {
        var address = address(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var value: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr && value != 0
    }
}
