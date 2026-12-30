import Foundation

/// Host names compared the way the site lists and look-back compare them.
public enum SiteHost {
    /// Trims, lowercases and drops a leading `www.`, so `WWW.Example.com` and `example.com` match.
    public static func normalize(_ host: String) -> String {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// The familiar name for a host or any of its subdomains, such as "YouTube" for `m.youtube.com`.
    /// An unrecognised host is returned normalised.
    public static func displayName(for host: String) -> String {
        let normalized = normalize(host)
        let match = familiarNames.first { normalized == $0.key || normalized.hasSuffix("." + $0.key) }
        return match?.value ?? normalized
    }

    /// No key may be a subdomain of another, because the dictionary has no order.
    private static let familiarNames = [
        "economist.com": "The Economist",
        "npr.org": "NPR",
        "youtu.be": "YouTube",
        "youtube.com": "YouTube",
    ]
}
