import Foundation

enum ControlPacket {
    static let actionDown: UInt8 = 0
    static let actionUp: UInt8 = 1
    static let actionMove: UInt8 = 2

    static let keycodeHome: Int32 = 3
    static let keycodeBack: Int32 = 4
    static let keycodeEnter: Int32 = 66
    static let keycodeDel: Int32 = 67
    static let keycodeAppSwitch: Int32 = 187
    static let keycodePaste: Int32 = 279

    static func touchEvent(action: UInt8, pointerId: UInt8, x: Float, y: Float, offsetTime: Int32) -> Data {
        var nx = x
        var ny = y
        var act = action
        if nx < 0 || nx > 1 || ny < 0 || ny > 1 {
            nx = min(max(nx, 0), 1)
            ny = min(max(ny, 0), 1)
            act = actionUp
        }
        var data = Data(capacity: 15)
        data.append(1)
        data.append(act)
        data.append(pointerId)
        appendFloatBE(&data, nx)
        appendFloatBE(&data, ny)
        appendInt32BE(&data, offsetTime)
        return data
    }

    static func keyEvent(key: Int32, meta: Int32 = 0) -> Data {
        var data = Data(capacity: 9)
        data.append(2)
        appendInt32BE(&data, key)
        appendInt32BE(&data, meta)
        return data
    }

    static func keyEvent(for char: Character) -> Data? {
        guard let ascii = char.asciiValue else { return nil }
        let shift: Int32 = 1 // KeyEvent.META_SHIFT_ON
        var key: Int32 = 0
        var meta: Int32 = 0

        switch ascii {
        case 97...122: key = 29 + Int32(ascii - 97) // a-z
        case 65...90:  key = 29 + Int32(ascii - 65); meta = shift // A-Z
        case 48...57:  key = 7 + Int32(ascii - 48) // 0-9
        case 32: key = 62 // space
        case 10: key = 66 // enter
        case 9:  key = 61 // tab
        case 44: key = 55 // ,
        case 46: key = 56 // .
        case 47: key = 76 // /
        case 39: key = 75 // '
        case 59: key = 74 // ;
        case 91: key = 71 // [
        case 93: key = 72 // ]
        case 92: key = 73 // \
        case 45: key = 69 // -
        case 61: key = 70 // =
        case 96: key = 68 // `
        case 33: key = 8; meta = shift // !
        case 64: key = 9; meta = shift // @
        case 35: key = 10; meta = shift // #
        case 36: key = 11; meta = shift // $
        case 37: key = 12; meta = shift // %
        case 94: key = 13; meta = shift // ^
        case 38: key = 14; meta = shift // &
        case 42: key = 15; meta = shift // *
        case 40: key = 16; meta = shift // (
        case 41: key = 7; meta = shift // )
        case 95: key = 69; meta = shift // _
        case 43: key = 70; meta = shift // +
        case 123: key = 71; meta = shift // {
        case 125: key = 72; meta = shift // }
        case 124: key = 73; meta = shift // |
        case 58: key = 74; meta = shift // :
        case 34: key = 75; meta = shift // "
        case 60: key = 55; meta = shift // <
        case 62: key = 56; meta = shift // >
        case 63: key = 76; meta = shift // ?
        case 126: key = 68; meta = shift // ~
        default: return nil
        }
        return keyEvent(key: key, meta: meta)
    }

    static func clipboardEvent(_ text: String) -> Data? {
        let utf8 = Data(text.utf8)
        guard !utf8.isEmpty, utf8.count <= 5000 else { return nil }
        var data = Data(capacity: 5 + utf8.count)
        data.append(3)
        appendInt32BE(&data, Int32(utf8.count))
        data.append(utf8)
        return data
    }

    static func keepAlive() -> Data {
        Data([4])
    }

    static func changeResolution(ratio: Float) -> Data {
        var data = Data(capacity: 5)
        data.append(5)
        appendFloatBE(&data, ratio)
        return data
    }

    static func changeResolution(width: Int32, height: Int32) -> Data {
        var data = Data(capacity: 9)
        data.append(9)
        appendInt32BE(&data, width)
        appendInt32BE(&data, height)
        return data
    }

    static func rotateEvent() -> Data {
        Data([6])
    }

    static func lightEvent(on: Bool) -> Data {
        // Android Display.STATE_ON = 2, STATE_UNKNOWN = 0
        Data([7, on ? 2 : 0])
    }

    static func powerEvent(mode: Int32) -> Data {
        // -1 toggle, 1 wake, 0 lock
        var data = Data(capacity: 5)
        data.append(8)
        appendInt32BE(&data, mode)
        return data
    }

    static func reverseVideoStart(width: Int32, height: Int32, rotation: Int32, sps: Data, pps: Data) -> Data {
        var data = Data(capacity: 25 + sps.count + pps.count)
        data.append(10)
        appendInt32BE(&data, 1)
        appendInt32BE(&data, width)
        appendInt32BE(&data, height)
        appendInt32BE(&data, rotation)
        appendInt32BE(&data, Int32(sps.count))
        data.append(sps)
        appendInt32BE(&data, Int32(pps.count))
        data.append(pps)
        return data
    }

    static func reverseVideoStop() -> Data {
        var data = Data(capacity: 5)
        data.append(10)
        appendInt32BE(&data, 0)
        return data
    }

    static func reverseVideoFrame(pts: Int64, payload: Data) -> Data {
        var data = Data(capacity: 13 + payload.count)
        data.append(11)
        appendInt64BE(&data, pts)
        appendInt32BE(&data, Int32(payload.count))
        data.append(payload)
        return data
    }

    private static func appendInt32BE(_ data: inout Data, _ v: Int32) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func appendInt64BE(_ data: inout Data, _ v: Int64) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func appendFloatBE(_ data: inout Data, _ v: Float) {
        var be = v.bitPattern.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
}
