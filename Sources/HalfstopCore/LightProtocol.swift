/// What is said to and heard from a TL97C light. The facts come from NeewerLite and Neewer-Bridge, both credited in the
/// README, and from the owner's test on two TL97C-2 lights.
public enum LightProtocol {
    public static let service = "69400001-B5A3-F393-E0A9-E50E24DCCA99"
    public static let write = "69400002-B5A3-F393-E0A9-E50E24DCCA99"
    public static let notify = "69400003-B5A3-F393-E0A9-E50E24DCCA99"

    public static func isSupported(name: String) -> Bool {
        let name = name.uppercased()
        return name == "NEEWER-TL97C" || name.hasPrefix("NEEWER-TL97C-")
    }

    static func power(_ on: Bool) -> [UInt8] { frame(0x81, [on ? 1 : 2]) }

    static let askPower = frame(0x85, [])

    static func white(_ white: White) -> [UInt8] {
        let neutralTint: UInt8 = 50
        return frame(0x87, [UInt8(white.brightness), UInt8(white.kelvin / 100), neutralTint, 0])
    }

    /// Whether the light says it is on, or nothing if this is not an answer about power.
    static func powerAnswer(_ bytes: [UInt8]) -> Bool? {
        switch bytes {
        case frame(0x02, [1]): true
        case frame(0x02, [2]): false
        default: nil
        }
    }

    static func frame(_ tag: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let body = [0x78, tag, UInt8(payload.count)] + payload
        return body + [body.reduce(0, &+)]
    }
}
