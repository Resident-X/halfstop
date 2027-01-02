/// Everything a person reads or hears in the panel and the window for measuring.
enum Texts {
    static let simulated = "Simulated lights. No real light is controlled."
    static let welcome = "Add your light to switch it, dim it and give it white or colour from here."
    static let addFirst = "Add a Light"
    static let addAnother = "Add Another Light"
    static let done = "Done"
    static let quit = "Quit Halfstop"
    static let shortcut = "Control-Shift-Command-L opens and closes this panel."

    // Bluetooth
    static let explainBluetooth = """
        Halfstop uses Bluetooth to find your lights and control them, and for nothing else. \
        macOS will ask you to allow it.
        """
    static let continueToBluetooth = "Continue"
    static let permissionForgotten = """
        macOS no longer has your permission for Halfstop to use Bluetooth. \
        Halfstop needs it to control your lights.
        """
    static let askAgain = "Ask Again"
    static let asking = "macOS is asking whether Halfstop may use Bluetooth. Choose Allow."
    static let declined = """
        Halfstop can't find or control lights, because it isn't allowed to use Bluetooth. \
        In System Settings, open Privacy & Security, then Bluetooth, and turn on Halfstop.
        """
    static let off = """
        Bluetooth is off, so Halfstop can't find or control lights. \
        Turn it on in System Settings, under Bluetooth.
        """
    static let openSettings = "Open System Settings"

    // Settings
    static let setAside = """
        Your saved lights and scenes couldn't be read, so Halfstop has started without them. \
        The old file was kept under another name. Please add your lights again.
        """
    static let cannotSetAside = """
        Your saved lights and scenes couldn't be read, and the file couldn't be moved out of the way. \
        Halfstop has left it alone, so changes you make now won't be kept.
        """
    static let cannotSave = "Halfstop couldn't save its settings. Your last change may be gone after a restart."

    // Adding
    static let looking = "Looking for lights…"
    static let found = "Lights found"
    static let offerHelp = "Flash a light to see which one it is, then name it and add it."
    static let searchPaused = "Halfstop will look for lights when Bluetooth is ready."
    static let nothingFound = """
        No new light found yet. Check that your light is switched on and near this Mac. \
        If the Neewer app on your phone is using it, close that app. Halfstop keeps looking.
        """
    static let flash = "Flash"
    static let flashing = "Flashing…"
    static let add = "Add"
    static func suggestedName(_ number: Int) -> String { "Light \(number)" }
    static func nameField(_ light: String) -> String { "Name for \(light)" }
    static func flash(_ light: String) -> String { "Flash \(light)" }
    static func add(_ light: String) -> String { "Add \(light)" }
    static let couldNotRead = """
        Halfstop couldn't find out whether this light is on, so it wasn't flashed. \
        Move it closer and try again.
        """
    static func couldNotPutBack(_ light: String, wasOn: Bool) -> String {
        "Halfstop couldn't check that \(light) is as it was before the flash. "
            + "It was \(wasOn ? "on" : "off"). If it's \(wasOn ? "off" : "on") now, use the switch on the light."
    }

    // Calls
    static let automatic = "Turn on lights for calls"
    static let onlySeesUse = "For this, Halfstop only sees that a camera is in use, and never its picture."
    static let cameras = "Cameras"
    static let noCameras = "No camera is connected."
    static let unnamedCamera = "Unnamed camera"
    static let notConnected = "Not connected"
    static func notConnected(_ camera: String) -> String { "\(camera), not connected" }
    static let cameraUsed = "Turns on lights"
    static let cameraLeftOut = "Left out"
    static let onForCall = "Lights are on for a call."
    private static let limit = value(.brightness, Limits.defaultBrightness)
    // Short, so that the offer below it is seen without scrolling on a small screen.
    static let usesDefault = "Calls use \(limit) and daylight white. Or set your lights and click Keep for Calls."
    static let usesOwn = "Calls use your own setting. To change it, set your lights and click Keep for Calls."
    static let heldToLimit = "Lights you set brighter than \(limit) come on at \(limit)."
    static func staysOff(_ light: String) -> String { "\(light) stays off." }
    static func takesDefault(_ light: String) -> String { "\(light) uses the default setting." }
    static let fromNextCall = "This counts from your next call."
    static let keepForCalls = "Keep for Calls"
    static let spokenKeepForCalls = "Keep the lights as they are now for calls"
    static let useDefault = "Use the Default"
    static let spokenUseDefault = "Use the default setting for calls"
    static let spokenUsesDefault = "Calls use the default setting"
    static let spokenUsesOwn = "Calls use your own setting"
    static let startPretendCall = "Start a Pretend Call"
    static let endPretendCall = "End the Pretend Call"

