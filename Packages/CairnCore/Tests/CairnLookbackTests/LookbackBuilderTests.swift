import XCTest
@testable import CairnLookback
import CairnModel

final class LookbackBuilderTests: XCTestCase {
    func testExtractCompletionsIncludesFinishedAttemptsAndSeriesSeasonsAndExcludesDropsAndOpen() {
        let finishedBook = Item(
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            attempts: [
                Attempt(
                    start: .unknown,
                    end: .month(year: 2015, month: 6),
                    outcome: .finished,
                    format: .paper,
                    origin: .goodreads
                ),
                Attempt(
                    start: .day(CalendarDate(year: 2026, month: 10, day: 1)),
                    end: .day(CalendarDate(year: 2026, month: 10, day: 12)),
                    outcome: .dropped,
                    format: .audiobook,
                    progress: .minutes(120),
                    origin: .cairn
                ),
            ]
        )

        let seriesItem = Item(
            type: .series,
            title: "Severance",
            boundedRun: false,
            attempts: [
                Attempt(
                    start: .day(CalendarDate(year: 2025, month: 1, day: 1)),
                    outcome: nil, // open attempt
                    seasons: [
                        SeasonFinish(season: 1, end: .day(CalendarDate(year: 2025, month: 2, day: 10))),
                        SeasonFinish(season: 2, end: .day(CalendarDate(year: 2026, month: 3, day: 21))),
                    ],
                    origin: .cairn
                )
            ]
        )

        let droppedFilm = Item(
            type: .film,
            title: "Walked Out",
            attempts: [
                Attempt(
                    start: .day(CalendarDate(year: 2026, month: 5, day: 4)),
                    end: .day(CalendarDate(year: 2026, month: 5, day: 4)),
                    outcome: .dropped,
                    origin: .cairn
                )
            ]
        )

        let extracted = LookbackBuilder.extractCompletions(from: [finishedBook, seriesItem, droppedFilm])

        XCTAssertEqual(extracted.count, 3)
        XCTAssertEqual(extracted.filter { $0.itemTitle == "Walked Out" }.count, 0)

        let duneCompletions = extracted.filter { $0.itemID == finishedBook.id }
        XCTAssertEqual(duneCompletions.count, 1)
        XCTAssertEqual(duneCompletions.first?.date, .month(year: 2015, month: 6))
        XCTAssertEqual(duneCompletions.first?.format, .paper)
        XCTAssertEqual(duneCompletions.first?.origin, .goodreads)

        let severanceSeasons = extracted.filter { $0.itemID == seriesItem.id }.compactMap(\.season).sorted()
        XCTAssertEqual(severanceSeasons, [1, 2])
    }

