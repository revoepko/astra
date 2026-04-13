import Foundation

struct PowerSample: Equatable {
    let timestamp: Date
    let watts: Double
    let stateFlags: UInt8

    struct QualityFlags {
        static let readFailed: UInt8 = 1 << 0
        static let invalidValue: UInt8 = 1 << 1
        static let suspectJump: UInt8 = 1 << 2
    }

    var isReadFailed: Bool {
        (stateFlags & QualityFlags.readFailed) != 0
    }

    var isInvalidValue: Bool {
        (stateFlags & QualityFlags.invalidValue) != 0
    }

    var isSuspectJump: Bool {
        (stateFlags & QualityFlags.suspectJump) != 0
    }

    var hasQualityIssue: Bool {
        isReadFailed || isInvalidValue || isSuspectJump
    }

    var hasQualityStop: Bool {
        isReadFailed || isInvalidValue
    }

    var isUsableForIntegration: Bool {
        watts.isFinite && !hasQualityStop
    }

    var qualityStateDisplay: String {
        if isReadFailed {
            return "읽기 실패"
        }

        if isInvalidValue {
            return "비정상 값"
        }

        if isSuspectJump {
            return "의심 점프"
        }

        return "정상"
    }
}

struct PowerEnergyUsage: Equatable {
    let today: Double?
    let week: Double?
    let month: Double?

    static let empty = PowerEnergyUsage(today: nil, week: nil, month: nil)
}