    // After login
    static let opensAfterLogin = "Open after login"
    static let offerLogin = "Open Halfstop after login, so your lights come on without you starting it?"
    static let acceptLogin = "Open After Login"
    static let declineLogin = "No Thanks"
    static let spokenDeclineLogin = "No thanks, don't open Halfstop after login"
    static let notAnswered = "Not chosen yet"
    static let loginAwaitsApproval = """
        Halfstop is switched off under Login Items in System Settings. Switch it on there to open it after login.
        """
    static let loginRefused = """
        macOS didn't allow this. Move Halfstop to the Applications folder, open it there, and try again.
        """
    static let loginStaysOn = "Switch Halfstop off under Login Items in System Settings."

    // Measuring what each light does
    static let measure = "See What Each Light Does"
    static let measuringNow = "Measuring Your Lights: Camera On"
    static let startMeasuring = "Start"
    static let tryAgain = "Try Again"
    static let measureAgain = "Measure Again"
    static let cameraToUse = "Camera"
    static let whatMeasuringShows = "See how much of the light on each side of your face comes from each light."
    static func howToSit(seconds: Int) -> String {
        """
        Your lights will go on and off for about \(seconds) seconds, and then return to how they are now. \
        Sit as you do on a call, look at the camera and keep still.
        """
    }
    static let whatCameraIsFor = """
        The camera is on only while Halfstop measures. Halfstop uses it to see how bright parts of the picture are \
        and where your eyes are. It never saves, shows or sends a picture.
        """
    static let willAskForCamera = "When you click Start, macOS will ask whether Halfstop may use the camera."
    static let askingForCamera = "macOS is asking whether Halfstop may use the camera. Choose Allow."
    static let cameraDeclined = """
        Halfstop can't measure, because it isn't allowed to use the camera. Everything else works without it. \
        In System Settings, open Privacy & Security, then Camera, and turn on Halfstop.
        """
    static func willBeLeftOut(_ light: String) -> String { "\(light) can't be reached, so it will be left out." }
    static func willGetDefault(_ light: String) -> String {
        "Halfstop doesn't know how \(light) is set. Afterwards it gets \(limit) and daylight white."
    }
    static let noLightAdded = "You have no lights in Halfstop. Add one from the menu bar to measure."
    static let noLightToMeasure = "None of your lights can be reached. Switch one on near this Mac."
    static let noCameraToMeasure = "No camera is connected. Connect one to measure."
    static let inCall = "You can't measure during a call. Start when the call is over."
    static let callJustOver = "A call has just ended. You can start in a few seconds."
    static func cameraInUse(_ camera: String) -> String {
        "Another app is using \(camera). You can start when it has stopped."
    }
    static let cameraJustUsed = "Halfstop has just used the camera. You can start again in a moment."
    static let cameraRuns = "Halfstop is using the camera."
    static let lookingForFace = "Looking for your face…"
    static func progress(_ picture: Int, of pictures: Int) -> String { "Keep still. Picture \(picture) of \(pictures)" }
    static func spokenKeepStill(_ seconds: Int) -> String { "Measuring. Keep still for about \(seconds) seconds." }
    static let spokenHalfDone = "Half done. Keep still."
    static let measured = "Done."
    static let restIsRoom = """
        Left and right are your own. The rest of the light comes from the room. \
        This stays here until you measure again or quit Halfstop.
        """

    static let lightRemovedSince = """
        Left and right are your own. You have removed a light since, so these figures are no longer right. \
        Measure again to see what your lights do now.
        """

    /// How long it takes as a rule, to the next five seconds.
    static func seconds(pictures: Int) -> Int { Int((Double(pictures) * Limits.pictureTime / 5).rounded(.up)) * 5 }

