import Foundation

/// Encodes and decodes `Queue.yaml`, an ordered list of item UUIDs (top to bottom).
public enum QueueCodec {
    public static func encode(_ ids: [UUID]) -> String {
        guard !ids.isEmpty else { return "[]\n" }
        return ids.map { "- \($0.uuidString.lowercased())" }.joined(separator: "\n") + "\n"
    }

    public static func decode(_ text: String) throws -> [UUID] {
        let node = try YAMLSubset.parseDocument(text)
        switch node {
        case .null:
            return []
        case .list(let items):
            return try items.map { item in
                guard let raw = item.stringValue, let uuid = UUID(uuidString: raw) else {
                    throw FrontmatterError.invalidValue(field: "queue", value: item.stringValue ?? "")
                }
                return uuid
            }
        case .scalar, .map:
            throw FrontmatterError.invalidValue(field: "queue", value: "expected list of UUIDs")
        }
    }
}
