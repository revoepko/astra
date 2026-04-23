import Foundation

enum SleepEventType: String, Codable, CaseIterable {
    case sleep
    case darkWake

    var displayName: String {
        switch self {
        case .sleep:
            return AppLocalization.localized("sleep.sleep")
        case .darkWake:
            return AppLocalization.localized("sleep.darkWake")
        }
    }
}

enum SleepEventSource: String, Codable {
    case powerManagement
    case workspaceFallback

    var supportsDarkWake: Bool {
        switch self {
        case .powerManagement:
            return true
        case .workspaceFallback:
            return false
        }
    }
}

enum ObservedPowerIntervalState: String, Codable, CaseIterable {
    case awake
    case sleep
    case darkWake

    var displayName: String {
        switch self {
        case .awake:
            return AppLocalization.localized("sleep.awake")
        case .sleep:
            return AppLocalization.localized("sleep.sleep")
        case .darkWake:
            return AppLocalization.localized("sleep.darkWake")
        }
    }
}

struct SleepEvent: Codable, Equatable, Identifiable {
    let id: UUID
    let startAt: Date
    let endAt: Date
    let type: SleepEventType
    let source: SleepEventSource

    init(
        id: UUID = UUID(),
        startAt: Date,
        endAt: Date,
        type: SleepEventType,
        source: SleepEventSource = .workspaceFallback
    ) {
        self.id = id
        self.startAt = startAt
        self.endAt = endAt
        self.type = type
        self.source = source
    }

    var duration: TimeInterval {
        endAt.timeIntervalSince(startAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case startAt
        case endAt
        case type
        case source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startAt = try container.decode(Date.self, forKey: .startAt)
        endAt = try container.decode(Date.self, forKey: .endAt)
        type = try container.decode(SleepEventType.self, forKey: .type)
        source = try container.decodeIfPresent(SleepEventSource.self, forKey: .source) ?? .workspaceFallback
    }
}

struct ObservedPowerInterval: Codable, Equatable, Identifiable {
    let id: UUID
    let startAt: Date
    let endAt: Date
    let state: ObservedPowerIntervalState
    let source: SleepEventSource
    let observedSessionID: UUID

    init(
        id: UUID = UUID(),
        startAt: Date,
        endAt: Date,
        state: ObservedPowerIntervalState,
        source: SleepEventSource,
        observedSessionID: UUID
    ) {
        self.id = id
        self.startAt = startAt
        self.endAt = endAt
        self.state = state
        self.source = source
        self.observedSessionID = observedSessionID
    }

    var duration: TimeInterval {
        endAt.timeIntervalSince(startAt)
    }
}
