import Foundation

final class JSONSleepEventStore: SleepEventStore {
    private let url: URL
    private let fileManager: FileManager
    private let accessQueue = DispatchQueue(label: "com.astra.json-sleep-event-store")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var didCleanBackups = false
    static let maximumFileSize = 4 * 1024 * 1024
    private static let retentionWindow: TimeInterval = 30 * 24 * 60 * 60

    init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        ensureStorageReady()
    }

    func append(_ event: SleepEvent) throws {
        try accessQueue.sync {
            var events = try loadAllLocked()
            events.append(event)
            events = pruneOldEvents(events, referenceDate: event.endAt)
            let data = try encoder.encode(events)
            try AppPaths.writeStoreFile(data, to: url, fileManager: fileManager)
        }
    }

    func recentEvents(limit: Int) throws -> [SleepEvent] {
        try accessQueue.sync {
            let events = try loadAllLocked().sorted { $0.endAt > $1.endAt }
            return Array(events.prefix(limit))
        }
    }

    func loadAllEvents() throws -> [SleepEvent] {
        try accessQueue.sync {
            try loadAllLocked().sorted { $0.startAt < $1.startAt }
        }
    }

    private func loadAllLocked() throws -> [SleepEvent] {
        ensureStorageReady()
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return [] }
        do {
            return try decoder.decode([SleepEvent].self, from: data)
        } catch {
            guard moveStoreAsideIfPossible(reason: "corrupt") != nil else {
                throw error
            }
            try writeEmptyStore()
            return []
        }
    }

    private func pruneOldEvents(_ events: [SleepEvent], referenceDate: Date) -> [SleepEvent] {
        let cutoff = referenceDate.addingTimeInterval(-Self.retentionWindow)
        return events.filter { $0.endAt >= cutoff }
    }

    private func ensureStorageReady() {
        let directory = url.deletingLastPathComponent()
        AppPaths.ensureStoreDirectory(at: directory, fileManager: fileManager)
        cleanupBackupsIfNeeded()
        if !fileManager.fileExists(atPath: url.path) {
            try? writeEmptyStore()
            return
        }

        guard let fileSize = currentFileSize() else {
            try? writeEmptyStore()
            return
        }

        if fileSize == 0 {
            try? writeEmptyStore()
            return
        }

        if fileSize > Self.maximumFileSize {
            _ = moveStoreAsideIfPossible(reason: "oversize")
            try? writeEmptyStore()
            return
        }
        AppPaths.applyOwnerReadWriteFilePermissions(to: url, fileManager: fileManager)
    }

    private func currentFileSize() -> Int? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber
        else {
            return nil
        }

        return fileSize.intValue
    }

    private func writeEmptyStore() throws {
        try AppPaths.writeStoreFile(Data("[]".utf8), to: url, fileManager: fileManager)
    }

    private func moveStoreAsideIfPossible(reason: String) -> URL? {
        StoreBackupCleanup.moveStoreAside(url: url, fileManager: fileManager, reason: reason)
    }

    private func cleanupBackupsIfNeeded() {
        guard !didCleanBackups else { return }
        StoreBackupCleanup.cleanupBackups(for: url, fileManager: fileManager)
        didCleanBackups = true
    }
}

final class JSONObservedPowerIntervalStore: ObservedPowerIntervalStore {
    private let url: URL
    private let fileManager: FileManager
    private let accessQueue = DispatchQueue(label: "com.astra.json-observed-power-interval-store")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var didCleanBackups = false
    static let maximumFileSize = 4 * 1024 * 1024
    private static let retentionWindow: TimeInterval = 30 * 24 * 60 * 60

    init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        ensureStorageReady()
    }

    func append(_ interval: ObservedPowerInterval) throws {
        try accessQueue.sync {
            var intervals = try loadAllLocked()
            intervals.append(interval)
            intervals = pruneOldIntervals(intervals, referenceDate: interval.endAt)
            let data = try encoder.encode(intervals)
            try AppPaths.writeStoreFile(data, to: url, fileManager: fileManager)
        }
    }

    func loadAllIntervals() throws -> [ObservedPowerInterval] {
        try accessQueue.sync {
            try loadAllLocked().sorted { $0.startAt < $1.startAt }
        }
    }

    private func loadAllLocked() throws -> [ObservedPowerInterval] {
        ensureStorageReady()
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return [] }
        do {
            return try decoder.decode([ObservedPowerInterval].self, from: data)
        } catch {
            guard moveStoreAsideIfPossible(reason: "corrupt") != nil else {
                throw error
            }
            try writeEmptyStore()
            return []
        }
    }

    private func pruneOldIntervals(_ intervals: [ObservedPowerInterval], referenceDate: Date) -> [ObservedPowerInterval] {
        let cutoff = referenceDate.addingTimeInterval(-Self.retentionWindow)
        return intervals.filter { $0.endAt >= cutoff }
    }

    private func ensureStorageReady() {
        let directory = url.deletingLastPathComponent()
        AppPaths.ensureStoreDirectory(at: directory, fileManager: fileManager)
        cleanupBackupsIfNeeded()
        if !fileManager.fileExists(atPath: url.path) {
            try? writeEmptyStore()
            return
        }

        guard let fileSize = currentFileSize() else {
            try? writeEmptyStore()
            return
        }

        if fileSize == 0 {
            try? writeEmptyStore()
            return
        }

        if fileSize > Self.maximumFileSize {
            _ = moveStoreAsideIfPossible(reason: "oversize")
            try? writeEmptyStore()
            return
        }
        AppPaths.applyOwnerReadWriteFilePermissions(to: url, fileManager: fileManager)
    }

    private func currentFileSize() -> Int? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber
        else {
            return nil
        }

        return fileSize.intValue
    }

    private func writeEmptyStore() throws {
        try AppPaths.writeStoreFile(Data("[]".utf8), to: url, fileManager: fileManager)
    }

    private func moveStoreAsideIfPossible(reason: String) -> URL? {
        StoreBackupCleanup.moveStoreAside(url: url, fileManager: fileManager, reason: reason)
    }

    private func cleanupBackupsIfNeeded() {
        guard !didCleanBackups else { return }
        StoreBackupCleanup.cleanupBackups(for: url, fileManager: fileManager)
        didCleanBackups = true
    }
}
