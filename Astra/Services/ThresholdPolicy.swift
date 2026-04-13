import Foundation

struct ManualThresholdPolicyConfiguration: Equatable {
    let warningThreshold: Double
    let exceededThreshold: Double
    let warningHysteresis: Double
    let exceededHysteresis: Double
    let cooldown: TimeInterval
    let minSamplesForDecision: Int

    static let `default` = ManualThresholdPolicyConfiguration(
        warningThreshold: 80,
        exceededThreshold: 120,
        warningHysteresis: 8,
        exceededHysteresis: 12,
        cooldown: 120,
        minSamplesForDecision: 1
    )
}

enum ThresholdMonitoringMode: Equatable {
    case disabled
    case manual(ManualThresholdPolicyConfiguration)
}

struct ThresholdMonitoringSettings: Equatable {
    let mode: ThresholdMonitoringMode

    static let `default` = ThresholdMonitoringSettings(mode: .manual(.default))
    static let disabled = ThresholdMonitoringSettings(mode: .disabled)

    var isEnabled: Bool {
        switch mode {
        case .disabled:
            return false
        case .manual:
            return true
        }
    }

    func makePolicy() -> ThresholdPolicy? {
        switch mode {
        case .disabled:
            return nil
        case .manual(let configuration):
            return ThresholdPolicy(configuration: configuration)
        }
    }

    var manualConfiguration: ManualThresholdPolicyConfiguration? {
        switch mode {
        case .disabled:
            return nil
        case .manual(let configuration):
            return configuration
        }
    }
}

enum ThresholdPolicyState: Equatable {
    case insufficientData
    case normal
    case approaching
    case exceeded
}

enum ThresholdPolicyAction: Equatable {
    case none
    case approaching
    case exceeded
    case recovered
}

struct ThresholdPolicyInput: Equatable {
    let timestamp: Date
    let value: Double
    let sampleCount: Int
}

struct ThresholdPolicyOutput: Equatable {
    let state: ThresholdPolicyState
    let action: ThresholdPolicyAction
}

struct ThresholdPolicyRuntimeState: Equatable {
    var status: ThresholdPolicyState
    var lastAlertAt: Date?
    var lastAlertAction: ThresholdPolicyAction?
    var lastRecoveryAt: Date?
}

struct ThresholdPolicy {
    let configuration: ManualThresholdPolicyConfiguration
    private(set) var state: ThresholdPolicyRuntimeState

    init(configuration: ManualThresholdPolicyConfiguration = .default) {
        self.configuration = configuration
        self.state = ThresholdPolicyRuntimeState(
            status: .insufficientData,
            lastAlertAt: nil,
            lastAlertAction: nil,
            lastRecoveryAt: nil
        )
    }

    mutating func update(_ input: ThresholdPolicyInput) -> ThresholdPolicyOutput {
        guard input.sampleCount >= configuration.minSamplesForDecision, input.value.isFinite else {
            state.status = .insufficientData
            return ThresholdPolicyOutput(state: .insufficientData, action: .none)
        }

        let nextState = nextState(for: input.value)
        let candidateAction = action(from: state.status, to: nextState)
        let action = resolvedAction(candidateAction, timestamp: input.timestamp)

        state.status = nextState
        if shouldRecordAlert(action) {
            state.lastAlertAt = input.timestamp
            state.lastAlertAction = action
            state.lastRecoveryAt = nil
        } else if action == .recovered {
            state.lastRecoveryAt = input.timestamp
        }

        return ThresholdPolicyOutput(state: nextState, action: action)
    }

    private func nextState(for value: Double) -> ThresholdPolicyState {
        let warningExitThreshold = configuration.warningThreshold - configuration.warningHysteresis
        let exceededExitThreshold = configuration.exceededThreshold - configuration.exceededHysteresis

        switch state.status {
        case .insufficientData, .normal:
            if value >= configuration.exceededThreshold {
                return .exceeded
            }
            if value >= configuration.warningThreshold {
                return .approaching
            }
            return .normal

        case .approaching:
            if value >= configuration.exceededThreshold {
                return .exceeded
            }
            if value < warningExitThreshold {
                return .normal
            }
            return .approaching

        case .exceeded:
            if value >= exceededExitThreshold {
                return .exceeded
            }
            if value >= warningExitThreshold {
                return .approaching
            }
            return .normal
        }
    }

    private func resolvedAction(_ candidate: ThresholdPolicyAction, timestamp: Date) -> ThresholdPolicyAction {
        if candidate == .approaching,
           let lastRecoveryAt = state.lastRecoveryAt,
           timestamp.timeIntervalSince(lastRecoveryAt) < configuration.cooldown {
            return .none
        }

        guard shouldRecordAlert(candidate) else {
            return candidate
        }

        guard candidate == state.lastAlertAction,
              let referenceDate = cooldownReferenceDate(),
              timestamp.timeIntervalSince(referenceDate) < configuration.cooldown
        else {
            return candidate
        }

        return .none
    }

    private func cooldownReferenceDate() -> Date? {
        switch (state.lastAlertAt, state.lastRecoveryAt) {
        case let (lastAlertAt?, lastRecoveryAt?):
            return max(lastAlertAt, lastRecoveryAt)
        case let (lastAlertAt?, nil):
            return lastAlertAt
        case let (nil, lastRecoveryAt?):
            return lastRecoveryAt
        case (nil, nil):
            return nil
        }
    }

    private func shouldRecordAlert(_ action: ThresholdPolicyAction) -> Bool {
        switch action {
        case .approaching, .exceeded:
            return true
        case .none, .recovered:
            return false
        }
    }

    private func action(from: ThresholdPolicyState, to: ThresholdPolicyState) -> ThresholdPolicyAction {
        switch (from, to) {
        case (.normal, .approaching), (.insufficientData, .approaching):
            return .approaching
        case (_, .exceeded) where from != .exceeded:
            return .exceeded
        case (.approaching, .normal), (.exceeded, .normal):
            return .recovered
        default:
            return .none
        }
    }
}