    static func problem(_ problem: MeasuringProblem) -> String {
        switch problem {
        case .noPicture: "The camera gave no picture. Check that it's connected and not covered, or choose another camera."
        case .noFace: """
            Halfstop couldn't see your face well enough. Sit so that your whole face is in the picture. \
            If the room is dark or there is a bright window behind you, switch your lights on first.
            """
        case .moved: "You moved too much, or left the picture. Keep still until it's done."
        case .roomLight: """
            The light in the room changed, so the result would be wrong. Wait until the sun is steady, \
            and leave other lamps and bright screens as they are.
            """
        case .tooBright: """
            Part of your face is too bright for the camera. Move your lights further away, or keep the sun off your face.
            """
        case .light(let name): """
            \(name) was lost, or didn't do as it was told. Check that it has power and is near this Mac.
            """
        case .cameraUsed: "Another app started to use a camera, so Halfstop stopped. Try again when that app has finished."
        case .cameraGone: "The camera was disconnected. Connect it again, or choose another one."
        case .setByHand: "You changed a light, so Halfstop stopped. Leave the lights alone until it's done."
        case .anotherLight: "You were adding a light, so Halfstop stopped. Try again when you have added it."
        case .removedLight: "You removed a light, so Halfstop stopped."
        case .slept: "Your Mac went to sleep, so Halfstop stopped."
        }
    }

    static func effect(_ id: LightID, _ name: String, _ effect: LightEffect) -> EffectRow {
        let sides = [("Left side", effect.left), ("Right side", effect.right)].map { title, share in
            // A more exact figure would claim more than the pictures can say.
            let share = share.map { ($0 * 20).rounded() / 20 }
            return EffectRow.Side(title: title, share: share,
                                  valueText: share.map { "\(Int(($0 * 100).rounded()))%" } ?? "Not known")
        }
        var text = switch effect.lights {
        case .mostlyLeft: "Mostly lights the left side of your face."
        case .mostlyRight: "Mostly lights the right side of your face."
        case .bothSides: "Lights both sides of your face about evenly."
        case .behind: "Lights what is behind you, and not your face."
        case .hardlyAnything: "Does hardly anything in this room."
        case nil: "Halfstop couldn't tell what it does."
        }
        if effect.lights != nil, sides.contains(where: { $0.share == nil }) {
            text += " How strong it is couldn't be told."
        }
        let figures = sides.filter { $0.share != nil }.map { "\($0.title), \($0.valueText)." }
        return EffectRow(id: id, name: name, text: text, sides: sides,
                         spoken: (["\(name):", text] + figures).joined(separator: " "))
    }

    static func leftOut(_ id: LightID, _ name: String) -> EffectRow {
        let text = "Left out, because it couldn't be reached."
        return EffectRow(id: id, name: name, text: text, sides: [], spoken: "\(name): \(text)")
    }

    // Lights
    static let allLights = "All Lights"
    static let lookingForLight = "Looking for this light…"
    static let notFound = """
        Not found. Check that it's switched on and near this Mac, and that the Neewer app on your phone isn't using it.
        """
    static let waitingForBluetooth = "Waiting for Bluetooth"
    static let unconfirmed = "Hasn't confirmed on or off yet"
    static func unconfirmed(_ light: String) -> String { "\(light) hasn't confirmed on or off yet" }
    static func notConfirmed(_ isOn: Bool) -> String { "\(isOn ? switchedOn : switchedOff), not confirmed yet" }
    static let confirmOnlyOnAndOff = "Your lights confirm only on and off, not brightness or colour."
    static let askToRemove = "Remove…"
    /// `lostScenes` are those in which no other light is on.
    static func removeQuestion(_ light: String, isInScene: Bool, lostScenes: [String]) -> String {
        "Remove \(light)? The light stays as it is now, and Halfstop leaves it alone."
            + (isInScene ? " It is also taken out of your scenes." : "")
            + (lostScenes.isEmpty ? "" : lostScenes.count == 1
                ? " This deletes the scene \(lostScenes[0]), as no other light is on in it."
                : " This deletes the scenes \(list(lostScenes)), as no other light is on in them.")
    }
    static let remove = "Remove"
    static func remove(_ light: String) -> String { "Remove \(light)" }
    static let cancel = "Cancel"
    static func spokenCancelRemoving(_ light: String) -> String { "Cancel, do not remove \(light)" }

