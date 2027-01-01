/// Every limit and default, with where it comes from.
public enum Limits {
    /// A supported light in range is offered within this time; after it the panel says what to check (DEC-STARTING-LIMITS).
    public static let finding: Double = 10
    /// A light that has not answered is shown as not found at this time; also how long a light is given to say
    /// whether it is on before a flash, and, from the start of putting it back, that it is as it was, however often it is
    /// lost meanwhile (DEC-STARTING-LIMITS).
    public static let reaching: Double = 10
    /// The default comfort limit (DEC-STARTING-LIMITS): the brightness for a call, and what is filled in when only another
    /// value has been chosen.
    public static let defaultBrightness = 30
    /// Daylight without a tint: the white for a call (DEC-LIGHTS-BORROWED-FOR-CALL), and what is filled in when none has
    /// been chosen (DEC-WHITE-OR-COLOUR).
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
    /// From green to magenta, with 0 for neither (NeewerLite and Neewer-Bridge). `LightProtocol` says which way the light
    /// counts.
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

    /// A light that has answered is asked again at this interval while the panel is open (DEC-LIGHT-STATE-SHOWN): a judged
    /// value. Together with `silence` it is less than the time within which a lost light is to be shown as out of reach.
    public static let askingRegularly: Double = 3
    /// A connected light that has answered nothing for this long is out of reach, and is connected anew
    /// (DEC-LIGHT-STATE-SHOWN): a judged value, long enough for three questions, so that a lost answer is made good.
    public static let silence: Double = 5

    /// The pause before trying again when a connection is refused or lost, so that a light that refuses, or fails each
    /// time, is not asked without rest.
    public static let retryPause: Double = 1
    /// The longest that quitting waits for the last commands: long enough to be sent, short enough not to be noticed.
    public static let quitting: Double = 1.5
    /// The longest that sleep is held back for the lights (DEC-STARTING-LIMITS).
    public static let sleeping: Double = 1.5

    /// How long no selected camera has to be in use for a call to end (DEC-STARTING-LIMITS).
    public static let hold: Double = 10
    /// The cameras are read again at this interval, in case a notice was missed (DEC-STARTING-LIMITS).
    public static let readingCameras: Double = 1
    /// How long a light may take to say whether it is on before it is lit for a call (DEC-STARTING-LIMITS).
    public static let askingFirst: Double = 0.5
    /// A light that has not confirmed what a call or its end asked of it is sent it again after this time: a judged value,
    /// longer than an answer takes, and short enough for three tries while sleep or quitting waits.
    public static let tryingAgain: Double = 0.4
    /// A light that has not confirmed a switch for this long says so (DEC-LIGHT-STATE-SHOWN): a judged value, long enough
    /// for three tries, so that one lost command is made good without a word, and shorter than `silence`.
    public static let confirming: Double = 1.5
}
