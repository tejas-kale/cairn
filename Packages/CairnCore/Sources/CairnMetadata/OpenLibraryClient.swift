import Foundation
import CairnModel

/// Open Library metadata source for books (spec §5).
public struct OpenLibraryClient: MetadataSource, Sendable {
    public let id = "open_library"
    public let displayName = "Open Library"
    public let supportedTypes: Set<ItemType> = [.book]

    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter
    private let userAgent: String

    private static let searchFields =
        "key,title,author_name,first_publish_year,number_of_pages_median,isbn,cover_i,edition_key"

    public init(
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter = RateLimiter(),
        userAgent: String = RateLimiter.openLibraryUserAgent
    ) {
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
    }

    public func search(query: String) async throws -> [MatchCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if let isbn = Self.detectISBN(trimmed) {
            switch try await resolveISBN(isbn) {
            case .directMatch(let candidate):
                return [candidate]
            case .candidates(let items):
                return items
            }
        }

        return try await searchByTitle(trimmed)
    }

    public func resolve(query: String) async throws -> MetadataSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .candidates([]) }

        if let isbn = Self.detectISBN(trimmed) {
            return try await resolveISBN(isbn)
        }

        if let olid = Self.extractOpenLibraryOLID(fromURLString: trimmed),
           let candidate = try await lookup(id: olid) {
            return .directMatch(candidate)
        }

        return .candidates(try await searchByTitle(trimmed))
    }

    public func lookup(id rawID: String) async throws -> MatchCandidate? {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let isbn = Self.detectISBN(trimmed) {
            switch try await resolveISBN(isbn) {
            case .directMatch(let candidate):
                return candidate
            case .candidates(let list):
                return list.first
            }
        }

        guard let olid = Self.extractOpenLibraryOLID(fromURLString: trimmed) ?? Self.extractOLID(from: trimmed) else {
            return nil
        }
        if olid.uppercased().hasSuffix("M") {
            return try await fetchEdition(olid: olid.uppercased())
        }
        return try await fetchWork(olid: olid)
    }

    /// Reads the work record only, so a book costs one request, or two when only an edition or ISBN is known.
    public func details(type: ItemType, ids: [String: String]) async throws -> MetadataDetails? {
        var workOLID = ids["open_library"].flatMap { Self.extractOLID(from: $0) }
        if workOLID == nil || workOLID?.uppercased().hasSuffix("M") == true {
            let path: String
            if let editionOLID = workOLID {
                path = "books/\(editionOLID.uppercased())"
            } else if let isbn = ids["isbn13"].flatMap({ Self.detectISBN($0) }) {
                path = "isbn/\(isbn)"
            } else {
                return nil
            }
            guard let url = URL(string: "https://openlibrary.org/\(path).json") else {
                throw MetadataError.invalidURL(path)
            }
            guard let data = try await getOptionalData(from: url) else { return nil }
            workOLID = try decode(EditionDoc.self, from: data).works?.compactMap { Self.extractOLID(from: $0.key) }.first
        }
        guard let workOLID, var work = try await fetchWorkDoc(olid: workOLID) else { return nil }
        // A work merged into another answers 200 with only the new location.
        if let target = Self.extractOLID(from: work.location), let merged = try await fetchWorkDoc(olid: target) {
            work = merged
        }
        return MetadataDetails(
            summary: MetadataText.summary(work.description?.value),
            genres: MetadataText.genres(fromOpenLibrarySubjects: work.subjects ?? [])
        )
    }

    private func fetchWorkDoc(olid: String) async throws -> WorkDoc? {
        guard let url = URL(string: "https://openlibrary.org/works/\(olid).json") else {
            throw MetadataError.invalidURL(olid)
        }
        guard let data = try await getOptionalData(from: url) else { return nil }
        return try decode(WorkDoc.self, from: data)
    }

    // MARK: - ISBN Detection

    /// Detects and normalizes a valid ISBN-10 or ISBN-13 (stripping spaces and hyphens).
    public static func detectISBN(_ input: String) -> String? {
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("isbn:") {
            cleaned = String(cleaned.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        cleaned = cleaned
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()

        if isValidISBN13(cleaned) {
            return cleaned
        }
        if isValidISBN10(cleaned) {
            return cleaned
        }
        return nil
    }

    private static func isValidISBN13(_ value: String) -> Bool {
        guard value.count == 13,
              value.hasPrefix("978") || value.hasPrefix("979"),
              value.allSatisfy(\.isASCII),
              value.allSatisfy(\.isNumber) else {
            return false
        }
        var sum = 0
        for (idx, ch) in value.enumerated() {
            guard let digit = ch.wholeNumberValue else { return false }
            sum += idx.isMultiple(of: 2) ? digit : digit * 3
        }
        return sum.isMultiple(of: 10)
    }

    private static func isValidISBN10(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        var sum = 0
        for (idx, ch) in value.enumerated() {
            let weight = idx + 1
            let digit: Int
            if idx == 9, ch == "X" {
                digit = 10
            } else if ch.isASCII, let d = ch.wholeNumberValue {
                digit = d
            } else {
                return false
            }
            sum += weight * digit
        }
        return sum.isMultiple(of: 11)
    }

    // MARK: - Queries

    private func searchByTitle(_ query: String) async throws -> [MatchCandidate] {
        var components = URLComponents(string: "https://openlibrary.org/search.json")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: Self.searchFields),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(query)
        }

        let data = try await getData(from: url)
        let response = try decode(SearchResponse.self, from: data)
        return response.docs.compactMap { makeCandidate(from: $0) }
    }

    private func resolveISBN(_ isbn: String) async throws -> MetadataSearchResult {
        var components = URLComponents(string: "https://openlibrary.org/search.json")!
        components.queryItems = [
            URLQueryItem(name: "isbn", value: isbn),
            URLQueryItem(name: "fields", value: Self.searchFields),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(isbn)
        }

        let data = try await getData(from: url)
        let response = try decode(SearchResponse.self, from: data)
        let preferredISBN13 = isbn.count == 13 ? isbn : nil
        let rawCandidates = response.docs.compactMap {
            makeCandidate(from: $0, preferredISBN13: preferredISBN13)
        }
        let deduped = deduplicateByWork(rawCandidates)

        if deduped.count == 1 {
            return .directMatch(deduped[0])
        }
        if !deduped.isEmpty {
            return .candidates(deduped)
        }

        // Fallback to direct edition endpoint `/isbn/<isbn>.json`
        if let editionCandidate = try await lookupEditionByISBN(isbn) {
            return .directMatch(editionCandidate)
        }
        return .candidates([])
    }

    private func lookupEditionByISBN(_ isbn: String) async throws -> MatchCandidate? {
        guard let url = URL(string: "https://openlibrary.org/isbn/\(isbn).json") else {
            throw MetadataError.invalidURL(isbn)
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let edition = try decode(EditionDoc.self, from: data)
        let workKeys = edition.works?.compactMap { Self.extractOLID(from: $0.key) } ?? []
        guard workKeys.count == 1, let workOLID = workKeys.first else {
            return nil
        }

        return try await makeCandidate(fromEdition: edition, workOLID: workOLID, preferredISBN: isbn)
    }

    private func fetchEdition(olid: String) async throws -> MatchCandidate? {
        guard let url = URL(string: "https://openlibrary.org/books/\(olid).json") else {
            throw MetadataError.invalidURL(olid)
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let edition = try decode(EditionDoc.self, from: data)
        let workOLID = edition.works?.compactMap { Self.extractOLID(from: $0.key) }.first
        return try await makeCandidate(fromEdition: edition, workOLID: workOLID, editionFallbackOLID: olid)
    }

    private func makeCandidate(
        fromEdition edition: EditionDoc,
        workOLID: String?,
        preferredISBN: String? = nil,
        editionFallbackOLID: String? = nil
    ) async throws -> MatchCandidate? {
        let work: MatchCandidate? = if let workOLID {
            try await fetchWork(olid: workOLID)
        } else {
            nil
        }

        let resolvedOLID = workOLID ?? Self.extractOLID(from: edition.key) ?? editionFallbackOLID
        let editionOLID = Self.extractOLID(from: edition.key) ?? editionFallbackOLID
        let isbn13 = (preferredISBN?.count == 13 ? preferredISBN : nil)
            ?? edition.isbn_13?.first
            ?? work?.ids["isbn13"]

        var ids = work?.ids ?? [:]
        if let resolvedOLID, !resolvedOLID.isEmpty {
            ids["open_library"] = resolvedOLID
        }
        if let isbn13, !isbn13.isEmpty {
            ids["isbn13"] = isbn13
        }

        let coverURL: URL? = {
            if let coverID = edition.covers?.first(where: { $0 > 0 }) {
                return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg")
            }
            if let workCover = work?.coverURL {
                return workCover
            }
            if let editionOLID {
                return URL(string: "https://covers.openlibrary.org/b/olid/\(editionOLID)-M.jpg")
            }
            return nil
        }()

        let length: ItemLength? = {
            if let pages = edition.number_of_pages, pages > 0 {
                return ItemLength(value: pages, unit: .pages)
            }
            return work?.length
        }()

        let title = work?.title ?? edition.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }

        let year = work?.year ?? Self.extractYear(from: edition.publish_date)
        let link: URL? = if let workOLID {
            URL(string: "https://openlibrary.org/works/\(workOLID)")
        } else if let editionOLID {
            URL(string: "https://openlibrary.org/books/\(editionOLID)")
        } else {
            nil
        }

        return MatchCandidate(
            type: .book,
            title: title,
            creator: work?.creator,
            year: year,
            length: length,
            ids: ids,
            link: link,
            coverURL: coverURL,
            matchSource: id,
            needsLookup: false,
            summary: work?.summary,
            genres: work?.genres ?? []
        )
    }

    private func fetchWork(olid: String) async throws -> MatchCandidate? {
        guard let url = URL(string: "https://openlibrary.org/works/\(olid).json") else {
            throw MetadataError.invalidURL(olid)
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let work = try decode(WorkDoc.self, from: data)
        guard let title = work.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        var authorNames: [String] = []
        for entry in (work.authors ?? []).prefix(3) {
            if let authorKey = entry.author?.key,
               let name = try await fetchAuthorName(key: authorKey) {
                authorNames.append(name)
            }
        }

        let coverURL: URL? = work.covers?
            .first(where: { $0 > 0 })
            .flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-M.jpg") }

        return MatchCandidate(
            type: .book,
            title: title,
            creator: authorNames.isEmpty ? nil : authorNames.joined(separator: ", "),
            year: Self.extractYear(from: work.first_publish_date),
            length: nil,
            ids: ["open_library": olid],
            link: URL(string: "https://openlibrary.org/works/\(olid)"),
            coverURL: coverURL,
            matchSource: id,
            needsLookup: false,
            summary: MetadataText.summary(work.description?.value),
            genres: MetadataText.genres(fromOpenLibrarySubjects: work.subjects ?? [])
        )
    }

    private func fetchAuthorName(key: String) async throws -> String? {
        let normalized = key.hasPrefix("/") ? key : "/authors/\(key)"
        guard let url = URL(string: "https://openlibrary.org\(normalized).json") else {
            return nil
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let author = try decode(AuthorDoc.self, from: data)
        let name = author.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == true ? nil : name
    }

    // MARK: - Networking

    private func getData(from url: URL) async throws -> Data {
        try await rateLimiter.waitIfNeeded(for: url)
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func getOptionalData(from url: URL) async throws -> Data? {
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
        return data
    }

    // MARK: - Decoding & Mapping

    private struct SearchResponse: Decodable {
        let docs: [SearchDoc]
    }

    private struct SearchDoc: Decodable {
        let key: String?
        let title: String?
        let author_name: [String]?
        let first_publish_year: Int?
        let number_of_pages_median: Int?
        let isbn: [String]?
        let cover_i: Int?
        let edition_key: [String]?
    }

    private struct EditionDoc: Decodable {
        struct KeyRef: Decodable {
            let key: String
        }
        let key: String?
        let title: String?
        let publish_date: String?
        let number_of_pages: Int?
        let isbn_13: [String]?
        let isbn_10: [String]?
        let covers: [Int]?
        let works: [KeyRef]?
    }

    /// Open Library writes descriptions either as a string or as `{"type": …, "value": …}`.
    private struct TextValue: Decodable {
        let value: String?

        private enum CodingKeys: String, CodingKey { case value }

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                value = text
            } else {
                value = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .value)
            }
        }
    }

    private struct WorkDoc: Decodable {
        struct AuthorEntry: Decodable {
            struct AuthorRef: Decodable {
                let key: String
            }
            let author: AuthorRef?
        }
        let key: String?
        let title: String?
        let first_publish_date: String?
        let covers: [Int]?
        let authors: [AuthorEntry]?
        let location: String?
        let description: TextValue?
        let subjects: [String]?
    }

    private struct AuthorDoc: Decodable {
        let name: String?
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MetadataError.decodingFailed(error.localizedDescription)
        }
    }

    private func makeCandidate(from doc: SearchDoc, preferredISBN13: String? = nil) -> MatchCandidate? {
        guard let title = doc.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        let workOLID = Self.extractOLID(from: doc.key)
        var ids: [String: String] = [:]
        if let workOLID {
            ids["open_library"] = workOLID
        }
        if let isbn13 = preferredISBN13 ?? Self.firstISBN13(in: doc.isbn ?? []) {
            ids["isbn13"] = isbn13
        }

        let creator: String? = {
            guard let names = doc.author_name?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }),
                  !names.isEmpty else {
                return nil
            }
            return names.joined(separator: ", ")
        }()

        let length: ItemLength? = doc.number_of_pages_median.flatMap { pages in
            pages > 0 ? ItemLength(value: pages, unit: .pages) : nil
        }

        let link: URL? = workOLID.flatMap { URL(string: "https://openlibrary.org/works/\($0)") }

        // Strictly fetch covers by CoverID or Edition OLID — NEVER by ISBN (spec §5).
        let coverURL: URL? = {
            if let coverID = doc.cover_i, coverID > 0 {
                return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg")
            }
            if let editionOLID = doc.edition_key?.first(where: { !$0.isEmpty }) {
                return URL(string: "https://covers.openlibrary.org/b/olid/\(editionOLID)-M.jpg")
            }
            return nil
        }()

        return MatchCandidate(
            type: .book,
            title: title,
            creator: creator,
            year: doc.first_publish_year,
            length: length,
            ids: ids,
            link: link,
            coverURL: coverURL,
            matchSource: id,
            needsLookup: false
        )
    }

    private func deduplicateByWork(_ candidates: [MatchCandidate]) -> [MatchCandidate] {
        var seenWorks = Set<String>()
        var result: [MatchCandidate] = []
        for candidate in candidates {
            if let workID = candidate.ids["open_library"] {
                if seenWorks.insert(workID).inserted {
                    result.append(candidate)
                }
            } else {
                result.append(candidate)
            }
        }
        return result
    }

    private static func extractOLID(from rawKey: String?) -> String? {
        guard let rawKey = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawKey.isEmpty else {
            return nil
        }
        let last = rawKey.split(separator: "/").last.map(String.init) ?? rawKey
        return last.isEmpty ? nil : last
    }

    static func extractOpenLibraryOLID(fromURLString raw: String) -> String? {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              host == "openlibrary.org" || host.hasSuffix(".openlibrary.org") else {
            return nil
        }
        let parts = url.pathComponents
        if let worksIndex = parts.firstIndex(of: "works"),
           worksIndex + 1 < parts.count {
            let candidate = parts[worksIndex + 1].uppercased()
            if candidate.hasPrefix("OL") && candidate.hasSuffix("W") {
                return candidate
            }
        }
        if let booksIndex = parts.firstIndex(of: "books"),
           booksIndex + 1 < parts.count {
            let candidate = parts[booksIndex + 1].uppercased()
            if candidate.hasPrefix("OL") && candidate.hasSuffix("M") {
                return candidate
            }
        }
        return nil
    }

    private static func firstISBN13(in list: [String]) -> String? {
        for raw in list {
            let digits = raw.filter(\.isNumber)
            if digits.count == 13 {
                return digits
            }
        }
        return nil
    }

    private static func extractYear(from text: String?) -> Int? {
        guard let text else { return nil }
        let pattern = #"\b(1[0-9]{3}|20[0-9]{2})\b"#
        guard let range = text.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return Int(text[range])
    }
}
