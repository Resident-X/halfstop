// What the panel shows, ready to draw: the view adds layout and no rule.

/// Something the user can do with a button.
public enum PanelAction: Hashable, Sendable {
    case addLight, finishAdding
    case askForBluetooth, openBluetoothPrivacy, openBluetoothSettings
    case flash(LightID), add(LightID)
    /// Only in a simulated run.
    case pretendCall
    case quit
}

public enum ControlTarget: Hashable, Sendable {
    case all
    case light(LightID)
}

/// A control that can be dragged.
public struct ControlID: Hashable, Sendable {
    public enum Kind: Sendable { case brightness, warmth }
    public let target: ControlTarget
    public let kind: Kind
    public init(_ target: ControlTarget, _ kind: Kind) {
        self.target = target
        self.kind = kind
    }
}

public struct ButtonState: Equatable, Sendable {
    public let title: String
    /// What the screen reader says, where the title alone does not name the light.
    public let spokenName: String
    public let action: PanelAction
    public var isEnabled = true

    init(_ title: String, _ action: PanelAction, spokenName: String? = nil, isEnabled: Bool = true) {
        self.title = title
        self.spokenName = spokenName ?? title
        self.action = action
        self.isEnabled = isEnabled
    }
}

public struct SwitchState: Equatable, Sendable {
    public let target: ControlTarget
    public let spokenName: String
    public let spokenValue: String
    public let isOn: Bool
    public let isEnabled: Bool
}

public struct SliderState: Equatable, Sendable {
    public let control: ControlID
    public let title: String
    public let lowEnd: String?
    public let highEnd: String?
    public let range: ClosedRange<Double>
    public let value: Double
    public let valueText: String
    public let spokenName: String
    public let spokenValue: String
    public let isEnabled: Bool
}

public struct Notice: Equatable, Sendable {
    public let text: String
    public var button: ButtonState?
}

public struct LightRow: Equatable, Sendable, Identifiable {
    public let id: ControlTarget
    public let name: String
    /// Why the light cannot be controlled, if it cannot.
    public let status: String?
    public let power: SwitchState
    public let sliders: [SliderState]
}

public struct OfferRow: Equatable, Sendable, Identifiable {
    public let id: LightID
    public let name: String
    /// Used when the name is left empty.
    public let suggestedName: String
    public let spokenFieldName: String
    public let flash: ButtonState
    public let add: ButtonState
    public let note: String?
}

public struct SearchSection: Equatable, Sendable {
    public let title: String
    public let isLooking: Bool
    public let text: String?
    public let offers: [OfferRow]
}

public struct CameraRow: Equatable, Sendable, Identifiable {
    public let id: CameraID
    public let name: String
    public let note: String?
    public let spokenName: String
    public let spokenValue: String
    public let isSelected: Bool
}

public struct CallsSection: Equatable, Sendable {
    public let title: String
    public let isAutomatic: Bool
    public let spokenValue: String
    public let explanation: String
    public let camerasTitle: String
    public let cameras: [CameraRow]
    /// Stands in for the list while it is empty.
    public let noCameras: String?
    public let onForCall: String?
    public let pretendCall: ButtonState?
}

public struct PanelState: Equatable, Sendable {
    public var simulationNote: String?
    public var notices: [Notice] = []
    /// Shown when there is no light yet, none is being added and one could be.
    public var welcome: String?
    public var all: LightRow?
    public var lights: [LightRow] = []
    public var search: SearchSection?
    /// Nothing while there is no light that a call could light.
    public var calls: CallsSection?
    /// Names the keyboard shortcut, if there is one.
    public var shortcut: String?
    public var addButton: ButtonState
    public var quitButton: ButtonState
}
