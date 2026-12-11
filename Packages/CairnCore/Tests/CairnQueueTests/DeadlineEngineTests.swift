import XCTest
@testable import CairnQueue
@testable import CairnModel

final class DeadlineEngineTests: XCTestCase {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> CalendarDate {
        CalendarDate(year: year, month: month, day: day)
    }

    private func makeItem(
        id: UUID = UUID(),
        type: ItemType,
        title: String = "Test Item",
        length: ItemLength? = nil,
        queued: Bool = false,
        deadline: Deadline? = nil,
        attempts: [Attempt] = []
    ) -> Item {
        Item(
            id: id,
            type: type,
            title: title,
            length: length,
            added: date(2026, 11, 1),
            queued: queued,
            deadline: deadline,
            attempts: attempts
        )
    }

    // MARK: - Slice 1: remainingLength, daysRequired, startByDate

    func testRemainingLengthAndDaysRequiredForAllTypesWithAndWithoutProgress() {
        let pace = PaceSettings(pagesPerDay: 30, episodesPerDay: 1, lessonsPerTwoDays: 1)

        // Book: 412 pages, no progress -> 412 remaining, ceil(412/30) = 14 days
        let book = makeItem(type: .book, length: ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(DeadlineEngine.remainingLength(for: book), 412)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: book, pace: pace), 14)

