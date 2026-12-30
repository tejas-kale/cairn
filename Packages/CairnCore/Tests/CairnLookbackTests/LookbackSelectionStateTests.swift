import XCTest
@testable import CairnLookback
import CairnModel

final class LookbackSelectionStateTests: XCTestCase {
    private let today = CalendarDate(year: 2026, month: 11, day: 24)

    func testOpeningClosingAndReopeningUndatedListKeepsYearCountAndFilters() throws {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("lookback-undated.md")
        let datedBook = Item(
            type: .book,
            title: "Piranesi",
            attempts: [Attempt(end: .day(CalendarDate(year: 2025, month: 4, day: 12)), outcome: .finished)]
        )
        let undatedBook = Item(
            type: .book,
            title: "Dune Messiah",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .goodreads)]
        )
        let undatedFilm = Item(
            type: .film,
            title: "Blade Runner",
            attempts: [Attempt(end: .unknown, outcome: .finished, origin: .imdb)]
        )
        let undatedPiece = Piece(
            id: "u1",
            title: "Reading Essay",
            sourceURL: URL(string: "https://lrb.co.uk/essay"),
            kind: .article,
            finishedAt: nil,
            origin: .clippings(noteURL)
        )

        let filter = LookbackFilter(yearChoice: .year(2025), types: [.book])
        let items = [datedBook, undatedBook, undatedFilm]
        let pieces = [undatedPiece]

        let filteredBefore = LookbackBuilder.buildFiltered(from: items, pieces: pieces, filter: filter, today: today)
        let yearData = try XCTUnwrap(filteredBefore.yearData)
        XCTAssertEqual(yearData.year, 2025)
        XCTAssertEqual(yearData.totalUndatedCount, 2)

        var state = LookbackSelectionState(selection: yearData.defaultSelection)
        XCTAssertFalse(state.isShowingUndated)
        XCTAssertEqual(state.undatedToggleLabel, "Show them")
        XCTAssertEqual(state.selection, .day(CalendarDate(year: 2025, month: 4, day: 12)))

        // Open undated list
        state.toggleUndated(for: yearData)
        XCTAssertTrue(state.isShowingUndated)
        XCTAssertEqual(state.selection, .undated)
        XCTAssertEqual(state.undatedToggleLabel, "Hide them")

        // Close undated list: restores previous selection, label, year, count and filters
        state.toggleUndated(for: yearData)
        XCTAssertFalse(state.isShowingUndated)
        XCTAssertEqual(state.selection, .day(CalendarDate(year: 2025, month: 4, day: 12)))
        XCTAssertEqual(state.undatedToggleLabel, "Show them")
        XCTAssertEqual(filter.yearChoice, .year(2025))
        XCTAssertEqual(filter.types, [.book])

        let filteredAfter = LookbackBuilder.buildFiltered(from: items, pieces: pieces, filter: filter, today: today)
        XCTAssertEqual(filteredAfter.yearData?.year, 2025)
        XCTAssertEqual(filteredAfter.yearData?.totalUndatedCount, 2)

        // Reopen undated list
        state.toggleUndated(for: yearData)
        XCTAssertTrue(state.isShowingUndated)
        XCTAssertEqual(state.selection, .undated)
        XCTAssertEqual(state.undatedToggleLabel, "Hide them")
    }

    func testSelectingDayOrMonthRestoresAfterHidingAndClosesOpenUndatedList() {
        let yearData = LookbackBuilder.buildYear(2025, from: [], today: today)
        var state = LookbackSelectionState(selection: yearData.defaultSelection)

        state.select(.month(year: 2025, month: 6))
        state.toggleUndated(for: yearData)
        XCTAssertTrue(state.isShowingUndated)
        XCTAssertEqual(state.undatedToggleLabel, "Hide them")

        state.toggleUndated(for: yearData)
        XCTAssertEqual(state.selection, .month(year: 2025, month: 6))
        XCTAssertEqual(state.undatedToggleLabel, "Show them")

        // Opening undated then clicking a day on the calendar closes undated and updates the restore target
        state.toggleUndated(for: yearData)
        XCTAssertTrue(state.isShowingUndated)

        let pickedDay = CalendarDate(year: 2025, month: 9, day: 18)
        state.select(.day(pickedDay))
        XCTAssertFalse(state.isShowingUndated)
        XCTAssertEqual(state.selection, .day(pickedDay))
        XCTAssertEqual(state.undatedToggleLabel, "Show them")

        state.toggleUndated(for: yearData)
        state.toggleUndated(for: yearData)
        XCTAssertEqual(state.selection, .day(pickedDay))
    }

    func testResetForYearClosesUndatedAndHidingFallsBackWhenPreviousSelectionBelongsToAnotherYear() {
        let book2024 = Item(
            type: .book,
            title: "2024 Book",
            attempts: [Attempt(end: .day(CalendarDate(year: 2024, month: 8, day: 5)), outcome: .finished)]
        )
        let year2024 = LookbackBuilder.buildYear(2024, from: [book2024], today: today)
        let year2025 = LookbackBuilder.buildYear(2025, from: [book2024], today: today)

        var state = LookbackSelectionState(selection: year2025.defaultSelection)
        state.toggleUndated(for: year2025)
        XCTAssertTrue(state.isShowingUndated)

        // Switching year closes undated and resets the restore target to the new year
        state.resetForYear(year2024.defaultSelection)
        XCTAssertFalse(state.isShowingUndated)
        XCTAssertEqual(state.undatedToggleLabel, "Show them")
        XCTAssertEqual(state.selection, .day(CalendarDate(year: 2024, month: 8, day: 5)))

        // If state was open on undated with a stale selection from another year, hiding falls back to the active year's default
        var staleState = LookbackSelectionState(selection: .day(CalendarDate(year: 2025, month: 3, day: 10)))
        staleState.toggleUndated(for: year2025)
        staleState.toggleUndated(for: year2024)
        XCTAssertFalse(staleState.isShowingUndated)
        XCTAssertEqual(staleState.selection, year2024.defaultSelection)

        // Starting directly on .undated also falls back to yearData.defaultSelection when hidden
        var startedUndated = LookbackSelectionState(selection: .undated)
        XCTAssertTrue(startedUndated.isShowingUndated)
        XCTAssertEqual(startedUndated.undatedToggleLabel, "Hide them")
        startedUndated.toggleUndated(for: year2024)
        XCTAssertFalse(startedUndated.isShowingUndated)
        XCTAssertEqual(startedUndated.selection, year2024.defaultSelection)
    }

    func testUndatedBannerStaysVisibleWhileOpenEvenIfFiltersDropCountToZero() {
        let yearData = LookbackBuilder.buildYear(2025, from: [], today: today)
        var state = LookbackSelectionState(selection: yearData.defaultSelection)

        XCTAssertFalse(state.shouldShowUndatedBanner(undatedCount: 0))
        XCTAssertTrue(state.shouldShowUndatedBanner(undatedCount: 3))

        state.toggleUndated(for: yearData)
        XCTAssertTrue(state.shouldShowUndatedBanner(undatedCount: 0))

        state.toggleUndated(for: yearData)
        XCTAssertFalse(state.shouldShowUndatedBanner(undatedCount: 0))
    }
}
