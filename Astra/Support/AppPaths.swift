import Foundation
import OSLog

enum AppPaths {
    private static let logger = Logger(subsystem: "com.epko.astra", category: "AppPaths")
    private static let ownerOnlyDirectoryPermissions = NSNumber(value: Int16(0o700))
    private static let ownerReadWriteFilePermissions = NSNumber(value: Int16(0o600))

    static func appSupportDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = base.appendingPathComponent("Astra", isDirectory: true)

        do {
            try createOwnerOnlyDirectory(at: directory, fileManager: fileManager)
            return directory
        } catch {
            let fallback = fileManager.temporaryDirectory.appendingPathComponent("Astra", isDirectory: true)
            logger.error("Falling back to temporary Astra directory at \(fallback.path, privacy: .private): \(String(describing: error), privacy: .private)")
            do {
                try createOwnerOnlyDirectory(at: fallback, fileManager: fileManager)
            } catch {
                logger.error("Failed to prepare temporary Astra directory at \(fallback.path, privacy: .private): \(String(describing: error), privacy: .private)")
            }
            return fallback
        }
    }

    static func legacySamplesURL(fileManager: FileManager = .default) -> URL {
        appSupportDirectory(fileManager: fileManager).appendingPathComponent("samples.astra", isDirectory: false)
    }

    static func legacySleepEventsURL(fileManager: FileManager = .default) -> URL {
        appSupportDirectory(fileManager: fileManager).appendingPathComponent("sleep-events.json", isDirectory: false)
    }

    static func observedPowerIntervalsURL(fileManager: FileManager = .default) -> URL {
        appSupportDirectory(fileManager: fileManager).appendingPathComponent("observed-power-intervals.json", isDirectory: false)
    }

    static func sampleStoreURL(fileManager: FileManager = .default) -> URL {
        legacySamplesURL(fileManager: fileManager)
    }

    static func sleepEventStoreURL(fileManager: FileManager = .default) -> URL {
        legacySleepEventsURL(fileManager: fileManager)
    }

    static func legacyImportSources(fileManager: FileManager = .default) -> [URL] {
        SampleStoreImportSource.allCases.map { $0.url(fileManager: fileManager) } +
        SleepEventStoreImportSource.allCases.map { $0.url(fileManager: fileManager) }
    }

    static var legacyImportSources: [URL] {
        legacyImportSources()
    }

    static func samplesURL() -> URL {
        legacySamplesURL()
    }

    static func sleepEventsURL() -> URL {
        legacySleepEventsURL()
    }

    static func ensureStoreDirectory(at directory: URL, fileManager: FileManager = .default) {
        do {
            try createOwnerOnlyDirectory(at: directory, fileManager: fileManager)
        } catch {
            logger.error("Failed to prepare store directory at \(directory.path, privacy: .private): \(String(describing: error), privacy: .private)")
        }
    }

    static func createStoreFile(at url: URL, contents: Data, fileManager: FileManager = .default) {
        let created = fileManager.createFile(
            atPath: url.path,
            contents: contents,
            attributes: [.posixPermissions: ownerReadWriteFilePermissions]
        )
        if !created {
            logger.error("Failed to create store file at \(url.path, privacy: .private)")
        }
        applyOwnerReadWriteFilePermissions(to: url, fileManager: fileManager)
    }

    static func writeStoreFile(_ data: Data, to url: URL, fileManager: FileManager = .default) throws {
        try data.write(to: url, options: .atomic)
        applyOwnerReadWriteFilePermissions(to: url, fileManager: fileManager)
    }

    static func applyOwnerReadWriteFilePermissions(to url: URL, fileManager: FileManager = .default) {
        do {
            try fileManager.setAttributes(
                [.posixPermissions: ownerReadWriteFilePermissions],
                ofItemAtPath: url.path
            )
        } catch {
            logger.error("Failed to apply owner read/write file permissions to \(url.path, privacy: .private): \(String(describing: error), privacy: .private)")
        }
    }

    private static func createOwnerOnlyDirectory(at directory: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: ownerOnlyDirectoryPermissions]
        )
        applyOwnerOnlyDirectoryPermissions(to: directory, fileManager: fileManager)
    }

    private static func applyOwnerOnlyDirectoryPermissions(to directory: URL, fileManager: FileManager) {
        do {
            try fileManager.setAttributes(
                [.posixPermissions: ownerOnlyDirectoryPermissions],
                ofItemAtPath: directory.path
            )
        } catch {
            logger.error("Failed to apply owner-only directory permissions to \(directory.path, privacy: .private): \(String(describing: error), privacy: .private)")
        }
    }
}
