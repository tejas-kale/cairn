import XCTest
@testable import CairnLookback
import CairnModel

final class LookbackFilterTests: XCTestCase {
    func testDefaultFilterHasZeroActiveFiltersAndAllTypesEnabled() {
        let filter = LookbackFilter(yearChoice: .year(2026))

        XCTAssertEqual(filter.yearChoice, .year(2026))
        XCTAssertEqual(filter.types, Set(ItemType.allCases))
        XCTAssertTrue(filter.showPieces)
        XCTAssertEqual(filter.query, "")
        XCTAssertEqual(filter.activeFilterCount, 0)
        XCTAssertFalse(filter.hasActiveFilters)
    }

    func testActiveFilterCountExcludesYearChoiceAndCountsEachActiveDimension() {
        var filter = LookbackFilter(yearChoice: .year(2026))

        // Changing yearChoice (including to .undated) does NOT increase activeFilterCount
        filter.yearChoice = .year(2024)
        XCTAssertEqual(filter.activeFilterCount, 0)
        filter.yearChoice = .undated
        XCTAssertEqual(filter.activeFilterCount, 0)

        // Whitespace-only query does NOT count
        filter.query = "   \n  "
        XCTAssertEqual(filter.activeFilterCount, 0)

        // Filtering item types adds +1
        filter.types = [.book, .film]
        XCTAssertEqual(filter.activeFilterCount, 1)

        // Hiding pieces adds +1
        filter.showPieces = false
        XCTAssertEqual(filter.activeFilterCount, 2)

        // Non-empty trimmed query adds +1
        filter.query = "  dune "
        XCTAssertEqual(filter.activeFilterCount, 3)
        XCTAssertTrue(filter.hasActiveFilters)

        // Empty types set also counts as +1
        filter.types = []
        XCTAssertEqual(filter.activeFilterCount, 3)

        // Reset clears types, showPieces, and query while keeping yearChoice
        filter.reset()
        XCTAssertEqual(filter.yearChoice, .undated)
        XCTAssertEqual(filter.types, Set(ItemType.allCases))
        XCTAssertTrue(filter.showPieces)
        XCTAssertEqual(filter.query, "")
        XCTAssertEqual(filter.activeFilterCount, 0)
        XCTAssertFalse(filter.hasActiveFilters)
    }

