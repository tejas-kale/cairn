import Foundation

/// Links that open a Deepwell piece in the Deepwell app (spec §8; ticket #32).
public enum DeepwellLink {
    /// `deepwell://item/<id>`. Deepwell registers the `deepwell` scheme, so this launches or activates it.
    /// Never open the item's `.md` file with Deepwell: its file-open handler imports files as magazines.
    public static func itemURL(itemID: String) -> URL? {
        let trimmed = itemID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "deepwell://item/\(encoded)")
    }
}