        // Book with page progress: 412 pages, page 112 -> 300 remaining, 10 days
        let bookPageProgress = makeItem(
            type: .book,
            length: ItemLength(value: 412, unit: .pages),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .page(112))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: bookPageProgress), 300)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: bookPageProgress, pace: pace), 10)

        // Book with percent progress: 400 pages, 25% -> 300 remaining, 10 days
        let bookPercentProgress = makeItem(
            type: .book,
            length: ItemLength(value: 400, unit: .pages),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .percent(25))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: bookPercentProgress), 300, accuracy: 0.001)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: bookPercentProgress, pace: pace), 10)

        // Book with unknown length -> fallback 1 day
        let unknownBook = makeItem(type: .book, length: nil)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: unknownBook, pace: pace), 1)

        // Book at 100% -> minimum 1 day
        let finishedPagesBook = makeItem(
            type: .book,
            length: ItemLength(value: 300, unit: .pages),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .page(300))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: finishedPagesBook), 0)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: finishedPagesBook, pace: pace), 1)

        // Series: 10 episodes -> 10 days (at 1/day); S1E4 -> 6 remaining, 6 days
        let series = makeItem(type: .series, length: ItemLength(value: 10, unit: .episodes))
        XCTAssertEqual(DeadlineEngine.remainingLength(for: series), 10)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: series, pace: pace), 10)

        let seriesProgress = makeItem(
            type: .series,
            length: ItemLength(value: 10, unit: .episodes),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .seasonEpisode(season: 1, episode: 4))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: seriesProgress), 6)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: seriesProgress, pace: pace), 6)

        // A later season counts too. Cairn does not know each season's episode count, so the episode number
        // within the season is the progress it can be sure of: S3E2 of 30 episodes leaves at most 28.
        let laterSeasonProgress = makeItem(
            type: .series,
            length: ItemLength(value: 30, unit: .episodes),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .seasonEpisode(season: 3, episode: 2))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: laterSeasonProgress), 28)

        // Podcast: 12 episodes, 5 completed -> 7 remaining; at 2 ep/day -> ceil(7/2) = 4 days
        let podcast = makeItem(
            type: .podcast,
            length: ItemLength(value: 12, unit: .episodes),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .episodes(5))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: podcast), 7)
        XCTAssertEqual(
            DeadlineEngine.daysRequired(for: podcast, pace: PaceSettings(pagesPerDay: 30, episodesPerDay: 2, lessonsPerTwoDays: 1)),
            4
        )

        // Course: 20 lessons at 1 lesson per 2 days -> ceil(20 * 2 / 1) = 40 days
        let course = makeItem(type: .course, length: ItemLength(value: 20, unit: .lessons))
        XCTAssertEqual(DeadlineEngine.remainingLength(for: course), 20)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: course, pace: pace), 40)

        // Course with 5 lessons completed, pace 3 lessons per 2 days -> ceil(15 * 2 / 3) = 10 days
        let courseProgress = makeItem(
            type: .course,
            length: ItemLength(value: 20, unit: .lessons),
            attempts: [Attempt(start: .day(date(2026, 11, 1)), progress: .lessons(5))]
        )
        XCTAssertEqual(DeadlineEngine.remainingLength(for: courseProgress), 15)
        XCTAssertEqual(
            DeadlineEngine.daysRequired(for: courseProgress, pace: PaceSettings(pagesPerDay: 30, episodesPerDay: 1, lessonsPerTwoDays: 3)),
            10
        )

        // Film & Album: always 1 day regardless of minutes length
        let film = makeItem(type: .film, length: ItemLength(value: 180, unit: .minutes))
        let album = makeItem(type: .album)
        XCTAssertEqual(DeadlineEngine.remainingLength(for: film), 1)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: film, pace: pace), 1)
        XCTAssertEqual(DeadlineEngine.remainingLength(for: album), 1)
        XCTAssertEqual(DeadlineEngine.daysRequired(for: album, pace: pace), 1)
    }

    func testStartByDateIncludesThreeDaysSlackAndReturnsNilWithoutDeadline() {
        let pace = PaceSettings.default

        let noDeadline = makeItem(type: .film)
        XCTAssertNil(DeadlineEngine.startByDate(for: noDeadline, pace: pace, calendar: utcCalendar))

        // Film due 2026-12-10: 1 day + 3 days slack = 4 days -> 2026-12-06
        let film = makeItem(type: .film, deadline: Deadline(date: date(2026, 12, 10), note: "leaves Netflix"))
        XCTAssertEqual(DeadlineEngine.startByDate(for: film, pace: pace, calendar: utcCalendar), date(2026, 12, 6))

        // Book (796 pages) due 2027-02-15: ceil(796/30) = 27 days + 3 slack = 30 days -> 2027-01-16
        let book = makeItem(
            type: .book,
            length: ItemLength(value: 796, unit: .pages),
            deadline: Deadline(date: date(2027, 2, 15), note: "book club")
        )
        XCTAssertEqual(DeadlineEngine.startByDate(for: book, pace: pace, calendar: utcCalendar), date(2027, 1, 16))

        // Course (20 lessons) due 2027-01-31: 40 days + 3 slack = 43 days -> 2026-12-19
        let course = makeItem(
            type: .course,
            length: ItemLength(value: 20, unit: .lessons),
            deadline: Deadline(date: date(2027, 1, 31))
        )
        XCTAssertEqual(DeadlineEngine.startByDate(for: course, pace: pace, calendar: utcCalendar), date(2026, 12, 19))
    }

    // MARK: - Slice 2: Lifted items & reason text

    func testSevenDayLiftWindowBoundariesOrderingAndRankPreservation() {
        let pace = PaceSettings.default
        // Film A: due 2026-12-10 -> startBy = 2026-12-06 -> 7-day lift window starts 2026-11-29
        let filmA = makeItem(
            type: .film,
            title: "Oppenheimer",
            deadline: Deadline(date: date(2026, 12, 10), note: "leaves Netflix")
        )
        // Book B: 300 pages -> 10 days + 3 slack = 13 days; due 2026-12-16 -> startBy = 2026-12-03 -> lift window starts 2026-11-26
        let bookB = makeItem(
            type: .book,
            title: "Small Things Like These",
            length: ItemLength(value: 300, unit: .pages),
            deadline: Deadline(date: date(2026, 12, 16), note: "book club")
        )
        // Film C: same startBy as Film A (2026-12-06), higher rank (rank 1 vs rank 3)
        let filmC = makeItem(
            type: .film,
            title: "Arrival",
            deadline: Deadline(date: date(2026, 12, 10))
        )
        // In-progress item should not be lifted even if passed into entries
        let started = makeItem(
            type: .film,
            title: "Already Started",
            deadline: Deadline(date: date(2026, 12, 10)),
            attempts: [Attempt(start: .day(date(2026, 11, 20)))]
        )

        let queueOrder = [filmC.id, bookB.id, filmA.id]
        let ranked = QueueEngine.orderedItems([filmA, bookB, filmC, started], queueOrder: queueOrder)

        // Day -8 before Film A's startBy (2026-11-28): Book B IS lifted (window started 2026-11-26), Film A & C are NOT
        let onNov28 = DeadlineEngine.liftedItems(from: ranked, pace: pace, today: date(2026, 11, 28), calendar: utcCalendar)
        XCTAssertEqual(onNov28.map(\.element.id), [bookB.id])
        XCTAssertEqual(onNov28.map(\.rank), [2])

        // Day -7 before Film A's startBy (2026-11-29): Book B (startBy Dec 3), then Film C (startBy Dec 6, rank 1), then Film A (startBy Dec 6, rank 3)
        let onNov29 = DeadlineEngine.liftedItems(from: ranked, pace: pace, today: date(2026, 11, 29), calendar: utcCalendar)
        XCTAssertEqual(onNov29.map(\.element.id), [bookB.id, filmC.id, filmA.id])
        XCTAssertEqual(onNov29.map(\.rank), [2, 1, 3])
        XCTAssertEqual(onNov29.map(\.startByDate), [date(2026, 12, 3), date(2026, 12, 6), date(2026, 12, 6)])

        // On deadline day itself (2026-12-10): Film A & C still lifted
        let onDec10 = DeadlineEngine.liftedItems(from: ranked, pace: pace, today: date(2026, 12, 10), calendar: utcCalendar)
        XCTAssertTrue(onDec10.contains(where: { $0.element.id == filmA.id }))

        // Day after deadline (2026-12-11): Film A & C are missed, no longer lifted
        let onDec11 = DeadlineEngine.liftedItems(from: ranked, pace: pace, today: date(2026, 12, 11), calendar: utcCalendar)
        XCTAssertEqual(onDec11.map(\.element.id), [bookB.id])
    }

    func testLiftReasonFormattingWithAndWithoutNote() {
        // Book 840 pages (28 days at 30/day) + 3 days slack = 31 days -> due 2027-02-15 -> startBy 2027-01-15
        let withNote = makeItem(
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 840, unit: .pages),
            deadline: Deadline(date: date(2027, 2, 15), note: "book club")
        )
        let withoutNote = makeItem(
            type: .book,
            title: "No Note Book",
            length: ItemLength(value: 840, unit: .pages),
            deadline: Deadline(date: date(2027, 2, 15), note: nil)
        )
        let emptyNote = makeItem(
            type: .film,
            title: "Empty Note Film",
            deadline: Deadline(date: date(2027, 2, 10), note: "   ")
        )

        let entries = QueueEngine.orderedItems([withNote, withoutNote, emptyNote], queueOrder: [])
        let lifted = DeadlineEngine.liftedItems(from: entries, pace: .default, today: date(2027, 2, 1), calendar: utcCalendar)

        let reasonByID = Dictionary(uniqueKeysWithValues: lifted.map { ($0.element.id, $0.reason) })
        XCTAssertEqual(reasonByID[withNote.id], "start by 15 Jan to finish by 15 Feb (book club)")
        XCTAssertEqual(reasonByID[withoutNote.id], "start by 15 Jan to finish by 15 Feb")
        XCTAssertEqual(reasonByID[emptyNote.id], "start by 6 Feb to finish by 10 Feb")
    }

    // MARK: - Slice 3: Missed deadlines & Keep / New date / Drop actions

    func testMissedDeadlineItemsFiltersUnfinishedPastDeadlinesOnly() {
        let today = date(2026, 12, 11)
        let pastDeadline = Deadline(date: date(2026, 12, 10), note: "leaves Netflix")
        let earlierPastDeadline = Deadline(date: date(2026, 12, 5), note: "overdue")
        let todayDeadline = Deadline(date: date(2026, 12, 11))
        let futureDeadline = Deadline(date: date(2026, 12, 15))

        let queuedMissed = makeItem(type: .film, title: "Queued Missed", deadline: pastDeadline)
        let inProgressMissed = makeItem(
            type: .book,
            title: "In Progress Missed",
            deadline: earlierPastDeadline,
            attempts: [Attempt(start: .day(date(2026, 11, 20)))]
        )
        let pausedMissed = makeItem(
            type: .series,
            title: "Paused Missed",
            deadline: pastDeadline,
            attempts: [Attempt(start: .day(date(2026, 11, 15)), paused: true)]
        )
        let requeuedDoneMissed = makeItem(
            type: .book,
            title: "Requeued Done Missed",
            queued: true,
            deadline: pastDeadline,
            attempts: [Attempt(start: .day(date(2025, 1, 1)), end: .day(date(2025, 1, 10)), outcome: .finished)]
        )
        let doneWithPastDeadline = makeItem(
            type: .film,
            title: "Done Film",
            deadline: pastDeadline,
            attempts: [Attempt(start: .day(date(2026, 12, 1)), end: .day(date(2026, 12, 9)), outcome: .finished)]
        )
        let droppedWithPastDeadline = makeItem(
            type: .book,
            title: "Dropped Book",
            deadline: pastDeadline,
            attempts: [Attempt(start: .day(date(2026, 12, 1)), end: .day(date(2026, 12, 9)), outcome: .dropped)]
        )
        let dueToday = makeItem(type: .album, title: "Due Today", deadline: todayDeadline)
        let dueFuture = makeItem(type: .film, title: "Due Future", deadline: futureDeadline)
        let noDeadline = makeItem(type: .book, title: "No Deadline")

        let all = [
            queuedMissed, inProgressMissed, pausedMissed, requeuedDoneMissed,
            doneWithPastDeadline, droppedWithPastDeadline, dueToday, dueFuture, noDeadline,
        ]

        let missed = DeadlineEngine.missedDeadlineItems(from: all, today: today)
        let missedIDs = Set(missed.map(\.id))
        XCTAssertEqual(missedIDs, Set([queuedMissed.id, inProgressMissed.id, pausedMissed.id, requeuedDoneMissed.id]))
        // Sorted earliest deadline first
        XCTAssertEqual(missed.first?.id, inProgressMissed.id)
    }

    func testMissedDeadlineKeepNewDateAndDropActions() throws {
        let today = date(2026, 12, 11)
        let pastDeadline = Deadline(date: date(2026, 12, 10), note: "book club")

        // Keep clears deadline while preserving queued/in-progress status
        var queuedKeep = makeItem(type: .book, title: "Keep Queued", deadline: pastDeadline)
        DeadlineEngine.keepMissedDeadline(&queuedKeep)
        XCTAssertNil(queuedKeep.deadline)
        XCTAssertEqual(queuedKeep.status, .queued)
        XCTAssertTrue(DeadlineEngine.missedDeadlineItems(from: [queuedKeep], today: today).isEmpty)

        // New date updates date and preserves note
        var queuedReschedule = makeItem(type: .book, title: "Reschedule", deadline: pastDeadline)
        DeadlineEngine.updateDeadline(&queuedReschedule, to: date(2026, 12, 20))
        XCTAssertEqual(queuedReschedule.deadline, Deadline(date: date(2026, 12, 20), note: "book club"))
        XCTAssertTrue(DeadlineEngine.missedDeadlineItems(from: [queuedReschedule], today: today).isEmpty)

        // Drop on queued item adds dropped attempt, clears queued & deadline
        var queuedDrop = makeItem(type: .film, title: "Drop Queued", queued: true, deadline: pastDeadline)
        try DeadlineEngine.dropMissedDeadline(&queuedDrop, on: today)
        XCTAssertEqual(queuedDrop.status, .dropped)
        XCTAssertFalse(queuedDrop.queued)
        XCTAssertNil(queuedDrop.deadline)
        XCTAssertEqual(queuedDrop.attempts.last?.outcome, .dropped)
        XCTAssertEqual(queuedDrop.attempts.last?.end, .day(today))
        XCTAssertTrue(DeadlineEngine.missedDeadlineItems(from: [queuedDrop], today: today).isEmpty)

        // Drop on in-progress item ends open attempt with outcome .dropped and clears deadline
        var inProgressDrop = makeItem(
            type: .book,
            title: "Drop In Progress",
            length: ItemLength(value: 300, unit: .pages),
            deadline: pastDeadline,
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .page(90))]
        )
        try DeadlineEngine.dropMissedDeadline(&inProgressDrop, on: today)
        XCTAssertEqual(inProgressDrop.status, .dropped)
        XCTAssertNil(inProgressDrop.deadline)
        XCTAssertEqual(inProgressDrop.attempts.count, 1)
        XCTAssertEqual(inProgressDrop.attempts[0].outcome, .dropped)
        XCTAssertEqual(inProgressDrop.attempts[0].progress, .page(90))
        XCTAssertEqual(inProgressDrop.attempts[0].end, .day(today))
    }

    func testLiftingPreservesQueueOrderAndClearingDeadlineRestoresOriginalPosition() {
        let item1 = makeItem(type: .book, title: "First", length: ItemLength(value: 300, unit: .pages))
        let item2 = makeItem(type: .book, title: "Second", length: ItemLength(value: 300, unit: .pages))
        var item3 = makeItem(
            type: .film,
            title: "Third (Lifted)",
            deadline: Deadline(date: date(2026, 12, 10), note: "festival")
        )
        let originalOrder = [item1.id, item2.id, item3.id]

        let rankedBefore = QueueEngine.orderedItems([item1, item2, item3], queueOrder: originalOrder)
        let lifted = DeadlineEngine.liftedItems(from: rankedBefore, pace: .default, today: date(2026, 12, 1), calendar: utcCalendar)
        XCTAssertEqual(lifted.map(\.element.id), [item3.id])
        XCTAssertEqual(lifted.first?.rank, 3)

        // Underlying Queue.yaml order is unchanged
        XCTAssertEqual(QueueEngine.reconcile(items: [item1, item2, item3], queueOrder: originalOrder), originalOrder)

        // Clearing deadline removes lift and item3 remains at rank 3
        DeadlineEngine.keepMissedDeadline(&item3)
        let rankedAfterClear = QueueEngine.orderedItems([item1, item2, item3], queueOrder: originalOrder)
        XCTAssertTrue(DeadlineEngine.liftedItems(from: rankedAfterClear, pace: .default, today: date(2026, 12, 1), calendar: utcCalendar).isEmpty)
        XCTAssertEqual(rankedAfterClear.map(\.element.id), originalOrder)
        XCTAssertEqual(rankedAfterClear.map(\.rank), [1, 2, 3])
    }

    // MARK: - Behind

    private let examplePace = PaceSettings(pagesPerDay: 30, episodesPerDay: 1, lessonsPerTwoDays: 1)


    private func assertStanding(
        _ state: BehindStatus.State,
        _ expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let actual: String
        switch state {
        case .none: actual = "none"
        case .behind: actual = "behind"
        case .willMiss: actual = "will miss"
        }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    /// Page 312 of 796, the worked example. A deadline is stored with a book-club note.
    private func karamazov(
        deadline: CalendarDate?,
        page: Int = 312,
        queued: Bool = false,
        paused: Bool = false,
        outcome: AttemptOutcome? = nil
    ) -> Item {
        makeItem(
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 796, unit: .pages),
            queued: queued,
            deadline: deadline.map { Deadline(date: $0, note: "book club") },
            attempts: [
                Attempt(
                    start: .day(date(2026, 12, 1)),
                    end: outcome == nil ? nil : .day(date(2026, 12, 10)),
                    outcome: outcome,
                    paused: paused,
                    progress: .page(page)
                )
            ]
        )
    }

    func testWorkedExamplePage312IsBehindWithFinishAndPushDates() {
        let book = karamazov(deadline: date(2026, 12, 30))
        let status = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: date(2026, 12, 11),
            calendar: utcCalendar
        )

        assertStanding(status.state, "behind")
        XCTAssertEqual(status.finishDate, date(2026, 12, 28))
        XCTAssertEqual(status.pushToDate, date(2026, 12, 31))
        XCTAssertEqual(
            status.prompt?.explanation,
            "At 30 pages a day you'd finish 28 Dec, inside the 3 days' slack before 30 Dec (book club)."
        )
        XCTAssertEqual(status.prompt?.pushTitle, "Push deadline to 31 Dec?")
        XCTAssertEqual(
            status.prompt?.pushReason,
            "At 30 pages a day you'd finish 28 Dec. 31 Dec keeps your 3 days' slack."
        )

        // The same pages on 1 Dec still finish inside the slack. Today is an input.
        let earlier = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: date(2026, 12, 1),
            calendar: utcCalendar
        )
        assertStanding(earlier.state, "none")
        XCTAssertEqual(earlier.finishDate, date(2026, 12, 18))
        XCTAssertEqual(earlier.pushToDate, date(2026, 12, 21))
        XCTAssertNil(earlier.prompt)
    }

    func testBehindBoundariesAtSlackEndAndAtTheDeadline() {
        // 484 pages at 30 a day is 17 days. From 11 Dec the finish is 28 Dec.

        // Finish lands on deadline − 3 days (deadline 31 Dec): still on time.
        let onSlackEnd = DeadlineEngine.behindStatus(
            for: karamazov(deadline: date(2026, 12, 31)),
            pace: examplePace,
            today: date(2026, 12, 11),
            calendar: utcCalendar
        )
        assertStanding(onSlackEnd.state, "none")
        XCTAssertEqual(onSlackEnd.finishDate, date(2026, 12, 28))
        XCTAssertEqual(onSlackEnd.pushToDate, date(2026, 12, 31))
        XCTAssertNil(onSlackEnd.prompt)

        // Finish lands on the deadline itself: behind, not will miss.
        let onDeadline = DeadlineEngine.behindStatus(
            for: karamazov(deadline: date(2026, 12, 28)),
            pace: examplePace,
            today: date(2026, 12, 11),
            calendar: utcCalendar
        )
        assertStanding(onDeadline.state, "behind")
        XCTAssertEqual(onDeadline.finishDate, date(2026, 12, 28))
        XCTAssertEqual(onDeadline.pushToDate, date(2026, 12, 31))
        XCTAssertEqual(
            onDeadline.prompt?.explanation,
            "At 30 pages a day you'd finish 28 Dec, inside the 3 days' slack before 28 Dec (book club)."
        )

        // Finish the day after the deadline: will miss.
        let pastDeadline = DeadlineEngine.behindStatus(
            for: karamazov(deadline: date(2026, 12, 27)),
            pace: examplePace,
            today: date(2026, 12, 11),
            calendar: utcCalendar
        )
        assertStanding(pastDeadline.state, "will miss")
        XCTAssertEqual(pastDeadline.finishDate, date(2026, 12, 28))
        XCTAssertEqual(pastDeadline.pushToDate, date(2026, 12, 31))
        XCTAssertEqual(
            pastDeadline.prompt?.explanation,
            "At 30 pages a day you'd finish 28 Dec, after your 27 Dec deadline (book club)."
        )
        XCTAssertEqual(pastDeadline.prompt?.pushTitle, "Push deadline to 31 Dec?")
        XCTAssertEqual(
            pastDeadline.prompt?.pushReason,
            "At 30 pages a day you'd finish 28 Dec. 31 Dec keeps your 3 days' slack."
        )
    }

    func testOnlyInProgressItemsWithADeadlineCanBeBehind() {
        let today = date(2026, 12, 11)
        let deadline = date(2026, 12, 30)

        let noDeadline = DeadlineEngine.behindStatus(
            for: karamazov(deadline: nil),
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(noDeadline.state, "none")
        XCTAssertEqual(noDeadline.finishDate, date(2026, 12, 28))
        XCTAssertEqual(noDeadline.pushToDate, date(2026, 12, 31))
        XCTAssertNil(noDeadline.prompt)

        let queued = karamazov(deadline: deadline, queued: true)
        XCTAssertEqual(queued.status, .queued)
        assertStanding(
            DeadlineEngine.behindStatus(for: queued, pace: examplePace, today: today, calendar: utcCalendar).state,
            "none"
        )

        let paused = karamazov(deadline: deadline, paused: true)
        XCTAssertEqual(paused.status, .paused)
        let pausedStatus = DeadlineEngine.behindStatus(
            for: paused,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(pausedStatus.state, "none")
        XCTAssertEqual(pausedStatus.finishDate, date(2026, 12, 28))
        XCTAssertNil(pausedStatus.prompt)

        let done = karamazov(deadline: deadline, outcome: .finished)
        XCTAssertEqual(done.status, .done)
        assertStanding(
            DeadlineEngine.behindStatus(for: done, pace: examplePace, today: today, calendar: utcCalendar).state,
            "none"
        )

        let dropped = karamazov(deadline: deadline, outcome: .dropped)
        XCTAssertEqual(dropped.status, .dropped)
        assertStanding(
            DeadlineEngine.behindStatus(for: dropped, pace: examplePace, today: today, calendar: utcCalendar).state,
            "none"
        )
    }

    func testLoggingADaysPaceClearsBehindWhenFinishReturnsInsideSlack() throws {
        let today = date(2026, 12, 11)
        var book = karamazov(deadline: date(2026, 12, 30))
        assertStanding(
            DeadlineEngine.behindStatus(for: book, pace: examplePace, today: today, calendar: utcCalendar).state,
            "behind"
        )

        // 483 pages left is still 17 days, so the book stays behind.
        try book.logProgress(.page(313))
        let stillBehind = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(stillBehind.state, "behind")
        XCTAssertEqual(stillBehind.finishDate, date(2026, 12, 28))
        XCTAssertNotNil(stillBehind.prompt)

        // +30 pages from 312 leaves 454. ceil(454 / 30) = 16 days, finish 27 Dec,
        // which is the deadline minus 3 days.
        try book.logProgress(.page(342))
        let cleared = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(cleared.state, "none")
        XCTAssertEqual(cleared.finishDate, date(2026, 12, 27))
        XCTAssertEqual(cleared.pushToDate, date(2026, 12, 30))
        XCTAssertNil(cleared.prompt)
    }

    func testPushingDeadlineToFinishPlusThreeDaysClearsBehindAndMovesStartBy() {
        let today = date(2026, 12, 11)
        var book = karamazov(deadline: date(2026, 12, 30))
        let before = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        XCTAssertEqual(before.pushToDate, date(2026, 12, 31))

        DeadlineEngine.updateDeadline(&book, to: before.pushToDate)
        XCTAssertEqual(book.deadline, Deadline(date: date(2026, 12, 31), note: "book club"))

        let after = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(after.state, "none")
        XCTAssertNil(after.prompt)

        // 17 days at pace + 3 days' slack before 31 Dec is 11 Dec, the new start-by.
        XCTAssertEqual(
            DeadlineEngine.startByDate(for: book, pace: examplePace, calendar: utcCalendar),
            date(2026, 12, 11)
        )
    }

    func testSeriesPodcastCourseFilmAndAlbumUseTheirOwnPace() {
        let today = date(2026, 12, 11)

        // S1E2 of 8 episodes leaves 6. A series stores season and episode, not a raw episode count.
        // 6 episodes at 1 a day finish 17 Dec. Deadline 18 Dec is inside the slack.
        let series = makeItem(
            type: .series,
            title: "Andor",
            length: ItemLength(value: 8, unit: .episodes),
            deadline: Deadline(date: date(2026, 12, 18)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .seasonEpisode(season: 1, episode: 2))]
        )
        let seriesStatus = DeadlineEngine.behindStatus(
            for: series,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(seriesStatus.state, "behind")
        XCTAssertEqual(seriesStatus.finishDate, date(2026, 12, 17))
        XCTAssertEqual(seriesStatus.pushToDate, date(2026, 12, 20))
        XCTAssertEqual(
            seriesStatus.prompt?.explanation,
            "At 1 episode a day you'd finish 17 Dec, inside the 3 days' slack before 18 Dec."
        )

        let podcast = makeItem(
            type: .podcast,
            title: "Serial",
            length: ItemLength(value: 8, unit: .episodes),
            deadline: Deadline(date: date(2026, 12, 18)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .episodes(2))]
        )
        XCTAssertEqual(
            DeadlineEngine.behindStatus(for: podcast, pace: examplePace, today: today, calendar: utcCalendar),
            seriesStatus
        )

        // 6 lessons at 1 every 2 days is 12 days, finish 23 Dec, on the deadline: behind.
        let course = makeItem(
            type: .course,
            title: "SwiftUI",
            length: ItemLength(value: 10, unit: .lessons),
            deadline: Deadline(date: date(2026, 12, 23)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .lessons(4))]
        )
        let courseStatus = DeadlineEngine.behindStatus(
            for: course,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(courseStatus.state, "behind")
        XCTAssertEqual(courseStatus.finishDate, date(2026, 12, 23))
        XCTAssertEqual(courseStatus.pushToDate, date(2026, 12, 26))
        XCTAssertEqual(
            courseStatus.prompt?.explanation,
            "At 1 lesson every 2 days you'd finish 23 Dec, inside the 3 days' slack before 23 Dec."
        )

        // A film takes one day, so from 11 Dec it finishes 12 Dec.
        let film = makeItem(
            type: .film,
            title: "Stalker",
            deadline: Deadline(date: date(2026, 12, 14), note: "leaves Netflix"),
            attempts: [Attempt(start: .day(date(2026, 12, 1)))]
        )
        let filmStatus = DeadlineEngine.behindStatus(
            for: film,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(filmStatus.state, "behind")
        XCTAssertEqual(filmStatus.finishDate, date(2026, 12, 12))
        XCTAssertEqual(filmStatus.pushToDate, date(2026, 12, 15))
        XCTAssertEqual(
            filmStatus.prompt?.explanation,
            "You'd finish 12 Dec, inside the 3 days' slack before 14 Dec (leaves Netflix)."
        )
        XCTAssertEqual(
            filmStatus.prompt?.pushReason,
            "You'd finish 12 Dec. 15 Dec keeps your 3 days' slack."
        )

        let album = makeItem(
            type: .album,
            title: "Blue",
            deadline: Deadline(date: date(2026, 12, 14)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)))]
        )
        let albumStatus = DeadlineEngine.behindStatus(
            for: album,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(albumStatus.state, "behind")
        XCTAssertEqual(albumStatus.finishDate, date(2026, 12, 12))
        XCTAssertEqual(
            albumStatus.prompt?.explanation,
            "You'd finish 12 Dec, inside the 3 days' slack before 14 Dec."
        )
    }

    func testFinishedKnownLengthProjectsZeroDaysAndUnknownLengthStaysOneDay() {
        let today = date(2026, 12, 11)

        // Page 796 of 796 is ⌈0 ÷ 30⌉ = 0 days, so the finish is today.
        // Deadline 14 Dec ends its slack on 11 Dec, which is still on time.
        let finishedOnSlackEnd = DeadlineEngine.behindStatus(
            for: karamazov(deadline: date(2026, 12, 14), page: 796),
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(finishedOnSlackEnd.state, "none")
        XCTAssertEqual(finishedOnSlackEnd.finishDate, today)
        XCTAssertEqual(finishedOnSlackEnd.pushToDate, date(2026, 12, 14))
        XCTAssertNil(finishedOnSlackEnd.prompt)

        // Finishing today, on a deadline of today, is behind rather than will miss.
        let finishedOnDeadline = DeadlineEngine.behindStatus(
            for: karamazov(deadline: today, page: 796),
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(finishedOnDeadline.state, "behind")
        XCTAssertEqual(finishedOnDeadline.finishDate, today)
        XCTAssertEqual(finishedOnDeadline.pushToDate, date(2026, 12, 14))

        // An unknown length keeps the one-day fallback, so a deadline of today will miss.
        let unknown = makeItem(
            type: .book,
            title: "Untitled",
            deadline: Deadline(date: today),
            attempts: [Attempt(start: .day(date(2026, 12, 1)))]
        )
        let unknownStatus = DeadlineEngine.behindStatus(
            for: unknown,
            pace: examplePace,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(unknownStatus.state, "will miss")
        XCTAssertEqual(unknownStatus.finishDate, date(2026, 12, 12))
        XCTAssertEqual(unknownStatus.pushToDate, date(2026, 12, 15))
    }

    func testPercentProgressFeedsTheProjectedFinish() {
        // 50% of 600 pages leaves 300. At 30 a day that is 10 days, finish 21 Dec.
        // Deadline 22 Dec ends its slack on 19 Dec, so the book is behind.
        let book = makeItem(
            type: .book,
            title: "Middlemarch",
            length: ItemLength(value: 600, unit: .pages),
            deadline: Deadline(date: date(2026, 12, 22)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .percent(50))]
        )
        let status = DeadlineEngine.behindStatus(
            for: book,
            pace: examplePace,
            today: date(2026, 12, 11),
            calendar: utcCalendar
        )
        assertStanding(status.state, "behind")
        XCTAssertEqual(status.finishDate, date(2026, 12, 21))
        XCTAssertEqual(status.pushToDate, date(2026, 12, 24))
        XCTAssertEqual(
            status.prompt?.explanation,
            "At 30 pages a day you'd finish 21 Dec, inside the 3 days' slack before 22 Dec."
        )
    }

    func testAPaceOfZeroIsClampedToOne() {
        let today = date(2026, 12, 11)
        // A stored 0 is not "no pace". Each count is read as 1, and the sentence uses that same 1.
        let zero = PaceSettings(pagesPerDay: 0, episodesPerDay: 0, lessonsPerTwoDays: 0)

        // Page 5 of 10 leaves 5. At 1 page a day the finish is 16 Dec, on the deadline.
        // The built-in 30 pages a day would finish in one day, on 12 Dec.
        let book = makeItem(
            type: .book,
            title: "The Mezzanine",
            length: ItemLength(value: 10, unit: .pages),
            deadline: Deadline(date: date(2026, 12, 16)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .page(5))]
        )
        let bookStatus = DeadlineEngine.behindStatus(
            for: book,
            pace: zero,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(bookStatus.state, "behind")
        XCTAssertEqual(bookStatus.finishDate, date(2026, 12, 16))
        XCTAssertEqual(bookStatus.pushToDate, date(2026, 12, 19))
        XCTAssertEqual(
            bookStatus.prompt?.explanation,
            "At 1 page a day you'd finish 16 Dec, inside the 3 days' slack before 16 Dec."
        )
        XCTAssertEqual(
            bookStatus.prompt?.pushReason,
            "At 1 page a day you'd finish 16 Dec. 19 Dec keeps your 3 days' slack."
        )

        // S1E2 of 8 leaves 6. Zero episodes a day is 1, so the finish is 17 Dec, on the deadline.
        let series = makeItem(
            type: .series,
            title: "Andor",
            length: ItemLength(value: 8, unit: .episodes),
            deadline: Deadline(date: date(2026, 12, 17)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .seasonEpisode(season: 1, episode: 2))]
        )
        let seriesStatus = DeadlineEngine.behindStatus(
            for: series,
            pace: zero,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(seriesStatus.state, "behind")
        XCTAssertEqual(seriesStatus.finishDate, date(2026, 12, 17))
        XCTAssertEqual(seriesStatus.pushToDate, date(2026, 12, 20))
        XCTAssertEqual(
            seriesStatus.prompt?.explanation,
            "At 1 episode a day you'd finish 17 Dec, inside the 3 days' slack before 17 Dec."
        )

        // 6 lessons left at 0 lessons per 2 days is 12 days, finish 23 Dec, on the deadline.
        let course = makeItem(
            type: .course,
            title: "SwiftUI",
            length: ItemLength(value: 10, unit: .lessons),
            deadline: Deadline(date: date(2026, 12, 23)),
            attempts: [Attempt(start: .day(date(2026, 12, 1)), progress: .lessons(4))]
        )
        let courseStatus = DeadlineEngine.behindStatus(
            for: course,
            pace: zero,
            today: today,
            calendar: utcCalendar
        )
        assertStanding(courseStatus.state, "behind")
        XCTAssertEqual(courseStatus.finishDate, date(2026, 12, 23))
        XCTAssertEqual(courseStatus.pushToDate, date(2026, 12, 26))
        XCTAssertEqual(
            courseStatus.prompt?.explanation,
            "At 1 lesson every 2 days you'd finish 23 Dec, inside the 3 days' slack before 23 Dec."
        )
    }
}
