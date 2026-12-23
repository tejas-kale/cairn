import Foundation
import CairnModel

/// Parsed Open Graph metadata (plus `<title>` fallback) extracted from an HTML page.
public struct OpenGraphMetadata: Hashable, Sendable {
    public var title: String?
    public var imageURL: URL?
    public var description: String?
    public var siteName: String?

    public init(
        title: String? = nil,
        imageURL: URL? = nil,
        description: String? = nil,
        siteName: String? = nil
    ) {
        self.title = title
        self.imageURL = imageURL
        self.description = description
        self.siteName = siteName
    }

    /// Builds a `.course` `MatchCandidate` from this Open Graph metadata and optional hand-entered overrides.
    public func makeCourseCandidate(
        url: URL,
        titleOverride: String? = nil,
        lessonsCount: Int? = nil
    ) -> MatchCandidate? {
        let resolvedTitle = (titleOverride ?? title)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !resolvedTitle.isEmpty else { return nil }
        return .course(
            url: url,
            title: resolvedTitle,
            imageURL: imageURL,
            lessonsCount: lessonsCount,
            summary: description
        )
    }
}

public extension MatchCandidate {
    /// Builds a `.course` candidate prefilled from a page link and Open Graph metadata (spec §5, §6).
    static func course(
        url: URL,
        title: String,
        imageURL: URL? = nil,
        lessonsCount: Int? = nil,
        summary: String? = nil
    ) -> MatchCandidate {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var ids: [String: String] = [:]
        if let imageURL {
            ids["cover_url"] = imageURL.absoluteString
        }
        let length: ItemLength? = lessonsCount.flatMap { count in
            count > 0 ? ItemLength(value: count, unit: .lessons) : nil
        }
        return MatchCandidate(
            type: .course,
            title: trimmedTitle,
            creator: nil,
            year: nil,
            length: length,
            ids: ids,
            link: url,
            coverURL: imageURL,
            matchSource: "open_graph",
            needsLookup: false,
            summary: MetadataText.summary(summary)
        )
    }
}

/// Parses Open Graph `<meta>` tags (`og:title`, `og:image`, `og:description`, `og:site_name`) and `<title>` fallback.
public enum OpenGraphParser {
    /// Parses Open Graph metadata from raw HTML bytes using UTF-8 with ISO-8859-1 fallback.
    public static func parse(data: Data, baseURL: URL? = nil) -> OpenGraphMetadata {
        let html = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        return parse(html: html, baseURL: baseURL)
    }

    /// Parses Open Graph metadata from an HTML string, resolving relative `og:image` URLs against `baseURL`.
    public static func parse(html: String, baseURL: URL? = nil) -> OpenGraphMetadata {
        let metaValues = extractMetaProperties(from: html)

        let ogTitle = metaValues["og:title"]
        let title = ogTitle ?? extractHTMLTitle(from: html)

        let rawImage = metaValues["og:image"]
            ?? metaValues["og:image:secure_url"]
            ?? metaValues["og:image:url"]
        let imageURL = rawImage.flatMap { resolveHTTPURL($0, baseURL: baseURL) }

        let description = metaValues["og:description"] ?? metaValues["description"]
        let siteName = metaValues["og:site_name"]

        return OpenGraphMetadata(
            title: title,
            imageURL: imageURL,
            description: description,
            siteName: siteName
        )
    }

    /// Extracts `<meta>` attribute values keyed by lowercased `property` or `name`.
    public static func extractMetaProperties(from html: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let metaRegex = try? NSRegularExpression(
            pattern: #"<meta\b([^>]*?)>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return result
        }

        let nsHTML = html as NSString
        let matches = metaRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        for match in matches {
            let attrsText = nsHTML.substring(with: match.range(at: 1))
            let attrs = parseAttributes(in: attrsText)
            guard let key = (attrs["property"] ?? attrs["name"])?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty,
                  let rawContent = attrs["content"] else {
                continue
            }
            let decoded = decodeHTMLEntities(rawContent).trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty, result[key] == nil {
                result[key] = decoded
            }
        }
        return result
    }

    /// Extracts the decoded text of `<title>...</title>`.
    public static func extractHTMLTitle(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: #"<title\b[^>]*>(.*?)</title>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return nil
        }
        let nsHTML = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)) else {
            return nil
        }
        let raw = nsHTML.substring(with: match.range(at: 1))
        let decoded = decodeHTMLEntities(raw)
        let collapsed = decoded.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func parseAttributes(in text: String) -> [String: String] {
        var attrs: [String: String] = [:]
        guard let regex = try? NSRegularExpression(
            pattern: #"([a-zA-Z0-9:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#,
            options: []
        ) else {
            return attrs
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            let name = nsText.substring(with: match.range(at: 1)).lowercased()
            let valueRange: NSRange
            if match.range(at: 2).location != NSNotFound {
                valueRange = match.range(at: 2)
            } else if match.range(at: 3).location != NSNotFound {
                valueRange = match.range(at: 3)
            } else if match.range(at: 4).location != NSNotFound {
                valueRange = match.range(at: 4)
            } else {
                continue
            }
            attrs[name] = nsText.substring(with: valueRange)
        }
        return attrs
    }

    private static func resolveHTTPURL(_ raw: String, baseURL: URL?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let resolved: URL?
        if let baseURL {
            resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
        } else {
            resolved = URL(string: trimmed)
        }
        guard let url = resolved,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    /// Decodes common named and numeric HTML character references.
    public static func decodeHTMLEntities(_ text: String) -> String {
        var output = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        guard let numericRegex = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|[0-9]+);"#, options: []) else {
            return output
        }
        let matches = numericRegex.matches(in: output, range: NSRange(location: 0, length: (output as NSString).length))
        for match in matches.reversed() {
            let nsOutput = output as NSString
            let token = nsOutput.substring(with: match.range(at: 1))
            let scalarValue: UInt32?
            if token.lowercased().hasPrefix("x") {
                scalarValue = UInt32(token.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(token, radix: 10)
            }
            if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                output = nsOutput.replacingCharacters(in: match.range, with: String(scalar))
            }
        }
        return output
    }
}
