import Foundation

/// Qualcomm GAIA v1/v2 over BR/EDR RFCOMM framing and universal vivo / iQOO TWS protocol.
/// Compatible with vivo TWS 2 / 3 / 3 Pro / 4 / 4 Hi-Fi / 5 / 5 Hi-Fi / 5 Pro & iQOO TWS series.
public struct GaiaFrame: Sendable {
    public static let sof: UInt8 = 0xFF
    public static let flagChecksum: UInt8 = 0x01
    public static let flagLengthExt: UInt8 = 0x02
    public static let ackMask: UInt16 = 0x8000
    public static let cmdMask: UInt16 = 0x7FFF

    public let version: UInt8
    public let flags: UInt8
    public let vendorId: UInt16
    public let commandId: UInt16
    public let isAck: Bool
    public let payload: Data

    public var isSuccessAck: Bool {
        isAck && !payload.isEmpty && payload[0] == 0x00
    }

    public static func encode(
        vendorId: UInt16,
        commandId: UInt16,
        payload: Data = Data(),
        version: UInt8 = 1,
        isAck: Bool = false,
        useChecksum: Bool = false
    ) -> Data {
        let n = payload.count
        let lenExt = n > 255
        let flags: UInt8 = (useChecksum ? flagChecksum : 0) | (lenExt ? flagLengthExt : 0)
        var out = Data()
        out.reserveCapacity(8 + n + (lenExt ? 1 : 0) + (useChecksum ? 1 : 0))
        out.append(sof)
        out.append(version)
        out.append(flags)
        if lenExt {
            out.append(UInt8((n >> 8) & 0xFF))
            out.append(UInt8(n & 0xFF))
        } else {
            out.append(UInt8(n & 0xFF))
        }
        out.append(UInt8((vendorId >> 8) & 0xFF))
        out.append(UInt8(vendorId & 0xFF))
        let cmdWord: UInt16 = isAck ? (commandId | ackMask) : (commandId & cmdMask)
        out.append(UInt8((cmdWord >> 8) & 0xFF))
        out.append(UInt8(cmdWord & 0xFF))
        out.append(payload)
        if useChecksum {
            var xorVal: UInt8 = 0
            for b in out { xorVal ^= b }
            out.append(xorVal)
        }
        return out
    }

    public final class StreamDecoder {
        private var index = 0
        private var version: UInt8 = 1
        private var flags: UInt8 = 0
        private var payloadLen = 0
        private var lenHighByte = 0
        private var body = Data()
        private var xorAccum: UInt8 = 0

        public init() {}

        public func reset() {
            index = 0
            version = 1
            flags = 0
            payloadLen = 0
            lenHighByte = 0
            body.removeAll(keepingCapacity: true)
            xorAccum = 0
        }

        public func feed(_ data: Data) -> [GaiaFrame] {
            var result: [GaiaFrame] = []
            for b in data {
                if let f = feedByte(b) {
                    result.append(f)
                }
            }
            return result
        }

        private func feedByte(_ b: UInt8) -> GaiaFrame? {
            if index == 0 {
                guard b == GaiaFrame.sof else { return nil }
                xorAccum = b
                index = 1
                return nil
            }
            if index == 1 {
                version = b
                xorAccum ^= b
                index = 2
                return nil
            }
            if index == 2 {
                flags = b
                xorAccum ^= b
                index = 3
                return nil
            }
            let lenExt = (flags & GaiaFrame.flagLengthExt) != 0
            let hasChecksum = (flags & GaiaFrame.flagChecksum) != 0

            if index == 3 {
                xorAccum ^= b
                if lenExt {
                    lenHighByte = Int(b)
                } else {
                    payloadLen = Int(b)
                }
                index = 4
                return nil
            }
            if index == 4 && lenExt {
                xorAccum ^= b
                payloadLen = (lenHighByte << 8) | Int(b)
                index = 5
                return nil
            }

            let totalLen = 8 + payloadLen + (lenExt ? 1 : 0) + (hasChecksum ? 1 : 0)
            let checksumIdx = totalLen - 1

            if hasChecksum && index == checksumIdx {
                let frame = (xorAccum == b) ? buildFrame() : nil
                reset()
                return frame
            }

            xorAccum ^= b
            body.append(b)
            index += 1

            if index >= totalLen {
                let frame = buildFrame()
                reset()
                return frame
            }
            return nil
        }

