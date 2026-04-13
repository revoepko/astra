import Foundation

enum SampleStoreImportSource: CaseIterable {
    case legacyBinaryFile

    func url(fileManager: FileManager = .default) -> URL {
        AppPaths.legacySamplesURL(fileManager: fileManager)
    }
}

protocol SampleStore {
    func append(_ sample: PowerSample) throws
    func loadAllSamples() throws -> [PowerSample]
    func loadSamples(since date: Date) throws -> [PowerSample]
    func loadSamples(in interval: DateInterval) throws -> [PowerSample]
    func purgeOldSamples(referenceDate: Date) throws
}
