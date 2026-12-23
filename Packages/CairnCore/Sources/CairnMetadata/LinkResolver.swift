import Foundation
import CairnModel

/// Result of resolving a pasted or shared HTTP(S) URL (spec §6).
public enum LinkResolution: Hashable, Sendable {
    case directWork(MatchCandidate)
    case candidates([MatchCandidate])
    case sendToDeepwell(url: URL, title: String?, imageURL: URL?, siteName: String)
    case unknownLink(url: URL, title: String?, imageURL: URL?, description: String?)
}

/// Resolves pasted/shared URLs against the 9 known catalogue domains, `Cairn.yaml` site lists, and Open Graph tags (spec §6).
public struct LinkResolver: Sendable {
    public let openLibrary: OpenLibraryClient
    public let tmdb: TMDBClient?
    public let musicBrainz: MusicBrainzClient
    public let podcast: PodcastClient
    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter
    private let userAgent: String

    public init(
        openLibrary: OpenLibraryClient,
        tmdb: TMDBClient? = nil,
        musicBrainz: MusicBrainzClient,
        podcast: PodcastClient,
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter = RateLimiter(),
        userAgent: String = RateLimiter.openLibraryUserAgent
    ) {
        self.openLibrary = openLibrary
        self.tmdb = tmdb
        self.musicBrainz = musicBrainz
        self.podcast = podcast
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
    }

    /// Returns a validated `http://` or `https://` URL when `raw` looks like a web link, or `nil` for titles/ISBNs.
    public static func parseHTTPURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Resolves `url` to a direct catalogue work, pick-list candidates, a Deepwell offer, or an unknown link with Open Graph metadata.
    public func resolve(url: URL, siteLists: SiteLists = .default) async throws -> LinkResolution {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = url.host?.lowercased(),
              !rawHost.isEmpty else {
            throw MetadataError.invalidURL(url.absoluteString)
        }

        if let openLibraryOLID = OpenLibraryClient.extractOpenLibraryOLID(fromURLString: url.absoluteString) {
            if let candidate = try await openLibrary.lookup(id: openLibraryOLID) {
                return .directWork(candidate)
            }
            return .candidates([])
        }

        if let tconst = extractIMDbTconst(from: url) {
            if let tmdb, let candidate = try await tmdb.findByIMDbID(tconst) {
                return .directWork(candidate)
            }
            return .candidates([])
        }

        if let tmdbTypedID = extractTMDBTypedID(from: url) {
            if let tmdb, let candidate = try await tmdb.lookup(id: tmdbTypedID) {
                return .directWork(candidate)
            }
            return .candidates([])
        }

        if Self.matchesHost(rawHost, domain: "musicbrainz.org"),
           let mbTarget = extractMusicBrainzTarget(from: url) {
            if let candidate = try await musicBrainz.lookup(id: mbTarget) {
                return .directWork(candidate)
            }
            return .candidates([])
        }

        if Self.matchesHost(rawHost, domain: "podcasts.apple.com"),
           extractAppleTrailingOrPrefixedID(from: url) != nil {
            switch try await podcast.resolve(query: url.absoluteString) {
            case .directMatch(let candidate):
                return .directWork(candidate)
            case .candidates(let list):
                return .candidates(list)
            }
        }

        if Self.matchesHost(rawHost, domain: "goodreads.com"),
           let goodreadsBook = extractGoodreadsBookInfo(from: url) {
            return try await resolveGoodreads(url: url, goodreadsID: goodreadsBook.id, slugTitle: goodreadsBook.slugTitle)
        }

        if Self.matchesHost(rawHost, domain: "letterboxd.com"),
           let filmSlug = extractLetterboxdFilmSlug(from: url) {
            return try await resolveLetterboxd(url: url, slug: filmSlug)
        }

        if Self.matchesHost(rawHost, domain: "books.apple.com"),
           (url.pathComponents.contains("book") || url.pathComponents.contains("audiobook")),
           let appleID = extractAppleTrailingOrPrefixedID(from: url) {
            return try await resolveAppleBooks(url: url, appleID: appleID)
        }

        if Self.matchesHost(rawHost, domain: "music.apple.com"),
           url.pathComponents.contains("album"),
           let appleID = extractAppleTrailingOrPrefixedID(from: url) {
            return try await resolveAppleMusic(url: url, appleID: appleID)
        }

        if isDeepwellSite(rawHost, siteLists: siteLists) {
            return .sendToDeepwell(
                url: url,
                title: nil,
                imageURL: nil,
                siteName: SiteHost.normalize(rawHost)
            )
        }

        if let html = await fetchOptionalHTML(from: url) {
            let og = OpenGraphParser.parse(html: html, baseURL: url)
            return .unknownLink(
                url: url,
                title: og.title,
                imageURL: og.imageURL,
                description: og.description
            )
        }

        return .unknownLink(url: url, title: nil, imageURL: nil, description: nil)
    }

