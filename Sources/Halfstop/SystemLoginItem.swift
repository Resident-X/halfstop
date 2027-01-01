import HalfstopCore
import ServiceManagement

/// The application's place among the system's login items. Only a normal run may create this, as it changes the real
/// list.
@MainActor final class SystemLoginItem: LoginItem {
    private let item = SMAppService.mainApp

    var status: LoginStatus {
        switch item.status {
        case .enabled: .on
        case .requiresApproval: .awaitingApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }

    /// An error says less than the status does afterwards, and can come although all is well.
    func setOn(_ isOn: Bool) {
        guard isOn != (status == .on) else { return }
        if isOn { try? item.register() } else { try? item.unregister() }
    }
}
