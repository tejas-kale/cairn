import XCTest
import CairnModel
@testable import CairnMetadata

final class MetadataSearchCoordinatorTests: XCTestCase {
    func testCoordinatorRoutesByTypeFilterAndHydratesStubCandidates() async throws {
        let stub = LookupCandidate(
            type: .film,
            title: "Dune",
            year: 2021,
            ids: ["tmdb": "438631"],
            matchSource: "tmdb",
            needsLookup: true
        )
        let hydrated = LookupCandidate(
            type: .film,
            title: "Dune",
            creator: "Denis Villeneuve",
            year: 2021,
            length: ItemLength(value: 155, unit: .minutes),
            ids: ["tmdb": "438631"],
            link: URL(string: "https://www.themoviedb.org/movie/438631"),
            matchSource: "tmdb",
            needsLookup: false
        )

        let bookSource = StubMetadataSource(
            id: "open_library",
            supportedTypes: [.book],
            searchResults: [
                LookupCandidate(type: .book, title: "Dune", creator: "Frank Herbert", matchSource: "open_library")
            ]
        )
        let filmSource = StubMetadataSource(
            id: "tmdb",
            supportedTypes: [.film, .series],
            searchResults: [stub],
            lookupResult: hydrated
        )

        let coordinator = MetadataSearchCoordinator(sources: [bookSource, filmSource])

        let filmResult = try await coordinator.search(query: "Dune", typeFilter: .film)
        guard case .candidates(let filmCandidates) = filmResult else {
            return XCTFail("Expected .candidates")
        }
        XCTAssertEqual(filmCandidates, [stub])

        let resolved = try await coordinator.hydrateIfNeeded(stub)
        XCTAssertEqual(resolved, hydrated)
    }

    func testApplyingMatchUpdatesMetadataWhilePreservingIdentityAttemptsAndUserFields() {
        let existingID = UUID()
        let added = CalendarDate(year: 2026, month: 11, day: 1)
        let attempt = Attempt(
            start: .day(year: 2026, month: 11, day: 10),
            format: .paper,
            progress: .page(45),
            origin: .cairn
        )
        let deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 1), note: "book club")
        let rating = Rating(value: 4, scale: 5, origin: .cairn)

        let handEntered = Item(
            id: existingID,
            type: .book,
            title: "dune",
            creator: nil,
            year: nil,
            length: nil,
            ids: [:],
            added: added,
            reasonAdded: "Recommended by friend",
            tags: ["sci-fi"],
            link: nil,
            queued: true,
            deadline: deadline,
            rating: rating,
            attempts: [attempt],
            extraFrontmatter: ["custom_key: keep me"]
        )
        XCTAssertFalse(handEntered.hasMatch)

        let candidate = LookupCandidate(
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            length: ItemLength(value: 412, unit: .pages),
            ids: ["open_library": "OL893415W", "isbn13": "9780441013593"],
            link: URL(string: "https://openlibrary.org/works/OL893415W"),
            coverURL: URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"),
            matchSource: "open_library",
            needsLookup: false
        )

        let updated = candidate.applyingMatch(to: handEntered)
        XCTAssertEqual(updated.id, existingID)
        XCTAssertEqual(updated.title, "Dune")
        XCTAssertEqual(updated.creator, "Frank Herbert")
        XCTAssertEqual(updated.year, 1965)
        XCTAssertEqual(updated.length, ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(updated.ids, ["open_library": "OL893415W", "isbn13": "9780441013593"])
        XCTAssertEqual(updated.link, URL(string: "https://openlibrary.org/works/OL893415W"))
        XCTAssertTrue(updated.hasMatch)

        // Preserved fields
        XCTAssertEqual(updated.added, added)
        XCTAssertEqual(updated.reasonAdded, "Recommended by friend")
        XCTAssertEqual(updated.tags, ["sci-fi"])
        XCTAssertTrue(updated.queued)
        XCTAssertEqual(updated.deadline, deadline)
        XCTAssertEqual(updated.rating, rating)
        XCTAssertEqual(updated.attempts, [attempt])
        XCTAssertEqual(updated.extraFrontmatter, ["custom_key: keep me"])
    }
}

private struct StubMetadataSource: MetadataSource {
    let id: String
    var displayName: String { id }
    let supportedTypes: Set<ItemType>
    let searchResults: [LookupCandidate]
    var lookupResult: LookupCandidate? = nil

    func search(query: String) async throws -> [LookupCandidate] {
        searchResults
    }

    func lookup(id: String) async throws -> LookupCandidate? {
        lookupResult
    }
}
