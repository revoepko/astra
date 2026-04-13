import Foundation

protocol PowerReading {
    func readSystemPowerWatts() -> PowerReadingResult
}

enum PowerReadingResult {
    case success(Double)
    case readFailed
    case invalidValue

    var watts: Double? {
        switch self {
        case .success(let watts):
            return watts
        case .readFailed, .invalidValue:
            return nil
        }
    }

    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