    func testBuildYearPlacesDayMonthYearAndUnknownPrecisionsCorrectly() {
        let exactBook = Item(
            type: .book,
            title: "Piranesi",
            attempts: [
                Attempt(end: .day(CalendarDate(year: 2015, month: 3, day: 14)), outcome: .finished, origin: .cairn)
            ]
        )
        let monthBook = Item(
            type: .book,
            title: "Dune",
            attempts: [
                Attempt(end: .month(year: 2015, month: 6), outcome: .finished, origin: .goodreads)
            ]
        )
        let yearCourse = Item(
            type: .course,
            title: "MIT 18.06 Linear Algebra",
            attempts: [
                Attempt(end: .year(year: 2015), outcome: .finished, origin: .cairn)
            ]
        )
        let unknownFilm = Item(
            type: .film,
            title: "Rated Only Film",
            rating: Rating(value: 8, scale: 10, origin: .imdb),
            attempts: [
                Attempt(end: .unknown, outcome: .finished, origin: .imdb)
            ]
        )

        let today = CalendarDate(year: 2026, month: 11, day: 24)
        let yearData = LookbackBuilder.buildYear(
            2015,
            from: [exactBook, monthBook, yearCourse, unknownFilm],
            today: today
        )

        XCTAssertEqual(yearData.months.count, 12)
        XCTAssertEqual(yearData.totalCompletionCount, 3)

        // Day precision -> exact day, not approximate
        let march14 = yearData.day(CalendarDate(year: 2015, month: 3, day: 14))
        XCTAssertEqual(march14?.hasCompletion, true)
        XCTAssertEqual(march14?.completions.map(\.itemTitle), ["Piranesi"])
        XCTAssertEqual(march14?.completions.first?.isApproximate, false)

        // Month precision -> day 1 of that month, approximate
        let june1 = yearData.day(CalendarDate(year: 2015, month: 6, day: 1))
        XCTAssertEqual(june1?.hasCompletion, true)
        XCTAssertEqual(june1?.completions.map(\.itemTitle), ["Dune"])
        XCTAssertEqual(june1?.completions.first?.isApproximate, true)
        XCTAssertEqual(june1?.completions.first?.approximateLabel, "Jun 2015")

        // Year precision -> Jan 1 of that year, approximate
        let jan1 = yearData.day(CalendarDate(year: 2015, month: 1, day: 1))
        XCTAssertEqual(jan1?.hasCompletion, true)
        XCTAssertEqual(jan1?.completions.map(\.itemTitle), ["MIT 18.06 Linear Algebra"])
        XCTAssertEqual(jan1?.completions.first?.isApproximate, true)
        XCTAssertEqual(jan1?.completions.first?.approximateLabel, "2015")

        // Unknown precision -> undatedCompletions only, NEVER placed on any calendar day
        XCTAssertEqual(yearData.undatedCompletions.map(\.itemTitle), ["Rated Only Film"])
        let allPlacedTitles = yearData.months.flatMap(\.days).flatMap(\.completions).map(\.itemTitle)
        XCTAssertFalse(allPlacedTitles.contains("Rated Only Film"))
    }

