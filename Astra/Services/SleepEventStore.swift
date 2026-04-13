import Foundation

enum SleepEventStoreImportSource: CaseIterable {
    case legacyJSONFile

    func url(fileManager: FileManager = .default) -> URL {
        AppPaths.legacySleepEventsURL(fileManager: fileManager)
    }
}

protocol SleepEventStore {
    func append(_ event: SleepEvent) throws
    func recentEvents(limit: Int) throws -> [SleepEvent]
    func loadAllEvents() throws -> [SleepEvent]
}

protocol ObservedPowerIntervalStore {
    func append(_ interval: ObservedPowerInterval) throws
    func loadAllIntervals() throws -> [ObservedPowerInterval]
}

struct DiscardingObservedPowerIntervalStore: ObservedPowerIntervalStore {
    func append(_ interval: ObservedPowerInterval) throws {}

    func loadAllIntervals() throws -> [ObservedPowerInterval] {
        []
    }
}
