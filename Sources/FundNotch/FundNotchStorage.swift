import Foundation

enum FundNotchStorage {
    static let overrideEnvironmentKey = "FUNDNOTCH_DATA_DIRECTORY"

    static var isOverridden: Bool {
        guard let value = ProcessInfo.processInfo.environment[overrideEnvironmentKey] else {
            return false
        }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func directory(fileManager: FileManager = .default) throws -> URL {
        let directory: URL
        if let value = ProcessInfo.processInfo.environment[overrideEnvironmentKey],
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            directory = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
        } else {
            directory = try fileManager
                .url(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask,
                    appropriateFor: nil,
                    create: true
                )
                .appendingPathComponent("FundNotch", isDirectory: true)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func fileURL(_ fileName: String, fileManager: FileManager = .default) throws -> URL {
        try directory(fileManager: fileManager).appendingPathComponent(fileName)
    }
}