    /// A web page's description, for a course that lacks a summary; nil when the page cannot be read.
    public func pageDetails(at url: URL) async -> MetadataDetails? {
        guard let html = await fetchOptionalHTML(from: url) else { return nil }
        return MetadataDetails(summary: MetadataText.summary(OpenGraphParser.parse(html: html, baseURL: url).description))
    }

    private func isDeepwellSite(_ host: String, siteLists: SiteLists) -> Bool {
        let domains = siteLists.video + siteLists.deepwellOnly
        return domains.contains { Self.matchesHost(host, domain: $0) }
    }

    // MARK: - Domain Resolvers

    private func resolveLetterboxd(url: URL, slug: String) async throws -> LinkResolution {
        guard let tmdb else { return .candidates([]) }

        var title: String?
        var year: Int?

        if let html = await fetchOptionalHTML(from: url) {
            let og = OpenGraphParser.parse(html: html, baseURL: url)
            if let rawTitle = og.title {
                let parsed = parseLetterboxdTitleAndYear(rawTitle)
                title = parsed.title
                year = parsed.year
            }
        }

        if title == nil {
            let parsedSlug = parseLetterboxdSlug(slug)
            title = parsedSlug.title
            year = year ?? parsedSlug.year
        }

        guard let queryTitle = title, !queryTitle.isEmpty else {
            return .candidates([])
        }

        let films = try await tmdb.search(query: queryTitle).filter { $0.type == .film }
        if let year {
            let yearMatches = films.filter { $0.year == year }
            if yearMatches.count == 1 {
                let hydrated = try await tmdb.lookup(candidate: yearMatches[0]) ?? yearMatches[0]
                return .directWork(hydrated)
            }
            if !yearMatches.isEmpty {
                return .candidates(yearMatches)
            }
        }

        if films.count == 1 {
            let hydrated = try await tmdb.lookup(candidate: films[0]) ?? films[0]
            return .directWork(hydrated)
        }

        return .candidates(films)
    }

    private func resolveAppleBooks(url: URL, appleID: String) async throws -> LinkResolution {
        guard let item = try await lookupITunesItem(id: appleID) else {
            return .candidates([])
        }
        let title = nonEmpty(item.trackName) ?? nonEmpty(item.collectionName)
        guard let title else { return .candidates([]) }
        let author = nonEmpty(item.artistName)
        let year = extractLeadingYear(from: item.releaseDate)

        let query = author.map { "\(title) \($0)" } ?? title
        var results = try await openLibrary.search(query: query)
        if results.isEmpty, author != nil {
            results = try await openLibrary.search(query: title)
        }

        if results.count == 1 {
            return .directWork(results[0])
        }
        if !results.isEmpty {
            return .candidates(results)
        }

        return .directWork(MatchCandidate(
            type: .book,
            title: title,
            creator: author,
            year: year,
            ids: ["apple_books": appleID],
            link: url,
            coverURL: nil,
            matchSource: "apple_books",
            needsLookup: false
        ))
    }

    private func resolveAppleMusic(url: URL, appleID: String) async throws -> LinkResolution {
        guard let item = try await lookupITunesItem(id: appleID) else {
            return .candidates([])
        }
        let title = nonEmpty(item.collectionName) ?? nonEmpty(item.trackName)
        guard let title else { return .candidates([]) }
        let artist = nonEmpty(item.artistName)
        let year = extractLeadingYear(from: item.releaseDate)

        let query = artist.map { "\(title) \($0)" } ?? title
        var results = try await musicBrainz.search(query: query)
        if results.isEmpty, artist != nil {
            results = try await musicBrainz.search(query: title)
        }

        if results.count == 1 {
            return .directWork(results[0])
        }
        if !results.isEmpty {
            return .candidates(results)
        }

        return .directWork(MatchCandidate(
            type: .album,
            title: title,
            creator: artist,
            year: year,
            ids: ["apple_music": appleID],
            link: url,
            coverURL: nil,
            matchSource: "apple_music",
            needsLookup: false
        ))
    }