    // Scenes
    static let scenes = "Scenes"
    static let whatScenesAre = "Save your lights as they are now, and bring them back with one click."
    static let askToSaveScene = "Save Scene…"
    static let spokenAskToSaveScene = "Save your lights as a scene"
    static func suggestedScene(_ number: Int) -> String { "Scene \(number)" }
    static let sceneNameField = "Name for the scene"
    static let save = "Save"
    static func save(_ scene: String) -> String { "Save the scene \(scene)" }
    static let replace = "Replace"
    static func replace(_ scene: String) -> String { "Replace the scene \(scene)" }
    static func spokenCancelSaving(_ scene: String) -> String { "Cancel, do not save the scene \(scene)" }
    /// Why a light is not saved as it is now. `keepsPart` is for one that stays as it was in the scene being replaced.
    static func notSaved(_ light: String, isInReach: Bool, keepsPart: Bool) -> String {
        "\(light) \(keepsPart ? "stays as it was in this scene" : "is left out"), because "
            + (isInReach ? "its brightness isn't set yet." : "Halfstop can't reach it.")
    }
    static let cannotSaveScene = """
        You can't save a scene now. It needs a light that Halfstop can reach, that is on, and that is set above 0%.
        """
    static func choose(_ scene: String) -> String { "Choose the scene \(scene)" }
    static let inReach = "At least one of its lights can be reached"
    static let outOfReach = "None of its lights can be reached"
    static let askToDelete = "Delete…"
    static func deleteQuestion(_ scene: String) -> String {
        "Delete \(scene)? Your lights stay as they are. You can't undo this."
    }
    static let delete = "Delete"
    static func delete(_ scene: String) -> String { "Delete the scene \(scene)" }
    static func spokenCancelDeleting(_ scene: String) -> String { "Cancel, do not delete the scene \(scene)" }

    private static func list(_ names: [String]) -> String {
        names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    static let match = "Match"
    static let spokenMatch = "Match the brightness of all lights"
    static let whiteOrColour = "White or colour"
    static let switchedOn = "On"
    static let switchedOff = "Off"
    static let notSet = "Not set"
    static let mixed = "Mixed"
    static func control(_ light: String, _ control: String) -> String { "\(light), \(control.lowercased())" }

    static func title(_ kind: ControlID.Kind) -> String {
        switch kind {
        case .brightness: "Brightness"
        case .warmth: "Warmth"
        case .tint: "Tint"
        case .hue: "Colour"
        case .strength: "Strength"
        }
    }

    static func ends(_ kind: ControlID.Kind) -> (low: String, high: String)? {
        switch kind {
        case .warmth: ("Warm", "Cool")
        case .tint: ("Green", "Magenta")
        case .brightness, .hue, .strength: nil
        }
    }

    static func value(_ kind: ControlID.Kind, _ value: Int) -> String {
        switch kind {
        case .brightness, .strength: "\(value)%"
        case .warmth: "\(value) K"
        case .tint: value == 0 ? "Neutral" : "\(abs(value)) \(value < 0 ? "green" : "magenta")"
        case .hue: colour(value)
        }
    }

    static func spokenValue(_ kind: ControlID.Kind, _ value: Int) -> String {
        switch kind {
        case .brightness, .strength: "\(value) percent"
        case .warmth: "\(value) kelvin"
        case .tint, .hue: Self.value(kind, value)
        }
    }

    /// Each name covers a twelfth of the rainbow, with its own colour in the middle.
    private static func colour(_ hue: Int) -> String {
        let names = ["Red", "Orange", "Yellow", "Lime", "Green", "Mint", "Turquoise", "Sky blue", "Blue", "Violet",
                     "Magenta", "Pink"]
        return names[(hue + 15) / 30 % names.count]
    }
}

extension LightSetting.Mode {
    public var title: String {
        switch self {
        case .white: "White"
        case .colour: "Colour"
        }
    }
}
