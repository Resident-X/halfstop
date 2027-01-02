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

    // Measuring what each light does. All of it is from DEC-STARTING-LIMITS, unless it says otherwise.

    /// How far a light's share of the light on a side of the face may be wrong, for it to be given at all.
    public static let shareTolerance = 0.1
    /// How much of the brightness of a picture one steady room may leave unexplained.
    public static let unexplained = 0.06
    /// What the half level may really be, as lights do not dim exactly as told.
    public static let halfLevels = [0.45, 0.55]
    /// How far the camera may have moved its exposure, compared with how far it seems to have.
    public static let exposureFreedoms = [0.3, 3]
    /// With three or more lights, two whose patterns agree to more than this cannot be told apart.
    public static let likeness = 0.97
    /// A light with less than this share of the light on a side does nothing that is worth a word there: a judged value, the
    /// same as the tolerance, as less cannot be told from nothing.
    public static let noticeableShare = 0.1
    /// A light favours a side that gets this much more of it than the other: a judged value.
    public static let favouredSide = 1.25
    /// A face that has moved by more than this, or changed in size by more than that, of the distance between the eyes.
    public static let moving = 0.35
    public static let resizing = 0.15
    /// A face is not looked for where its place is darker than this, or than this part of the background.
    public static let darkestFace = 0.02
    public static let darkestAgainstBackground = 0.25
    /// A part is too bright to be read if more than this of it is as bright as the camera can show: a judged value, which
    /// leaves room for a shine on the skin.
    public static let clipped = 0.05

    /// The brightness for measuring, which is the default comfort limit. The white is daylight.
    public static let measuringBrightness = defaultBrightness
    /// A picture is taken no sooner than `settling` and no later than `unsettled` after the lights have done as told.
    public static let settling: Double = 1
    public static let unsettled: Double = 4
    /// The camera is read at this interval, and a picture is the mean of this many readings, which is one second of them.
    public static let readingPictures: Double = 0.2
    public static let readingsInPicture = 6
    /// The camera has settled when the two halves of a picture differ by less than this: a judged value.
    public static let unsteady = 0.02
    /// How long to wait for a picture, for a light to do as told, and for a face before the first light changes.
    public static let givingUpMeasuring: Double = 5
    /// How long after the application let go of a camera its being in use is not yet taken for a call
    /// (DEC-MEASURING-GIVES-WAY).
    public static let ownUse: Double = 2
    /// How long one picture takes as a rule, to say beforehand how long a measurement takes: a judged value.
    public static let pictureTime: Double = 2.5
}
