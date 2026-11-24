import Foundation
import CairnModel

/// Reads and writes `<library>/Cairn.yaml`.
public struct ConfigStore: Sendable {
    public let fileURL: URL

    public init(libraryRoot: URL) {
        self.fileURL = libraryRoot.appendingPathComponent("Cairn.yaml")
    }

    public func ensureExists(defaultConfig: CairnConfig = .default, fileManager fm: FileManager = .default) throws {
        guard !fm.fileExists(atPath: fileURL.path) else { return }
        try save(defaultConfig)
    }

    public func load(fileManager fm: FileManager = .default) throws -> CairnConfig {
        guard fm.fileExists(atPath: fileURL.path) else { return .default }
        let text = try CoordinatedFile.readString(fileURL)
        return try CairnConfigCodec.decode(text)
    }

    public func save(_ config: CairnConfig) throws {
        try CoordinatedFile.write(CairnConfigCodec.encode(config), to: fileURL)
    }
}
