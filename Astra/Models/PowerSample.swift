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
            return AppLocalization.localized("powerSample.quality.readFailed")
        }

        if isInvalidValue {
            return AppLocalization.localized("powerSample.quality.invalidValue")
        }

        if isSuspectJump {
            return AppLocalization.localized("powerSample.quality.suspectJump")
        }

        return AppLocalization.localized("powerSample.quality.normal")
    }
}

struct PowerEnergyUsage: Equatable {
    let today: Double?
    let week: Double?
    let month: Double?

    static let empty = PowerEnergyUsage(today: nil, week: nil, month: nil)
}