        private func buildFrame() -> GaiaFrame? {
            guard body.count >= 4 else { return nil }
            let vendor = (UInt16(body[0]) << 8) | UInt16(body[1])
            let cmdWord = (UInt16(body[2]) << 8) | UInt16(body[3])
            let isAck = (cmdWord & GaiaFrame.ackMask) != 0
            let cmdId = cmdWord & GaiaFrame.cmdMask
            let payload = body.count > 4 ? Data(body[4...]) : Data()
            return GaiaFrame(
                version: version,
                flags: flags,
                vendorId: vendor,
                commandId: cmdId,
                isAck: isAck,
                payload: payload
            )
        }
    }
}

public enum TwsProtocol {
    // RFCOMM Service UUIDs in official priority order
    public static let gaiaNeoUuidBytes: [UInt8] = [
        0x00, 0x00, 0x08, 0x37, 0xD1, 0x02, 0x11, 0xE1,
        0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5
    ]
    public static let gaiaNeoCompatUuidBytes: [UInt8] = [
        0xA5, 0xA5, 0x00, 0x5B, 0x02, 0x00, 0x23, 0x9B,
        0xE1, 0x11, 0x02, 0xD1, 0x37, 0x08, 0x00, 0x00
    ]
    public static let gaiaLegacyUuidBytes: [UInt8] = [
        0x00, 0x00, 0x11, 0x07, 0xD1, 0x02, 0x11, 0xE1,
        0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5
    ]
    public static let vivoEb04UuidBytes: [UInt8] = [
        0x84, 0x86, 0xEB, 0x04, 0xD1, 0x02, 0x11, 0xE1,
        0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5
    ]
    public static let vivoEb03UuidBytes: [UInt8] = [
        0x84, 0x86, 0xEB, 0x03, 0xD1, 0x02, 0x11, 0xE1,
        0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5
    ]

    public static let vendorQualcomm: UInt16 = 0x000A
    public static let vendorVivo: UInt16 = 0x001B

    public static let cmdGetApiVersion: UInt16 = 0x0300
    public static let cmdSetNoiseMode: UInt16 = 0x0130
    public static let cmdGetBattery: UInt16 = 0x0207
    public static let cmdGetEarState: UInt16 = 0x020D
    public static let cmdGetNoiseMode: UInt16 = 0x0230
    public static let cmdEventNotify: UInt16 = 0x4003

    public static func buildGetApiVersion(version: UInt8 = 1) -> Data {
        GaiaFrame.encode(vendorId: vendorQualcomm, commandId: cmdGetApiVersion, version: version)
    }

    public static func buildGetNoiseMode(version: UInt8) -> Data {
        GaiaFrame.encode(vendorId: vendorVivo, commandId: cmdGetNoiseMode, version: version)
    }

    /// Adaptive set_noise_mode (0x0130) builder across all vivo / iQOO TWS generations:
    /// - 2 bytes (legacy models such as TWS 2): [mode, ancLevel]
    /// - 3 bytes (TWS 3 / TWS 3 Pro / iQOO TWS 1): [mode, ancLevel, transEffect]
    /// - 4..7+ bytes (TWS 4 / TWS 5 / adaptive-ANC models): preserves trailing firmware bytes from 0x8230.
    public static func buildSetNoiseMode(
        version: UInt8,
        mode: Int,
        ancLevel: Int,
        transEffect: Int,
        templatePayload: [UInt8]? = nil
    ) -> Data {
        var bytes: [UInt8]
        if let tpl = templatePayload, tpl.count >= 2 {
            bytes = tpl
            bytes[0] = UInt8(mode & 0xFF)
            bytes[1] = UInt8(ancLevel & 0xFF)
            if bytes.count >= 3 {
                bytes[2] = UInt8(transEffect & 0xFF)
            }
        } else {
            bytes = [UInt8(mode & 0xFF), UInt8(ancLevel & 0xFF), UInt8(transEffect & 0xFF)]
        }
        return GaiaFrame.encode(vendorId: vendorVivo, commandId: cmdSetNoiseMode, payload: Data(bytes), version: version)
    }

    public static func buildGetBattery(version: UInt8) -> Data {
        GaiaFrame.encode(vendorId: vendorVivo, commandId: cmdGetBattery, version: version)
    }

    public static func buildGetEarState(version: UInt8) -> Data {
        GaiaFrame.encode(vendorId: vendorVivo, commandId: cmdGetEarState, version: version)
    }

    public static func buildEventAck(version: UInt8, commandId: UInt16) -> Data {
        GaiaFrame.encode(vendorId: vendorVivo, commandId: commandId, payload: Data([0x00]), version: version, isAck: true)
    }
}
