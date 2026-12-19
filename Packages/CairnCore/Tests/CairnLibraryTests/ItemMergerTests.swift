import XCTest
@testable import CairnLibrary
import CairnModel

final class ItemMergerTests: XCTestCase {
    private let itemID = UUID(uuidString: "6F1C2B9E-0D4A-4E57-9A43-2C1D0B7E5A11")!
    private let earlier = Date(timeIntervalSince1970: 1_795_521_600) // 2026-11-24 12:00 UTC
    private let later = Date(timeIntervalSince1970: 1_795_522_200)   // 2026-11-24 12:10 UTC
    private let latest = Date(timeIntervalSince1970: 1_795_522_800)  // 2026-11-24 12:20 UTC

    private func book(page: Int, configure: (inout Item) -> Void = { _ in }) -> ItemDocument {
        var item = Item(
            id: itemID,
            type: .book,
            title: "Middlemarch",
            creator: "George Eliot",
            length: ItemLength(value: 796, unit: .pages),
            added: CalendarDate(year: 2026, month: 11, day: 1),
            attempts: [Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), progress: .page(page))]
        )
        configure(&item)
        return ItemDocument(item: item, body: "")
    }

    func testFurthestProgressOnTheOpenAttemptWinsEvenWhenItIsTheOlderVersion() {
        let mac = ItemVersion(document: book(page: 340), modificationDate: earlier)
        let phone = ItemVersion(document: book(page: 312), modificationDate: later)

        let merged = ItemMerger.merge([mac, phone])

        XCTAssertEqual(merged.item.openAttempt?.progress, .page(340))
    }

    func testEditsToDifferentFieldsOnEachDeviceAreCombined() {
        let mac = ItemVersion(document: book(page: 300) { item in
            item.rating = Rating(value: 4)
            item.deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 30), note: "book club")
            item.tags = ["classics"]
        }, modificationDate: earlier)
        let phone = ItemVersion(document: book(page: 312) { item in
            item.tags = ["victorian"]
        }, modificationDate: later)

        let merged = ItemMerger.merge([mac, phone]).item

        XCTAssertEqual(merged.openAttempt?.progress, .page(312))
        XCTAssertEqual(merged.rating, Rating(value: 4))
        XCTAssertEqual(merged.deadline, Deadline(date: CalendarDate(year: 2026, month: 12, day: 30), note: "book club"))
        XCTAssertEqual(merged.tags, ["victorian", "classics"])
    }

    func testFinishingOnOneDeviceAndLoggingOnTheOtherKeepsBoth() {
        let finishedOn = FuzzyDate.day(CalendarDate(year: 2026, month: 11, day: 24))
        let mac = ItemVersion(document: book(page: 700) { item in
            try? item.finish(on: finishedOn)
        }, modificationDate: earlier)
        let phone = ItemVersion(document: book(page: 796), modificationDate: later)

        let merged = ItemMerger.merge([mac, phone]).item

        XCTAssertEqual(merged.status, .done)
        XCTAssertEqual(merged.attempts.count, 1)
        XCTAssertEqual(merged.attempts[0].end, finishedOn)
        XCTAssertEqual(merged.attempts[0].progress, .page(796))
    }

    func testNewestEditWinsWhenBothDevicesChangedTheSameField() {
        let mac = ItemVersion(document: book(page: 312) { item in
            item.deadline = Deadline(date: CalendarDate(year: 2027, month: 1, day: 2))
            item.rating = Rating(value: 3)
        }, modificationDate: later)
        let phone = ItemVersion(document: book(page: 312) { item in
            item.deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 30), note: "book club")
            item.rating = Rating(value: 5)
        }, modificationDate: earlier)

        let merged = ItemMerger.merge([phone, mac]).item

        XCTAssertEqual(merged.deadline, Deadline(date: CalendarDate(year: 2027, month: 1, day: 2)))
        XCTAssertEqual(merged.rating, Rating(value: 3))
    }

    func testThreeVersionsMergeIntoOne() {
        let first = ItemVersion(document: ItemDocument(item: book(page: 250) { item in
            item.rating = Rating(value: 2)
        }.item, body: "Notes from the train."), modificationDate: earlier)
        let second = ItemVersion(document: book(page: 410) { item in
            item.rating = Rating(value: 4)
            try? item.pause()
        }, modificationDate: later)
        let third = ItemVersion(document: book(page: 380) { item in
            item.deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 30))
        }, modificationDate: latest)

        let merged = ItemMerger.merge([second, third, first])

        XCTAssertEqual(merged.item.openAttempt?.progress, .page(410))
        XCTAssertEqual(merged.item.rating, Rating(value: 4))
        XCTAssertEqual(merged.item.deadline, Deadline(date: CalendarDate(year: 2026, month: 12, day: 30)))
        XCTAssertEqual(merged.item.status, .inProgress, "the newest version had resumed or never paused")
        XCTAssertEqual(merged.body, "Notes from the train.")
    }

    func testTheLatestProgressLogTimeIsKeptSoABehindAlertResetHoldsOnBothDevices() {
        let mac = ItemVersion(document: book(page: 340) { item in
            item.attempts[0].progressLogged = self.earlier
        }, modificationDate: earlier)
        let phone = ItemVersion(document: book(page: 312) { item in
            item.attempts[0].progressLogged = self.later
        }, modificationDate: later)

        let merged = ItemMerger.merge([mac, phone]).item

        XCTAssertEqual(merged.openAttempt?.progress, .page(340))
        XCTAssertEqual(merged.lastProgressLogged, later)
    }

    func testEpisodeEntriesFromBothDevicesAreKept() {
        let dec18 = CalendarDate(year: 2026, month: 12, day: 18)
        let dec19 = CalendarDate(year: 2026, month: 12, day: 19)
        func series(_ entries: [EpisodeEntry], counts: [Int: Int] = [:]) -> ItemDocument {
            let last = entries.last!
            let item = Item(
                id: itemID,
                type: .series,
                title: "Severance",
                seasonEpisodeCounts: counts,
                added: CalendarDate(year: 2026, month: 11, day: 1),
                attempts: [Attempt(
                    start: .day(CalendarDate(year: 2026, month: 12, day: 1)),
                    progress: .seasonEpisode(season: last.season, episode: last.episode),
                    episodes: entries
                )]
            )
            return ItemDocument(item: item, body: "")
        }
        let mac = ItemVersion(document: series([
            EpisodeEntry(season: 1, episode: 1, date: dec18),
            EpisodeEntry(season: 1, episode: 2, date: dec18),
        ], counts: [1: 9]), modificationDate: earlier)
        let phone = ItemVersion(document: series([
            EpisodeEntry(season: 1, episode: 1, date: dec18),
            EpisodeEntry(season: 1, episode: 3, date: dec19),
        ]), modificationDate: later)

        let merged = ItemMerger.merge([mac, phone]).item

        XCTAssertEqual(merged.openAttempt?.episodes.map(\.episode), [1, 2, 3])
        XCTAssertEqual(merged.openAttempt?.progress, .seasonEpisode(season: 1, episode: 3))
        XCTAssertEqual(merged.seasonEpisodeCounts, [1: 9])
    }

    func testAnEntryDeletedOnOneDeviceStaysDeletedAfterAnUnrelatedEditOnTheOther() throws {
        let dec18 = CalendarDate(year: 2026, month: 12, day: 18)
        var base = Item(
            id: itemID,
            type: .series,
            title: "Severance",
            added: CalendarDate(year: 2026, month: 11, day: 1),
            attempts: [Attempt(start: .day(CalendarDate(year: 2026, month: 12, day: 1)))]
        )
        try base.logEpisode(season: 1, episode: 2, on: dec18)
        try base.logEpisode(season: 1, episode: 3, on: dec18)

        var mac = base
        try mac.deleteEpisodeEntry(EpisodeEntry(season: 1, episode: 3, date: dec18))
        var phone = base
        phone.tags = ["drama"]

        let merged = ItemMerger.merge([
            ItemVersion(document: ItemDocument(item: mac), modificationDate: earlier),
            ItemVersion(document: ItemDocument(item: phone), modificationDate: later),
        ]).item

        XCTAssertEqual(merged.openAttempt?.episodes, [EpisodeEntry(season: 1, episode: 2, date: dec18)])
        XCTAssertEqual(merged.openAttempt?.progress, .seasonEpisode(season: 1, episode: 2))
        XCTAssertEqual(merged.tags, ["drama"])
    }
}
