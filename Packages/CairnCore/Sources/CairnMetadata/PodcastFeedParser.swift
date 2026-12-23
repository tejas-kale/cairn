import Foundation

/// Parsed channel-level metadata from a podcast RSS feed (spec §5, §3).
public struct PodcastFeedMetadata: Hashable, Sendable {
    public var title: String
    public var creator: String?
    public var episodeCount: Int
    public var coverURL: URL?
    public var link: URL?
    public var boundedRun: Bool?
    public var summary: String?
    public var categories: [String]

    public init(
        title: String,
        creator: String? = nil,
        episodeCount: Int = 0,
        coverURL: URL? = nil,
        link: URL? = nil,
        boundedRun: Bool? = nil,
        summary: String? = nil,
        categories: [String] = []
    ) {
        self.title = title
        self.creator = creator
        self.episodeCount = episodeCount
        self.coverURL = coverURL
        self.link = link
        self.boundedRun = boundedRun
        self.summary = summary
        self.categories = categories
    }
}

/// Parses podcast RSS feeds using `Foundation.XMLParser`.
public struct PodcastFeedParser: Sendable {
    public init() {}

    public func parse(data: Data, feedURL: URL) throws -> PodcastFeedMetadata {
        let delegate = RSSFeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate

        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "Invalid XML"
            throw MetadataError.decodingFailed("Podcast RSS parse failed: \(reason)")
        }

        return try delegate.buildMetadata(feedURL: feedURL)
    }
}

private final class RSSFeedParserDelegate: NSObject, XMLParserDelegate {
    private var elementStack: [String] = []
    private var currentText = ""

    private var sawChannel = false
    private var channelTitle: String?
    private var channelLink: String?
    private var itunesAuthor: String?
    private var rssAuthor: String?
    private var itunesImageURL: String?
    private var legacyImageURL: String?
    private var itunesType: String?
    private var itunesComplete: String?
    private var episodeCount = 0
    private var channelDescription: String?
    private var itunesSummary: String?
    private var categories: [String] = []
    private var plainCategories: [String] = []

    private var isDirectlyInChannel: Bool {
        elementStack.count >= 2 && elementStack[elementStack.count - 2] == "channel"
    }

    private var isInChannelImageURL: Bool {
        elementStack.count >= 3
            && elementStack[elementStack.count - 3] == "channel"
            && elementStack[elementStack.count - 2] == "image"
            && elementStack.last == "url"
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        elementStack.append(tag)
        currentText = ""

        if tag == "channel" {
            sawChannel = true
        } else if tag == "item", isDirectlyInChannel {
            episodeCount += 1
        } else if tag == "itunes:category", !elementStack.contains("item") {
            if let name = attributeDict.first(where: { $0.key.lowercased() == "text" })?.value {
                categories.append(name)
            }
        } else if tag == "itunes:image", isDirectlyInChannel {
            if let href = attributeDict.first(where: { $0.key.lowercased() == "href" })?.value {
                let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, itunesImageURL == nil {
                    itunesImageURL = trimmed
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            currentText += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmed.isEmpty {
            if isInChannelImageURL {
                if legacyImageURL == nil {
                    legacyImageURL = trimmed
                }
            } else if isDirectlyInChannel {
                switch tag {
                case "title":
                    if channelTitle == nil { channelTitle = trimmed }
                case "link":
                    if channelLink == nil { channelLink = trimmed }
                case "category":
                    plainCategories.append(trimmed)
                case "description":
                    if channelDescription == nil { channelDescription = trimmed }
                case "itunes:summary":
                    if itunesSummary == nil { itunesSummary = trimmed }
                case "itunes:author":
                    if itunesAuthor == nil { itunesAuthor = trimmed }
                case "author":
                    if rssAuthor == nil { rssAuthor = trimmed }
                case "itunes:type":
                    if itunesType == nil { itunesType = trimmed }
                case "itunes:complete":
                    if itunesComplete == nil { itunesComplete = trimmed }
                default:
                    break
                }
            }
        }

        currentText = ""
        if !elementStack.isEmpty {
            elementStack.removeLast()
        }
    }

    func buildMetadata(feedURL: URL) throws -> PodcastFeedMetadata {
        guard sawChannel, let title = channelTitle, !title.isEmpty else {
            throw MetadataError.decodingFailed("Podcast RSS feed missing channel title")
        }

        let creator = itunesAuthor ?? rssAuthor
        let coverURL = (itunesImageURL ?? legacyImageURL).flatMap { URL(string: $0) }
        let link = channelLink.flatMap { URL(string: $0) } ?? feedURL

        let boundedRun: Bool? = {
            if itunesComplete?.lowercased() == "yes" {
                return true
            }
            switch itunesType?.lowercased() {
            case "serial":
                return true
            case "episodic":
                return false
            default:
                return nil
            }
        }()

        return PodcastFeedMetadata(
            title: title,
            creator: creator,
            episodeCount: episodeCount,
            coverURL: coverURL,
            link: link,
            boundedRun: boundedRun,
            summary: channelDescription ?? itunesSummary,
            categories: categories.isEmpty ? plainCategories : categories
        )
    }
}