    private struct ITunesLookupResponse: Decodable {
        let results: [ITunesLookupItem]
    }

    private struct ITunesLookupItem: Decodable {
        let trackName: String?
        let collectionName: String?
        let artistName: String?
        let releaseDate: String?
    }

    private func lookupITunesItem(id: String) async throws -> ITunesLookupItem? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "id", value: id)]
        guard let url = components.url else { return nil }
        try await rateLimiter.waitIfNeeded(for: url)
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.data(for: request)
        if response.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        let decoded = try JSONDecoder().decode(ITunesLookupResponse.self, from: data)
        return decoded.results.first
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func extractLeadingYear(from raw: String?) -> Int? {
        guard let raw else { return nil }
        let prefix = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4)
        guard prefix.count == 4, prefix.allSatisfy(\.isNumber) else { return nil }
        return Int(prefix)
    }

    private func resolveGoodreads(url: URL, goodreadsID: String, slugTitle: String?) async throws -> LinkResolution {
        let html = await fetchOptionalHTML(from: url)
        if let html {
            let meta = OpenGraphParser.extractMetaProperties(from: html)
            let rawISBN = meta["books:isbn"] ?? extractJSONLDField("isbn", from: html)
            if let rawISBN, let isbn = OpenLibraryClient.detectISBN(rawISBN) {
                switch try await openLibrary.resolve(query: isbn) {
                case .directMatch(var candidate):
                    if candidate.ids["goodreads"] == nil {
                        candidate.ids["goodreads"] = goodreadsID
                    }
                    return .directWork(candidate)
                case .candidates(var list):
                    if list.count == 1 {
                        if list[0].ids["goodreads"] == nil {
                            list[0].ids["goodreads"] = goodreadsID
                        }
                        return .directWork(list[0])
                    }
                    if !list.isEmpty {
                        return .candidates(list)
                    }
                }
            }

            let parsedTitle = cleanGoodreadsTitle(meta["og:title"] ?? OpenGraphParser.extractHTMLTitle(from: html))
            if let parsedTitle {
                let results = try await openLibrary.search(query: parsedTitle)
                if results.count == 1 {
                    var single = results[0]
                    if single.ids["goodreads"] == nil {
                        single.ids["goodreads"] = goodreadsID
                    }
                    return .directWork(single)
                }
                if !results.isEmpty {
                    return .candidates(results)
                }
            }
        }

        if let slugTitle, !slugTitle.isEmpty {
            let results = try await openLibrary.search(query: slugTitle)
            if results.count == 1 {
                var single = results[0]
                if single.ids["goodreads"] == nil {
                    single.ids["goodreads"] = goodreadsID
                }
                return .directWork(single)
            }
            return .candidates(results)
        }

        return .candidates([])
    }

    private func fetchOptionalHTML(from url: URL) async -> String? {
        do {
            try await rateLimiter.waitIfNeeded(for: url)
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await fetcher.data(for: request)
            guard (200..<300).contains(response.statusCode), !data.isEmpty else {
                return nil
            }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        } catch {
            return nil
        }
    }

    private func extractGoodreadsBookInfo(from url: URL) -> (id: String, slugTitle: String?)? {
        let parts = url.pathComponents
        guard let bookIdx = parts.firstIndex(of: "book"),
              bookIdx + 2 < parts.count,
              parts[bookIdx + 1].lowercased() == "show" else {
            return nil
        }
        let segment = parts[bookIdx + 2]
        let digits = segment.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let id = String(digits)
        let remainder = segment.dropFirst(digits.count)
        let slugTitle: String? = if remainder.hasPrefix("-") || remainder.hasPrefix(".") {
            remainder.dropFirst()
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            nil
        }
        return (id, slugTitle?.isEmpty == true ? nil : slugTitle)
    }

    private func extractLetterboxdFilmSlug(from url: URL) -> String? {
        let parts = url.pathComponents
        guard let filmIdx = parts.firstIndex(of: "film"),
              filmIdx + 1 < parts.count else {
            return nil
        }
        let slug = parts[filmIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return slug.isEmpty ? nil : slug
    }

    private func parseLetterboxdTitleAndYear(_ raw: String) -> (title: String?, year: Int?) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let bulletRange = cleaned.range(of: #"\s*[•|]\s*Letterboxd$"#, options: [.regularExpression, .caseInsensitive]) {
            cleaned.removeSubrange(bulletRange)
        }
        if let directedRange = cleaned.range(of: #"\s+directed by\s+.+$"#, options: [.regularExpression, .caseInsensitive]) {
            cleaned.removeSubrange(directedRange)
        }
        if let yearRange = cleaned.range(of: #"\s*\(((18|19|20)[0-9]{2})\)$"#, options: .regularExpression) {
            let yearDigits = cleaned[yearRange].filter(\.isNumber)
            let year = Int(yearDigits)
            cleaned.removeSubrange(yearRange)
            let title = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            return (title.isEmpty ? nil : title, year)
        }
        let title = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? nil : title, nil)
    }

    private func parseLetterboxdSlug(_ slug: String) -> (title: String?, year: Int?) {
        var tokens = slug.split(separator: "-").map(String.init)
        var year: Int?
        if let last = tokens.last,
           last.count == 4,
           let parsedYear = Int(last),
           (1888...2099).contains(parsedYear),
           tokens.count > 1 {
            year = parsedYear
            tokens.removeLast()
        }
        let title = tokens.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? nil : title, year)
    }

    private func cleanGoodreadsTitle(_ raw: String?) -> String? {
        guard var title = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        if let pipeRange = title.range(of: #"\s*\|\s*Goodreads$"#, options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(pipeRange)
        }
        if let byRange = title.range(of: #"\s+by\s+.+$"#, options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(byRange)
        }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func extractJSONLDField(_ field: String, from html: String) -> String? {
        let pattern = "\"\(NSRegularExpression.escapedPattern(for: field))\"\\s*:\\s*\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let nsHTML = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)) else {
            return nil
        }
        return nsHTML.substring(with: match.range(at: 1))
    }

    // MARK: - Host & URL Pattern Helpers

    private static func matchesHost(_ host: String, domain: String) -> Bool {
        let normalizedHost = SiteHost.normalize(host)
        let normalizedDomain = SiteHost.normalize(domain)
        guard !normalizedHost.isEmpty, !normalizedDomain.isEmpty else { return false }
        return normalizedHost == normalizedDomain || normalizedHost.hasSuffix(".\(normalizedDomain)")
    }

    private func extractIMDbTconst(from url: URL) -> String? {
        guard let host = url.host?.lowercased(), Self.matchesHost(host, domain: "imdb.com") else {
            return nil
        }
        let parts = url.pathComponents
        if let idx = parts.firstIndex(of: "title"), idx + 1 < parts.count {
            let component = parts[idx + 1]
            if component.range(of: #"^tt\d{5,}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return component.lowercased()
            }
        }
        return nil
    }

    private func extractTMDBTypedID(from url: URL) -> String? {
        guard let host = url.host?.lowercased(), Self.matchesHost(host, domain: "themoviedb.org") else {
            return nil
        }
        let parts = url.pathComponents
        if let idx = parts.firstIndex(of: "movie"), idx + 1 < parts.count,
           let num = leadingInt(in: parts[idx + 1]) {
            return "movie:\(num)"
        }
        if let idx = parts.firstIndex(of: "tv"), idx + 1 < parts.count,
           let num = leadingInt(in: parts[idx + 1]) {
            return "tv:\(num)"
        }
        return nil
    }

    private func extractMusicBrainzTarget(from url: URL) -> String? {
        let parts = url.pathComponents
        if let idx = parts.firstIndex(of: "release-group"), idx + 1 < parts.count {
            let mbid = parts[idx + 1]
            if UUID(uuidString: mbid) != nil {
                return mbid.lowercased()
            }
        }
        if let idx = parts.firstIndex(of: "release"), idx + 1 < parts.count {
            let mbid = parts[idx + 1]
            if UUID(uuidString: mbid) != nil {
                return "release:\(mbid.lowercased())"
            }
        }
        return nil
    }

    private func extractAppleTrailingOrPrefixedID(from url: URL) -> String? {
        for component in url.pathComponents.reversed() {
            if let range = component.range(of: #"^id([0-9]+)$"#, options: .regularExpression) {
                return String(String(component[range]).dropFirst(2))
            }
            if component.allSatisfy(\.isNumber), !component.isEmpty {
                return component
            }
        }
        return nil
    }

    private func leadingInt(in slug: String) -> Int? {
        let digits = slug.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }
}