    func testWeekdayAlignmentFutureFlaggingMonthlyCountsAndTodaySelection() {
        let novBook1 = Item(
            type: .book,
            title: "Book One",
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 10)), outcome: .finished)]
        )
        let novBook2 = Item(
            type: .album,
            title: "Album Two",
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 24)), outcome: .finished)]
        )
        let novApprox = Item(
            type: .film,
            title: "Month Film",
            attempts: [Attempt(end: .month(year: 2026, month: 11), outcome: .finished)]
        )
        let otherYear = Item(
            type: .film,
            title: "2025 Film",
            attempts: [Attempt(end: .day(CalendarDate(year: 2025, month: 11, day: 15)), outcome: .finished)]
        )

        let today = CalendarDate(year: 2026, month: 11, day: 24)
        let year2026 = LookbackBuilder.buildYear(2026, from: [novBook1, novBook2, novApprox, otherYear], today: today)

        // Default selection on current year is today
        XCTAssertEqual(year2026.defaultSelection, .day(today))

        // November 2026: Nov 1 is Sunday -> 6 leading empty cells on Monday-first grid
        let nov = try! XCTUnwrap(year2026.month(11))
        XCTAssertEqual(nov.monthName, "November")
        XCTAssertEqual(nov.weekdaySymbols, ["M", "T", "W", "T", "F", "S", "S"])
        XCTAssertEqual(nov.leadingEmptyCount, 6)
        XCTAssertEqual(nov.days.count, 30)
        XCTAssertEqual(nov.cells.count, 36)
        XCTAssertEqual(nov.completionCount, 3)

        // Today is NOT future, Nov 25+ IS future, December IS future
        XCTAssertEqual(nov.day(24)?.isToday, true)
        XCTAssertEqual(nov.day(24)?.isFuture, false)
        XCTAssertEqual(nov.day(24)?.hasCompletion, true)
        XCTAssertEqual(nov.day(25)?.isFuture, true)
        XCTAssertEqual(nov.day(25)?.isToday, false)
        XCTAssertEqual(nov.day(25)?.hasCompletion, false)

        let dec = try! XCTUnwrap(year2026.month(12))
        XCTAssertTrue(dec.days.allSatisfy(\.isFuture))
        XCTAssertEqual(dec.completionCount, 0)

        let jan = try! XCTUnwrap(year2026.month(1))
        XCTAssertFalse(jan.days.contains(where: \.isFuture))
        // Jan 1, 2026 is Thursday -> 3 leading empty cells (M, T, W)
        XCTAssertEqual(jan.leadingEmptyCount, 3)

        // Leap year check: Feb 2024 has 29 days, Feb 2026 has 28 days
        let feb2026 = try! XCTUnwrap(year2026.month(2))
        XCTAssertEqual(feb2026.days.count, 28)
        let year2024 = LookbackBuilder.buildYear(2024, from: [], today: today)
        XCTAssertEqual(year2024.month(2)?.days.count, 29)
    }

    func testAvailableYearsSortedDescendingAlwaysIncludesCurrentYearAndIgnoresDropsAndUnknown() {
        let today = CalendarDate(year: 2026, month: 11, day: 24)
        XCTAssertEqual(LookbackBuilder.availableYears(from: [], today: today), [2026])

        let book2013 = Item(
            type: .book,
            title: "Old Book",
            attempts: [Attempt(end: .year(year: 2013), outcome: .finished)]
        )
        let book2024 = Item(
            type: .book,
            title: "2024 Book",
            attempts: [Attempt(end: .month(year: 2024, month: 8), outcome: .finished)]
        )
        let dropped2020 = Item(
            type: .film,
            title: "Dropped 2020",
            attempts: [Attempt(end: .day(CalendarDate(year: 2020, month: 4, day: 1)), outcome: .dropped)]
        )
        let unknownItem = Item(
            type: .film,
            title: "Undated",
            attempts: [Attempt(end: .unknown, outcome: .finished)]
        )

        let years = LookbackBuilder.availableYears(
            from: [book2013, book2024, dropped2020, unknownItem],
            today: today
        )
        XCTAssertEqual(years, [2026, 2024, 2013])
    }

    func testMultipleCompletionsOnSameItemAndSameDayHaveDistinctIDsAndAppearTogether() {
        let dune = Item(
            type: .book,
            title: "Dune",
            attempts: [
                Attempt(end: .month(year: 2015, month: 6), outcome: .finished, format: .paper, origin: .goodreads),
                Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 21)), outcome: .finished, format: .audiobook, origin: .cairn),
            ]
        )
        let severance = Item(
            type: .series,
            title: "Severance",
            boundedRun: true,
            attempts: [
                Attempt(
                    end: .day(CalendarDate(year: 2026, month: 11, day: 21)),
                    outcome: .finished,
                    seasons: [
                        SeasonFinish(season: 2, end: .day(CalendarDate(year: 2026, month: 11, day: 21)))
                    ],
                    origin: .cairn
                )
            ]
        )

        let today = CalendarDate(year: 2026, month: 11, day: 24)
        let year2026 = LookbackBuilder.buildYear(2026, from: [dune, severance], today: today)
        let nov21 = year2026.day(CalendarDate(year: 2026, month: 11, day: 21))

        XCTAssertEqual(nov21?.completionCount, 3)
        XCTAssertEqual(Set(nov21?.completions.map(\.id) ?? []).count, 3)
        XCTAssertEqual(year2026.month(11)?.completionCount, 3)

        let year2015 = LookbackBuilder.buildYear(2015, from: [dune, severance], today: today)
        XCTAssertEqual(year2015.month(6)?.completionCount, 1)
        XCTAssertEqual(year2015.defaultSelection, .day(CalendarDate(year: 2015, month: 6, day: 1)))
    }

    func testPiecesShadingNormalizationMonthSummariesAndUndatedPieces() {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("note.md")
        let today = CalendarDate(year: 2026, month: 11, day: 24)

        let pieces: [Piece] = [
            // Nov 10: 4 pieces (busiest day -> shadeLevel 1.0)
            Piece(id: "p1", title: "A1", sourceURL: URL(string: "https://economist.com/1"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p2", title: "A2", sourceURL: URL(string: "https://economist.com/2"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p3", title: "V1", sourceURL: URL(string: "https://youtube.com/watch?v=1"), kind: .video, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            Piece(id: "p4", title: "E1", sourceURL: URL(string: "https://npr.org/ep1"), kind: .episode, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
            // Nov 11: 1 piece -> shadeLevel 0.25
            Piece(id: "p5", title: "A3", sourceURL: URL(string: "https://simonwillison.net/1"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 11), origin: .clippings(noteURL)),
            // Oct 5: 2 pieces -> shadeLevel 0.5
            Piece(id: "p6", title: "A4", sourceURL: URL(string: "https://economist.com/3"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 10, day: 5), origin: .clippings(noteURL)),
            Piece(id: "p7", title: "A5", sourceURL: nil, kind: .article, finishedAt: CalendarDate(year: 2026, month: 10, day: 5), origin: .clippings(noteURL)),
            // Different year (2024)
            Piece(id: "p8", title: "Old Piece", sourceURL: URL(string: "https://economist.com/old"), kind: .article, finishedAt: CalendarDate(year: 2024, month: 8, day: 1), origin: .clippings(noteURL)),
            // Undated piece
            Piece(id: "p9", title: "Undated Piece", sourceURL: nil, kind: .article, finishedAt: nil, origin: .clippings(noteURL)),
        ]

        let years = LookbackBuilder.availableYears(from: [], pieces: pieces, today: today)
        XCTAssertEqual(years, [2026, 2024])

        let year2026 = LookbackBuilder.buildYear(2026, from: [], pieces: pieces, today: today)
        XCTAssertEqual(year2026.totalPieceCount, 7)
        XCTAssertEqual(year2026.undatedPieces.map(\.title), ["Undated Piece"])
        XCTAssertEqual(year2026.totalUndatedCount, 1)

        // Shading relative to busiest day (4 pieces on Nov 10)
        let nov10 = try! XCTUnwrap(year2026.day(CalendarDate(year: 2026, month: 11, day: 10)))
        XCTAssertEqual(nov10.pieceCount, 4)
        XCTAssertEqual(nov10.shadeLevel, 1.0, accuracy: 0.0001)

        let nov11 = try! XCTUnwrap(year2026.day(CalendarDate(year: 2026, month: 11, day: 11)))
        XCTAssertEqual(nov11.pieceCount, 1)
        XCTAssertEqual(nov11.shadeLevel, 0.25, accuracy: 0.0001)

        let oct5 = try! XCTUnwrap(year2026.day(CalendarDate(year: 2026, month: 10, day: 5)))
        XCTAssertEqual(oct5.pieceCount, 2)
        XCTAssertEqual(oct5.shadeLevel, 0.5, accuracy: 0.0001)

        let nov12 = try! XCTUnwrap(year2026.day(CalendarDate(year: 2026, month: 11, day: 12)))
        XCTAssertEqual(nov12.pieceCount, 0)
        XCTAssertEqual(nov12.shadeLevel, 0.0, accuracy: 0.0001)

        // Month summary: piece count, kind split, top sites
        let nov = try! XCTUnwrap(year2026.month(11))
        XCTAssertEqual(nov.pieceCount, 5)
        XCTAssertEqual(nov.kindSplit.article, 3)
        XCTAssertEqual(nov.kindSplit.video, 1)
        XCTAssertEqual(nov.kindSplit.episode, 1)
        XCTAssertEqual(nov.kindSplit.total, 5)
        XCTAssertEqual(nov.topSites.first?.site, "economist.com")
        XCTAssertEqual(nov.topSites.first?.count, 2)
        XCTAssertEqual(nov.topSites.map(\.site), ["economist.com", "npr.org", "simonwillison.net", "youtube.com"])

        // Zero pieces year has shadeLevel 0 everywhere
        let emptyYear = LookbackBuilder.buildYear(2025, from: [], pieces: pieces, today: today)
        XCTAssertTrue(emptyYear.months.flatMap(\.days).allSatisfy { $0.shadeLevel == 0 })

        // Past year default selection picks latest day with pieces if no completions
        let year2024 = LookbackBuilder.buildYear(2024, from: [], pieces: pieces, today: today)
        XCTAssertEqual(year2024.defaultSelection, .day(CalendarDate(year: 2024, month: 8, day: 1)))
    }
}
