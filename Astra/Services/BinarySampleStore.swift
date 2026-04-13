import Foundation

final class BinarySampleStore: SampleStore {
    private let url: URL
    private let fileManager: FileManager
    private let accessQueue = DispatchQueue(label: "com.astra.binary-sample-store")
    private var didCleanBackups = false

    private static let headerSize = 16
    private static let recordSize = 16
    static let maximumFileSize = 16 * 1024 * 1024
    private static let retentionDays = 30
    private static let version: UInt16 = 1
    private static let magic = "ASTRAS1\0".data(using: .utf8)!
    private static let readChunkSize = recordSize * 256

    init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
        ensureStorageReady()
    }

    func append(_ sample: PowerSample) throws {
        try accessQueue.sync {
            try appendLocked(sample)
        }
    }

    func loadAllSamples() throws -> [PowerSample] {
        try accessQueue.sync {
            try loadAllSamplesLocked()
        }
    }

    func loadSamples(since date: Date) throws -> [PowerSample] {
        try accessQueue.sync {
            try loadSamplesSinceLocked(since: date)
        }
    }

    func loadSamples(in interval: DateInterval) throws -> [PowerSample] {
        try accessQueue.sync {
            try loadSamplesInIntervalLocked(interval)
        }
    }

    func purgeOldSamples(referenceDate: Date) throws {
        try accessQueue.sync {
            try purgeOldSamplesLocked(referenceDate: referenceDate)
        }
    }

    private func ensureStorageReady() {
        let directory = url.deletingLastPathComponent()
        AppPaths.ensureStoreDirectory(at: directory, fileManager: fileManager)
        cleanupBackupsIfNeeded()

        guard fileManager.fileExists(atPath: url.path) else {
            AppPaths.createStoreFile(at: url, contents: headerData(), fileManager: fileManager)
            return
        }

        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber
        else {
            moveStoreAsideIfPossible(reason: "corrupt")
            try? AppPaths.writeStoreFile(headerData(), to: url, fileManager: fileManager)
            return
        }

        if fileSize.intValue == 0 {
            try? AppPaths.writeStoreFile(headerData(), to: url, fileManager: fileManager)
            return
        }

        if fileSize.intValue > Self.maximumFileSize {
            moveStoreAsideIfPossible(reason: "oversize")
            try? AppPaths.writeStoreFile(headerData(), to: url, fileManager: fileManager)
            return
        }

        guard let data = try? readHeaderData(),
              hasValidHeader(data)
        else {
            moveStoreAsideIfPossible(reason: "corrupt")
            try? AppPaths.writeStoreFile(headerData(), to: url, fileManager: fileManager)
            return
        }
        AppPaths.applyOwnerReadWriteFilePermissions(to: url, fileManager: fileManager)
    }

    private func hasValidHeader(_ data: Data) -> Bool {
        guard data.count >= Self.headerSize else { return false }

        let magic = data.prefix(Self.magic.count)
        guard magic == Self.magic else { return false }

        var version: UInt16 = 0
        _ = withUnsafeMutableBytes(of: &version) { destination in
            data.copyBytes(to: destination, from: Self.magic.count..<(Self.magic.count + 2))
        }

        return UInt16(littleEndian: version) == Self.version
    }

    private func moveStoreAsideIfPossible(reason: String) {
        StoreBackupCleanup.moveStoreAside(url: url, fileManager: fileManager, reason: reason)
    }

    private func cleanupBackupsIfNeeded() {
        guard !didCleanBackups else { return }
        StoreBackupCleanup.cleanupBackups(for: url, fileManager: fileManager)
        didCleanBackups = true
    }

    private func currentFileSize() -> Int? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber
        else {
            return nil
        }

        return fileSize.intValue
    }

    private func appendLocked(_ sample: PowerSample) throws {
        ensureStorageReady()
        try trimTrailingPartialRecordIfNeeded()

        let record = encode(sample)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: record)
    }

    private func loadAllSamplesLocked() throws -> [PowerSample] {
        ensureStorageReady()

        let fileSize = currentFileSize() ?? Self.headerSize
        guard fileSize > Self.headerSize else { return [] }

        var samples: [PowerSample] = []
        samples.reserveCapacity((fileSize - Self.headerSize) / Self.recordSize)

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        _ = try handle.read(upToCount: Self.headerSize)

        var buffered = Data()
        while let chunk = try handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty {
            buffered.append(chunk)
            let completeByteCount = buffered.count - (buffered.count % Self.recordSize)
            guard completeByteCount > 0 else { continue }

            parseRecords(from: buffered.prefix(completeByteCount), into: &samples)
            buffered.removeSubrange(0..<completeByteCount)
        }

        return samples.sorted { $0.timestamp < $1.timestamp }
    }

    private func loadSamplesInIntervalLocked(_ interval: DateInterval) throws -> [PowerSample] {
        ensureStorageReady()
        let fileSize = currentFileSize() ?? Self.headerSize
        guard fileSize > Self.headerSize else { return [] }

        var samples: [PowerSample] = []

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        _ = try handle.read(upToCount: Self.headerSize)

        var buffered = Data()
        while let chunk = try handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty {
            buffered.append(chunk)
            let completeByteCount = buffered.count - (buffered.count % Self.recordSize)
            guard completeByteCount > 0 else { continue }

            parseSamples(from: buffered.prefix(completeByteCount), in: interval, into: &samples)
            buffered.removeSubrange(0..<completeByteCount)
        }

        return samples.sorted { $0.timestamp < $1.timestamp }
    }

    private func loadSamplesSinceLocked(since date: Date) throws -> [PowerSample] {
        ensureStorageReady()
        let fileSize = currentFileSize() ?? Self.headerSize
        guard fileSize > Self.headerSize else { return [] }

        var samples: [PowerSample] = []

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        _ = try handle.read(upToCount: Self.headerSize)

        var buffered = Data()
        while let chunk = try handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty {
            buffered.append(chunk)
            let completeByteCount = buffered.count - (buffered.count % Self.recordSize)
            guard completeByteCount > 0 else { continue }

            parseSamples(from: buffered.prefix(completeByteCount), since: date, into: &samples)
            buffered.removeSubrange(0..<completeByteCount)
        }

        return samples.sorted { $0.timestamp < $1.timestamp }
    }

    private func purgeOldSamplesLocked(referenceDate: Date) throws {
        let cutoff = referenceDate.addingTimeInterval(-Double(Self.retentionDays) * 24 * 60 * 60)
        let retained = try loadSamplesSinceLocked(since: cutoff)
        var data = headerData()
        retained.forEach { sample in
            data.append(encode(sample))
        }
        try AppPaths.writeStoreFile(data, to: url, fileManager: fileManager)
    }

    private func trimTrailingPartialRecordIfNeeded() throws {
        guard let fileSize = currentFileSize(), fileSize > Self.headerSize else { return }
        let payloadSize = fileSize - Self.headerSize
        let remainder = payloadSize % Self.recordSize
        guard remainder > 0 else { return }

        let truncatedSize = fileSize - remainder
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(truncatedSize))
    }

    private func readHeaderData() throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: Self.headerSize) ?? Data()
    }

    private func headerData() -> Data {
        var data = Data(count: Self.headerSize)
        data.replaceSubrange(0..<Self.magic.count, with: Self.magic)
        var version = Self.version.littleEndian
        withUnsafeBytes(of: &version) { raw in
            data.replaceSubrange(Self.magic.count..<(Self.magic.count + 2), with: raw)
        }
        return data
    }

    private func parseRecords(from data: Data, into samples: inout [PowerSample]) {
        var offset = 0
        while offset + Self.recordSize <= data.count {
            if let sample = parseSample(from: data, offset: offset) {
                samples.append(sample)
            }
            offset += Self.recordSize
        }
    }

    private func parseSamples(from data: Data, since date: Date, into samples: inout [PowerSample]) {
        var offset = 0
        while offset + Self.recordSize <= data.count {
            if let sample = parseSample(from: data, offset: offset), sample.timestamp >= date {
                samples.append(sample)
            }
            offset += Self.recordSize
        }
    }

    private func parseSamples(from data: Data, in interval: DateInterval, into samples: inout [PowerSample]) {
        var offset = 0
        while offset + Self.recordSize <= data.count {
            if let sample = parseSample(from: data, offset: offset), interval.contains(sample.timestamp) {
                samples.append(sample)
            }
            offset += Self.recordSize
        }
    }

    private func parseSample(from data: Data, offset: Int) -> PowerSample? {
        let timestamp = readInt64(from: data, offset: offset)
        let watts = readFloat32(from: data, offset: offset + 8)
        let flags = readUInt8(from: data, offset: offset + 12)

        let sampleWatts = Double(watts)
        guard isValidFlags(flags), timestamp >= 0, isValidWatts(sampleWatts, flags: flags) else {
            return nil
        }

        let sampleDate = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return PowerSample(timestamp: sampleDate, watts: sampleWatts, stateFlags: flags)
    }

    private func isValidFlags(_ flags: UInt8) -> Bool {
        let knownFlags: UInt8 = PowerSample.QualityFlags.readFailed | PowerSample.QualityFlags.invalidValue | PowerSample.QualityFlags.suspectJump
        return (flags & ~knownFlags) == 0
    }

    private func isValidWatts(_ watts: Double, flags: UInt8) -> Bool {
        let hasQualityIssue = (flags & (PowerSample.QualityFlags.readFailed | PowerSample.QualityFlags.invalidValue)) != 0
        guard hasQualityIssue || watts.isFinite else { return false }
        return watts >= 0 || hasQualityIssue
    }

    private func encode(_ sample: PowerSample) -> Data {
        let timestamp = Int64(sample.timestamp.timeIntervalSince1970)
        let watts = Float32(sample.watts)

        var data = Data(count: Self.recordSize)
        data.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: timestamp.littleEndian, toByteOffset: 0, as: Int64.self)
            raw.storeBytes(of: watts, toByteOffset: 8, as: Float32.self)
            raw.storeBytes(of: sample.stateFlags, toByteOffset: 12, as: UInt8.self)
            raw.storeBytes(of: UInt8(0), toByteOffset: 13, as: UInt8.self)
            raw.storeBytes(of: UInt8(0), toByteOffset: 14, as: UInt8.self)
            raw.storeBytes(of: UInt8(0), toByteOffset: 15, as: UInt8.self)
        }
        return data
    }

    private func readInt64(from data: Data, offset: Int) -> Int64 {
        var value: Int64 = 0
        _ = withUnsafeMutableBytes(of: &value) { destination in
            data.copyBytes(to: destination, from: offset..<(offset + 8))
        }
        return Int64(littleEndian: value)
    }

    private func readFloat32(from data: Data, offset: Int) -> Float32 {
        var value: Float32 = 0
        _ = withUnsafeMutableBytes(of: &value) { destination in
            data.copyBytes(to: destination, from: offset..<(offset + 4))
        }
        return value
    }

    private func readUInt8(from data: Data, offset: Int) -> UInt8 {
        var value: UInt8 = 0
        _ = withUnsafeMutableBytes(of: &value) { destination in
            data.copyBytes(to: destination, from: offset..<(offset + 1))
        }
        return value
    }
}
