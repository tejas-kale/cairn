import Foundation

/// Host names compared the way the site lists and look-back compare them.
public enum SiteHost {
    /// Trims, lowercases and drops a leading `www.`, so `WWW.Example.com` and `example.com` match.
    public static func normalize(_ host: String) -> String {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}
