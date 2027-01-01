/// Every limit and default, with where it comes from.
public enum Limits {
    /// A supported light in range is offered within this time; after it the panel says what to check (DEC-STARTING-LIMITS).
    public static let finding: Double = 10
    /// A light that has not answered is shown as not found at this time; also how long a light is given to say
    /// whether it is on before a flash, and, from the start of putting it back, that it is as it was, however often it is
    /// lost meanwhile (DEC-STARTING-LIMITS).
    public static let reaching: Double = 10
    /// The brightness filled in when only another value has been chosen: the default comfort limit (DEC-STARTING-LIMITS).
    public static let defaultBrightness = 30
    /// The white filled in when none has been chosen: daylight without a tint (DEC-WHITE-OR-COLOUR).
    public static let defaultKelvin = 5600
    public static let defaultTint = 0
    /// The colour filled in when none has been chosen: a soft orange, as it may come on in the middle of a call
    /// (DEC-WHITE-OR-COLOUR).
    public static let defaultHue = 30
    public static let defaultStrength = 50

    /// The whole range of the lights, in percent.
    public static let brightness = 0...100
    /// The warmth the lights offer, and its steps (Neewer-Bridge).
    public static let kelvin = 2500...8500
    public static let kelvinStep = 100
    /// From green to magenta, with 0 for neither (NeewerLite and Neewer-Bridge).
    public static let tint = -50...50
    /// The colour in degrees around the rainbow. The lights also take 360, which is the same red as 0 (NeewerLite).
    public static let hue = 0...359
    /// How strong the colour is, in percent, from white (NeewerLite and Neewer-Bridge).
    public static let strength = 0...100

    /// The shortest time between two commands to one light (the owner's test on two TL97C-2).
    public static let spacing: Double = 0.06

    /// A flash is three switches away from how the light was, half a second each way (SOL-FIRST-LIGHT-APP).
    public static let flashes = 3
    public static let flashHalf: Double = 0.5

    /// A connected light that has not said whether it is on is asked again at this interval: a judged value, longer than
    /// any answer takes, and short enough that a lost one is hardly noticed.
    public static let askingAgain: Double = 2

    /// The pause before trying again when a connection is refused or lost, so that a light that refuses, or fails each
    /// time, is not asked without rest.
    public static let retryPause: Double = 1
    /// The longest that quitting waits for the last commands: long enough to be sent, short enough not to be noticed.
    public static let quitting: Double = 1.5
}
