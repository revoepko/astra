import Foundation

struct LegacyStoreBootstrap {
    let sampleStoreURL: URL
    let sleepEventStoreURL: URL

    init(fileManager: FileManager = .default) {
        sampleStoreURL = AppPaths.sampleStoreURL(fileManager: fileManager)
        sleepEventStoreURL = AppPaths.sleepEventStoreURL(fileManager: fileManager)
    }

    init(sampleStoreURL: URL, sleepEventStoreURL: URL) {
        self.sampleStoreURL = sampleStoreURL
        self.sleepEventStoreURL = sleepEventStoreURL
    }

    func makeSampleStore() -> SampleStore {
        BinarySampleStore(url: sampleStoreURL)
    }

    func makeSleepEventStore() -> SleepEventStore {
        JSONSleepEventStore(url: sleepEventStoreURL)
    }
}

struct LegacyStoreImportSnapshot {
    let samples: [PowerSample]
    let sleepEvents: [SleepEvent]
}

final class LegacyStoreImportCollector {
    private let sampleStore: SampleStore
    private let sleepEventStore: SleepEventStore

    init(sampleStore: SampleStore, sleepEventStore: SleepEventStore) {
        self.sampleStore = sampleStore
        self.sleepEventStore = sleepEventStore
    }

    func loadSnapshot() throws -> LegacyStoreImportSnapshot {
        let samples = try sampleStore.loadAllSamples().sorted { $0.timestamp < $1.timestamp }
        let sleepEvents = try sleepEventStore.loadAllEvents().sorted { $0.startAt < $1.startAt }
        return LegacyStoreImportSnapshot(
            samples: samples,
            sleepEvents: sleepEvents
        )
    }
}
