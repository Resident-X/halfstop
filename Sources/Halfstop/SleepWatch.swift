import AppKit
import HalfstopCore
import IOKit.pwr_mgt

/// Tells the controller before the computer sleeps, holds the sleep until it is done, and tells it on waking.
@MainActor final class SleepWatch {
    /// From IOMessage.h, whose macros Swift does not take over.
    private enum Message {
        static let canSleep: UInt32 = 0xE000_0270
        static let willSleep: UInt32 = 0xE000_0280
        static let willNotSleep: UInt32 = 0xE000_0290
        static let hasPoweredOn: UInt32 = 0xE000_0300
    }

    private let controller: LightController
    private var connection: io_connect_t = 0
    private var isHoldingSleep = false

    /// Lasts as long as the application, as the system keeps an unretained reference to it.
    init(_ controller: LightController) {
        self.controller = controller
        var port: IONotificationPortRef?
        var notifier: io_object_t = 0
        connection = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { watch, _, message, argument in
            guard let watch else { return }
            let (address, change) = (Int(bitPattern: watch), Int(bitPattern: argument))
            MainActor.assumeIsolated {
                guard let watch = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<SleepWatch>.fromOpaque(watch).takeUnretainedValue().received(message, change)
            }
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, .main) }
        // A second sign of waking, as calls would not be followed any more if the only one were missed. One that comes
        // while the next sleep is being held is late, and would light the lights just before it.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isHoldingSleep else { return }
                self.controller.woke()
            }
        }
    }

    private func received(_ message: UInt32, _ change: Int) {
        switch message {
        case Message.canSleep: IOAllowPowerChange(connection, change)
        case Message.willSleep:
            isHoldingSleep = true
            controller.prepareToSleep { [self] in
                isHoldingSleep = false
                IOAllowPowerChange(connection, change)
            }
        case Message.willNotSleep, Message.hasPoweredOn: controller.woke()
        default: break
        }
    }
}
