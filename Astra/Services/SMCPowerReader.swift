import Foundation
import IOKit

final class SMCPowerReader: PowerReading {
    private static let maximumReasonableWatts: Double = 2000
    private static let callStructSize = 80
    private static let keyOffset = 0
    private static let sizeOffset = 28
    private static let commandOffset = 42
    private static let valueOffset = 48
    private static let readCommand: UInt8 = 5
    private static let valueSize: UInt32 = 4
    private static let pstrKey = makeKey("PSTR")

    func readSystemPowerWatts() -> PowerReadingResult {
        guard Self.isCallStructLayoutValid() else { return .readFailed }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return .readFailed }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, 1, &connection) == kIOReturnSuccess else {
            return .readFailed
        }
        defer { IOServiceClose(connection) }

        var input = Data(count: Self.callStructSize)
        var output = Data(count: Self.callStructSize)

        input.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: Self.pstrKey, toByteOffset: Self.keyOffset, as: UInt32.self)
            raw.storeBytes(of: Self.valueSize, toByteOffset: Self.sizeOffset, as: UInt32.self)
            raw.storeBytes(of: Self.readCommand, toByteOffset: Self.commandOffset, as: UInt8.self)
        }

        var outputSize = Self.callStructSize
        let result = input.withUnsafeBytes { inputBytes in
            output.withUnsafeMutableBytes { outputBytes in
                IOConnectCallStructMethod(
                    connection,
                    2,
                    inputBytes.baseAddress,
                    input.count,
                    outputBytes.baseAddress,
                    &outputSize
                )
            }
        }

        guard result == kIOReturnSuccess else { return .readFailed }
        return Self.decodePSTRValue(from: output, outputSize: outputSize)
    }

    static func decodePSTRValue(from output: Data, outputSize: Int) -> PowerReadingResult {
        guard isCallStructLayoutValid(callStructSize: outputSize) else { return .readFailed }
        guard output.count >= outputSize else { return .readFailed }
        guard Self.valueSize == 4 else { return .readFailed }

        var value = Float32(0)
        _ = withUnsafeMutableBytes(of: &value) { destination in
            output.copyBytes(to: destination, from: Self.valueOffset..<(Self.valueOffset + Int(Self.valueSize)))
        }

        return classifyPSTRWatts(Double(value))
    }

    static func isCallStructLayoutValid(
        callStructSize: Int = callStructSize,
        keyOffset: Int = keyOffset,
        sizeOffset: Int = sizeOffset,
        commandOffset: Int = commandOffset,
        valueOffset: Int = valueOffset,
        valueSize: Int = Int(valueSize)
    ) -> Bool {
        guard
            callStructSize >= 0,
            keyOffset >= 0,
            sizeOffset >= 0,
            commandOffset >= 0,
            valueOffset >= 0,
            valueSize > 0
        else {
            return false
        }

        let keyFieldEnd = keyOffset + 4
        let sizeFieldEnd = sizeOffset + 4
        let commandFieldEnd = commandOffset + 1
        return keyFieldEnd <= sizeOffset &&
            sizeFieldEnd <= commandOffset &&
            commandFieldEnd <= valueOffset &&
            valueOffset + valueSize <= callStructSize
    }

    static func classifyPSTRWatts(_ watts: Double) -> PowerReadingResult {
        guard watts.isFinite else { return .invalidValue }
        guard watts > 0 else { return .invalidValue }
        guard watts <= maximumReasonableWatts else { return .invalidValue }
        return .success(watts)
    }

    private static func makeKey(_ string: String) -> UInt32 {
        string.utf8.reduce(0) { partialResult, byte in
            (partialResult << 8) + UInt32(byte)
        }
    }
}