    func testBuildYearWithFilterRecomputesCalendarShadeSummariesAndUndatedLists() throws {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip.md")
        let today = CalendarDate(year: 2026, month: 11, day: 24)

        let dune = Item(
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 10)), outcome: .finished)]
        )
        let arrival = Item(
            type: .film,
            title: "Arrival",
            creator: "Denis Villeneuve",
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 10)), outcome: .finished)]
        )
        let undatedBook = Item(
            type: .book,
            title: "Dune Messiah",
            creator: "Frank Herbert",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .goodreads)]
        )
        let undatedFilm = Item(
            type: .film,
            title: "Blade Runner",
            creator: "Ridley Scott",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .imdb)]
        )

        let pieces: [Piece] = [
            // Nov 10: 4 pieces total (economist.com, youtube.com, npr.org)
            Piece(id: "p1", title: "World Economy", sourceURL: URL(string: "https://economist.com/1"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p2", title: "Markets Weekly", sourceURL: URL(string: "https://economist.com/2"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p3", title: "Dune Analysis", sourceURL: URL(string: "https://youtube.com/watch?v=1"), kind: .video, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p4", title: "Podcast Chat", sourceURL: URL(string: "https://npr.org/ep1"), kind: .episode, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            // Nov 12: 2 pieces matching "economist" -> becomes busiest day when querying "economist"
            Piece(id: "p5", title: "Tech Brief", sourceURL: URL(string: "https://economist.com/3"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 12), origin: .clippings(noteURL)),
            Piece(id: "p6", title: "Science Brief", sourceURL: URL(string: "https://economist.com/4"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 12), origin: .clippings(noteURL)),
            // Nov 14: 1 piece matching "economist" -> shadeLevel 0.5 when querying "economist"
            Piece(id: "p7", title: "Politics Brief", sourceURL: URL(string: "https://economist.com/5"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 14), origin: .clippings(noteURL)),
            // Undated pieces
            Piece(id: "u1", title: "Dune Essay", sourceURL: URL(string: "https://deepwell.example/1"), kind: .article, finishedAt: nil, origin: .clippings(noteURL)),
            Piece(id: "u2", title: "Other Essay", sourceURL: URL(string: "https://economist.com/u"), kind: .article, finishedAt: nil, origin: .clippings(noteURL)),
        ]

        let items = [dune, arrival, undatedBook, undatedFilm]

        // 1. Filter by ItemType (.book only) -> pieces stay visible, films excluded
        let booksOnlyFilter = LookbackFilter(yearChoice: .year(2026), types: [.book])
        let booksOnly = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: booksOnlyFilter, today: today)
        XCTAssertEqual(booksOnly.day(CalendarDate(year: 2026, month: 11, day: 10))?.completions.map(\.itemTitle), ["Dune"])
        XCTAssertEqual(booksOnly.month(11)?.completionCount, 1)
        XCTAssertEqual(booksOnly.month(11)?.pieceCount, 7)
        XCTAssertEqual(booksOnly.undatedCompletions.map(\.itemTitle), ["Dune Messiah"])
        XCTAssertEqual(booksOnly.undatedPieces.count, 2)

        // 2. Hide pieces -> completions stay, all pieces removed, shadeLevel == 0 everywhere
        let noPiecesFilter = LookbackFilter(yearChoice: .year(2026), showPieces: false)
        let noPieces = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: noPiecesFilter, today: today)
        XCTAssertEqual(noPieces.totalCompletionCount, 2)
        XCTAssertEqual(noPieces.totalPieceCount, 0)
        XCTAssertEqual(noPieces.undatedPieces, [])
        XCTAssertTrue(noPieces.months.flatMap(\.days).allSatisfy { $0.shadeLevel == 0 && $0.pieceCount == 0 })
        XCTAssertEqual(noPieces.month(11)?.kindSplit, PieceKindSplit())
        XCTAssertEqual(noPieces.month(11)?.topSites, [])

        // 3. Search covers titles and sites only, never creators (spec §9): "herbert" matches nothing
        let creatorFilter = LookbackFilter(yearChoice: .year(2026), query: "  HeRbErT ")
        let creatorYear = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: creatorFilter, today: today)
        XCTAssertEqual(creatorYear.totalCompletionCount, 0)
        XCTAssertEqual(creatorYear.totalPieceCount, 0)
        XCTAssertEqual(creatorYear.undatedCompletions, [])
        XCTAssertEqual(creatorYear.undatedPieces, [])

        // A title query still finds completions, case-insensitively
        let titleFilter = LookbackFilter(yearChoice: .year(2026), query: " dune ")
        let titleYear = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: titleFilter, today: today)
        XCTAssertEqual(titleYear.day(CalendarDate(year: 2026, month: 11, day: 10))?.completions.map(\.itemTitle), ["Dune"])
        XCTAssertEqual(titleYear.undatedCompletions.map(\.itemTitle), ["Dune Messiah"])

        // 4. Query matching piece site ("economist") -> recomputes shadeLevel relative to filtered busiest day (Nov 12 = 2, Nov 10 = 2, Nov 14 = 1 -> 0.5), kindSplit, topSites, undatedPieces
        let siteFilter = LookbackFilter(yearChoice: .year(2026), query: "economist")
        let siteYear = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: siteFilter, today: today)
        XCTAssertEqual(siteYear.totalCompletionCount, 0)
        XCTAssertEqual(siteYear.totalPieceCount, 5)
        XCTAssertEqual(siteYear.day(CalendarDate(year: 2026, month: 11, day: 10))?.hasCompletion, false)
        XCTAssertEqual(siteYear.day(CalendarDate(year: 2026, month: 11, day: 10))?.pieceCount, 2)
        XCTAssertEqual(try XCTUnwrap(siteYear.day(CalendarDate(year: 2026, month: 11, day: 10))).shadeLevel, 1.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(siteYear.day(CalendarDate(year: 2026, month: 11, day: 12))).shadeLevel, 1.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(siteYear.day(CalendarDate(year: 2026, month: 11, day: 14))).shadeLevel, 0.5, accuracy: 0.0001)
        XCTAssertEqual(siteYear.month(11)?.kindSplit, PieceKindSplit(article: 5, video: 0, episode: 0))
        XCTAssertEqual(siteYear.month(11)?.topSites, [SitePieceCount(site: "economist.com", count: 5)])
        XCTAssertEqual(siteYear.undatedCompletions, [])
        XCTAssertEqual(siteYear.undatedPieces.map(\.title), ["Other Essay"])

        // The name shown on the row finds the same pieces as the domain.
        let siteNameFilter = LookbackFilter(yearChoice: .year(2026), query: "the economist")
        let siteNameYear = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: siteNameFilter, today: today)
        XCTAssertEqual(siteNameYear.totalPieceCount, 5)

        // 5. Combined type + query matching both item title and piece title ("dune")
        let combinedFilter = LookbackFilter(yearChoice: .year(2026), types: [.book], query: "dune")
        let combined = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: combinedFilter, today: today)
        XCTAssertEqual(combined.day(CalendarDate(year: 2026, month: 11, day: 10))?.completions.map(\.itemTitle), ["Dune"])
        XCTAssertEqual(combined.day(CalendarDate(year: 2026, month: 11, day: 10))?.pieces.map(\.title), ["Dune Analysis"])
        XCTAssertEqual(try XCTUnwrap(combined.day(CalendarDate(year: 2026, month: 11, day: 10))).shadeLevel, 1.0, accuracy: 0.0001)
        XCTAssertEqual(combined.month(11)?.kindSplit, PieceKindSplit(article: 0, video: 1, episode: 0))
        XCTAssertEqual(combined.month(11)?.topSites, [SitePieceCount(site: "youtube.com", count: 1)])
        XCTAssertEqual(combined.undatedCompletions.map(\.itemTitle), ["Dune Messiah"])
        XCTAssertEqual(combined.undatedPieces.map(\.title), ["Dune Essay"])
    }

    func testBuildFilteredHandlesYearChoiceAndUndatedModeWithFilters() {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("undated.md")
        let today = CalendarDate(year: 2026, month: 11, day: 24)

        let datedBook = Item(
            type: .book,
            title: "Piranesi",
            creator: "Susanna Clarke",
            attempts: [Attempt(end: .day(CalendarDate(year: 2024, month: 5, day: 12)), outcome: .finished)]
        )
        let undatedBook = Item(
            type: .book,
            title: "Dune Messiah",
            creator: "Frank Herbert",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .goodreads)]
        )
        let undatedFilm = Item(
            type: .film,
            title: "Blade Runner",
            creator: "Ridley Scott",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .imdb)]
        )

        let pieces: [Piece] = [
            Piece(id: "d1", title: "2024 Piece", sourceURL: URL(string: "https://lrb.co.uk/1"), kind: .article, finishedAt: CalendarDate(year: 2024, month: 5, day: 12), origin: .clippings(noteURL)),
            Piece(id: "u1", title: "Blade Runner Essay", sourceURL: URL(string: "https://bfi.org.uk/1"), kind: .article, finishedAt: nil, origin: .clippings(noteURL)),
            Piece(id: "u2", title: "Herbert Lecture", sourceURL: URL(string: "https://youtube.com/watch?v=2"), kind: .video, finishedAt: nil, origin: .clippings(noteURL)),
        ]

        let items = [datedBook, undatedBook, undatedFilm]

        // 1. .year(2024) returns .year(...) with 2024 data and filtered undated items
        let yearFilter = LookbackFilter(yearChoice: .year(2024), types: [.book])
        let yearResult = LookbackBuilder.buildFiltered(from: items, pieces: pieces, filter: yearFilter, today: today)
        guard case .year(let year2024) = yearResult else {
            return XCTFail("Expected .year result")
        }
        XCTAssertEqual(year2024.year, 2024)
        XCTAssertEqual(year2024.totalCompletionCount, 1)
        XCTAssertEqual(year2024.totalPieceCount, 1)
        XCTAssertEqual(year2024.undatedCompletions.map(\.itemTitle), ["Dune Messiah"])
        XCTAssertEqual(year2024.undatedPieces.count, 2)

        // 2. .undated returns .undated(...) with all filtered undated finishes and no dated items
        let undatedFilter = LookbackFilter(yearChoice: .undated, types: [.film], query: "blade")
        let undatedResult = LookbackBuilder.buildFiltered(from: items, pieces: pieces, filter: undatedFilter, today: today)
        guard case .undated(let undated) = undatedResult else {
            return XCTFail("Expected .undated result")
        }
        XCTAssertEqual(undated.completions.map(\.itemTitle), ["Blade Runner"])
        XCTAssertEqual(undated.pieces.map(\.title), ["Blade Runner Essay"])
        XCTAssertEqual(undated.totalCount, 2)

        // 3. .undated with showPieces = false omits undated pieces
        let undatedNoPiecesFilter = LookbackFilter(yearChoice: .undated, showPieces: false)
        let undatedNoPieces = LookbackBuilder.buildFiltered(from: items, pieces: pieces, filter: undatedNoPiecesFilter, today: today)
        XCTAssertEqual(undatedNoPieces.undatedCompletions.map(\.itemTitle), ["Blade Runner", "Dune Messiah"])
        XCTAssertEqual(undatedNoPieces.undatedPieces, [])
        XCTAssertEqual(undatedNoPieces.totalUndatedCount, 2)
    }

    func testEdgeCasesEmptyTypesNilCreatorAndNoLinkPieceQuery() {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("edge.md")
        let today = CalendarDate(year: 2026, month: 11, day: 24)

        let noCreatorFilm = Item(
            type: .film,
            title: "Sans Creator",
            creator: nil,
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 6, day: 1)), outcome: .finished)]
        )
        let noLinkPiece = Piece(
            id: "nolink",
            title: "Offline Notes on Systems",
            sourceURL: nil,
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 6, day: 1),
            origin: .clippings(noteURL)
        )

        var filter = LookbackFilter(yearChoice: .year(2026))
        filter.toggleType(.film)
        XCTAssertFalse(filter.types.contains(.film))
        filter.toggleType(.film)
        XCTAssertTrue(filter.types.contains(.film))

        // Empty types hides all completions while keeping pieces
        filter.types = []
        let noTypesYear = LookbackBuilder.buildYear(2026, from: [noCreatorFilm], pieces: [noLinkPiece], filter: filter, today: today)
        XCTAssertEqual(noTypesYear.totalCompletionCount, 0)
        XCTAssertEqual(noTypesYear.totalPieceCount, 1)

        // Query matches no-link piece by title; nil creator doesn't crash or falsely match
        filter.types = Set(ItemType.allCases)
        filter.query = "systems"
        let queryYear = LookbackBuilder.buildYear(2026, from: [noCreatorFilm], pieces: [noLinkPiece], filter: filter, today: today)
        XCTAssertEqual(queryYear.totalCompletionCount, 0)
        XCTAssertEqual(queryYear.totalPieceCount, 1)
    }
}
