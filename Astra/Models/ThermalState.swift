import Foundation

enum ThermalState: CaseIterable, Equatable {
    case nominal
    case fair
    case serious
    case critical
    case unknown

    init(systemThermalState: ProcessInfo.ThermalState) {
        switch systemThermalState {
        case .nominal:
            self = .nominal
        case .fair:
            self = .fair
        case .serious:
            self = .serious
        case .critical:
            self = .critical
        @unknown default:
            self = .unknown
        }
    }

    var titleKey: String {
        switch self {
        case .nominal:
            return "thermal.state.nominal"
        case .fair:
            return "thermal.state.fair"
        case .serious:
            return "thermal.state.serious"
        case .critical:
            return "thermal.state.critical"
        case .unknown:
            return "thermal.state.unknown"
        }
    }
}

enum ThermalObservationReason: Equatable {
    case initial
    case thermalStateDidChange
    case wake
    case manualRefresh
}

struct ThermalStateSnapshot: Equatable {
    let state: ThermalState
    let observedAt: Date
    let reason: ThermalObservationReason
}

struct ThermalStateChange: Equatable, Identifiable {
    let id: UUID
    let from: ThermalState
    let to: ThermalState
    let observedAt: Date
    let reason: ThermalObservationReason

    init(
        id: UUID = UUID(),
        from: ThermalState,
        to: ThermalState,
        observedAt: Date,
        reason: ThermalObservationReason
    ) {
        self.id = id
        self.from = from
        self.to = to
        self.observedAt = observedAt
        self.reason = reason
    }
}
