// What the panel shows, ready to draw: the view adds layout and no rule.

/// Something the user can do with a button.
public enum PanelAction: Hashable, Sendable {
    case addLight, finishAdding
    case askForBluetooth, openBluetoothPrivacy, openBluetoothSettings
    case flash(LightID), add(LightID)
    /// Only in a simulated run.
    case pretendCall
    /// Gives all lights the brightness of the brightest.
    case match
    /// Keeps the lights as the panel shows them as the user's own setting for calls, or returns to the default.
    case keepForCalls, useDefaultForCalls
    /// The two answers to the offer to open the application after login.
    case openAfterLogin, declineLoginOffer
    case openLoginItems
    /// The window that shows what each light does, and its buttons.
    case openMeasuring, startMeasuring, cancelMeasuring, openCameraPrivacy
    /// Asks whether to remove a light, and the two answers.
    case askToRemove(LightID), keepLight(LightID), remove(LightID)
    /// Opens the naming of a scene, and the two ways to end it.
    case askToSaveScene, cancelSavingScene, saveScene
    case chooseScene(String)
    /// Asks whether to delete a scene, and the two answers.
    case askToDeleteScene(String), keepScene(String), deleteScene(String)
    case quit
}

public enum ControlTarget: Hashable, Sendable {
    case all
    case light(LightID)
}

/// A control that can be dragged.
public struct ControlID: Hashable, Sendable {
    public enum Kind: Sendable { case brightness, warmth, tint, hue, strength }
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
    /// What the screen reader says about how things stand, where the button is for changing that.
    public let spokenValue: String?
    public let action: PanelAction
    public var isEnabled = true

    init(_ title: String, _ action: PanelAction, spokenName: String? = nil, spokenValue: String? = nil,
         isEnabled: Bool = true) {
        self.title = title
        self.spokenName = spokenName ?? title
        self.spokenValue = spokenValue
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

/// The choice between white and colour.
public struct ChoiceState: Equatable, Sendable {
    public let target: ControlTarget
    /// Nothing while some lights are white and others coloured.
    public let chosen: LightSetting.Mode?
    public let spokenName: String
    public let spokenValue: String
    public let isEnabled: Bool
}

public struct SliderState: Equatable, Sendable {
    /// What is drawn along the control, to show what each place on it gives.
    public enum Strip: Equatable, Sendable { case rainbow, whiteTo(hue: Double) }
    public let control: ControlID
    public let title: String
    public let lowEnd: String?
    public let highEnd: String?
    public let strip: Strip?
    public let range: ClosedRange<Double>
    public let value: Double
    public let valueText: String
    public let spokenName: String
    public let spokenValue: String
    public let isEnabled: Bool

    /// Where a control that was moved to `value` comes to stand. The arrow keys and the screen reader move it by a
    /// twentieth of its range, and such a step stops at a neutral tint instead of passing over it.
    public func stop(movingTo value: Double) -> Double {
        let step = (range.upperBound - range.lowerBound) / 20
        let isStep = abs(abs(value - self.value) - step) < 0.001
        return isStep && value * self.value < 0 ? 0 : value
    }
}

public struct Notice: Equatable, Sendable {
    public let text: String
    public var button: ButtonState?
}

/// Asked in the row of a light, above its controls, or below a scene. The safe answer comes first and has the keyboard.
public struct RemovalQuestion: Equatable, Sendable {
    public let text: String
    public let cancel: ButtonState
    public let remove: ButtonState
}

public struct SceneRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let choose: ButtonState
    public let delete: ButtonState
    public let deletion: RemovalQuestion?
}

/// Open while the user names a scene.
public struct SceneNaming: Equatable, Sendable {
    public let name: String
    /// Used when the name is left empty.
    public let suggestedName: String
    public let spokenFieldName: String
    public let save: ButtonState
    public let cancel: ButtonState
    /// Which lights are not saved as they are now, and why nothing can be saved, if nothing can.
    public let notes: [String]
}

public struct ScenesSection: Equatable, Sendable {
    public let title: String
    public let save: ButtonState
    public let naming: SceneNaming?
    /// Stands in for the scenes while there is none.
    public let explanation: String?
    public let scenes: [SceneRow]
}

public struct LightRow: Equatable, Sendable, Identifiable {
    public let id: ControlTarget
    public let name: String
    /// Why the light cannot be controlled, if it cannot, or that it has not confirmed a switch. Its place is kept free.
    public let status: String?
    public let spokenStatus: String?
    /// For a single light only.
    public let remove: ButtonState?
    public let removal: RemovalQuestion?
    public let power: SwitchState
    public let brightness: SliderState
    /// For all lights only. Its place is kept free while it is not offered, which is while it is not enabled.
    public let match: ButtonState?
    public let choice: ChoiceState
    /// The controls for white or those for colour, and none while neither is chosen.
    public let details: [SliderState]

    public var sliders: [SliderState] { [brightness] + details }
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

/// Which setting the lights take for calls, and the buttons to change that.
public struct CallSetting: Equatable, Sendable {
    public let text: String
    /// Where a light does not simply take what the user set.
    public let notes: [String]
    public var keep: ButtonState
    /// Only while the user has a setting of their own.
    public let useDefault: ButtonState?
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
    public let setting: CallSetting
    public let onForCall: String?
    public let pretendCall: ButtonState?
}

/// Whether the application opens after login, as the system has it.
public struct LoginSection: Equatable, Sendable {
    public struct Offer: Equatable, Sendable {
        public let text: String
        public let accept: ButtonState
        public let decline: ButtonState
    }
    public let title: String
    public let isOn: Bool
    public let spokenValue: String
    /// What to do where the system does not do as the user asked.
    public let notice: Notice?
    /// Until the user has answered it.
    public let offer: Offer?
}

public struct PanelState: Equatable, Sendable {
    public var simulationNote: String?
    public var notices: [Notice] = []
    /// Shown when there is no light yet, none is being added and one could be.
    public var welcome: String?
    public var all: LightRow?
    public var lights: [LightRow] = []
    /// What the lights can confirm, while one of them can be reached.
    public var confirming: String?
    /// Opens the window for measuring, and says so while the camera runs for it. Nothing while there is no light.
    public var measure: ButtonState?
    /// Nothing while there is no light.
    public var scenes: ScenesSection?
    public var search: SearchSection?
    /// Nothing while there is no light that a call could light.
    public var calls: CallsSection?
    /// Nothing while there is no light, unless it is on.
    public var login: LoginSection?
    /// Names the keyboard shortcut, if there is one.
    public var shortcut: String?
    public var addButton: ButtonState
    public var quitButton: ButtonState

    var rows: [LightRow] { (all.map { [$0] } ?? []) + lights }
}
