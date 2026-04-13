import Foundation

enum SleepPowerState: String, Equatable {
    case awake
    case sleeping
    case darkWake
    case unknown
}

struct SleepStateSnapshot: Equatable {
    let state: SleepPowerState
    let observedAt: Date
    let source: SleepEventSource

    var observedIntervalState: ObservedPowerIntervalState? {
        switch state {
        case .awake:
            return .awake
        case .sleeping:
            return .sleep
        case .darkWake:
            return source.supportsDarkWake ? .darkWake : nil
        case .unknown:
            return nil
        }
    }

    var persistedEventType: SleepEventType? {
        switch state {
        case .sleeping:
            return .sleep
        case .darkWake:
            return source.supportsDarkWake ? .darkWake : nil
        case .awake, .unknown:
            return nil
        }
    }
}

protocol SleepMonitoring: AnyObject {
    func start(onStateChange: @escaping (SleepStateSnapshot) -> Void)
    func stop()
}
