import Foundation
import OSLog

enum StoreBackupCleanup {
    static let maximumBackupCount = 3
    static let backupRetentionWindow: TimeInterval = 30 * 24 * 60 * 60
    private static let logger = Logger(subsystem: "com.epko.astra", category: "StoreBackupCleanup")
    private static let allowedReasons: Set<String> = ["corrupt", "oversize"]
    private static let fallbackReason = "corrupt"

    @discardableResult
    static func moveStoreAside(
        url: URL,
        fileManager: FileManager,
        reason: String,
        referenceDate: Date = Date()
    ) -> URL? {
        let safeReason = sanitizedReason(reason)
        let stamp = backupTimestamp(from: referenceDate)
        let backupURL = url.deletingPathExtension().appendingPathExtension("\(safeReason)-\(stamp)")
        try? fileManager.removeItem(at: backupURL)

        do {
            try fileManager.moveItem(at: url, to: backupURL)
            AppPaths.applyOwnerReadWriteFilePermissions(to: backupURL, fileManager: fileManager)
            try? fileManager.setAttributes([.modificationDate: referenceDate], ofItemAtPath: backupURL.path)
            cleanupBackups(for: url, fileManager: fileManager, referenceDate: referenceDate)
            return backupURL
        } catch {
            cleanupBackups(for: url, fileManager: fileManager, referenceDate: referenceDate)
            return nil
        }
    }

    static func cleanupBackups(
        for url: URL,
        fileManager: FileManager,
        referenceDate: Date = Date()
    ) {
        let cutoff = referenceDate.addingTimeInterval(-backupRetentionWindow)
        let backups = backupFiles(for: url, fileManager: fileManager)

        let retained = backups.filter { backup in
            guard backup.modifiedAt >= cutoff else {
                try? fileManager.removeItem(at: backup.url)
                return false
            }
            return true
        }

        retained
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .dropFirst(maximumBackupCount)
            .forEach { backup in
                try? fileManager.removeItem(at: backup.url)
            }
    }

    private static func backupFiles(for url: URL, fileManager: FileManager) -> [BackupFile] {
        let directory = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent
        let backupMarkers = [".corrupt-", ".oversize-"]

        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) else {
            return []
        }

        return contents.compactMap { candidate in
            let name = candidate.lastPathComponent
            guard name.hasPrefix("\(baseName)."),
                  backupMarkers.contains(where: { marker in name.contains(marker) })
            else {
                return nil
            }

            let values = try? candidate.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { return nil }

            return BackupFile(
                url: candidate,
                modifiedAt: values?.contentModificationDate ?? .distantPast
            )
        }
    }

    private static func backupTimestamp(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date).replacingOccurrences(of: ":", with: "-")
    }

    private static func sanitizedReason(_ reason: String) -> String {
        guard allowedReasons.contains(reason) else {
            logger.error("Rejected unsupported backup reason \(reason, privacy: .private); using \(fallbackReason, privacy: .public)")
            return fallbackReason
        }
        return reason
    }

    private struct BackupFile {
        let url: URL
        let modifiedAt: Date
    }
}
