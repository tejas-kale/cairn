import XCTest
@testable import CairnQueue
@testable import CairnModel

final class QueueEngineTests: XCTestCase {
    private let day1 = CalendarDate(year: 2026, month: 11, day: 1)
    private let day2 = CalendarDate(year: 2026, month: 11, day: 2)
    private let day3 = CalendarDate(year: 2026, month: 11, day: 3)

    private func makeItem(
        id: UUID = UUID(),
        type: ItemType = .book,
        title: String,
        added: CalendarDate? = nil,
        queued: Bool = false,
        attempts: [Attempt] = []
    ) -> Item {
        Item(
            id: id,
            type: type,
            title: title,
            added: added ?? day1,
            queued: queued,
            attempts: attempts
        )
    }

    func testReconcilePreservesOrderPrunesNonQueuedAndAppendsMissingSortedByAddedThenTitle() {
        let a = makeItem(title: "Alpha", added: day2) // queued (no attempts), missing from order
        let b = makeItem(title: "Beta", added: day1) // queued (no attempts), missing from order
        let c = makeItem(title: "Charlie", added: day1) // queued, in order
        let d = makeItem(title: "Delta", added: day2) // queued, in order
        let inProgress = makeItem(title: "In Progress", added: day1, attempts: [Attempt(start: .day(day1))])
        let done = makeItem(title: "Done", added: day1, attempts: [Attempt(start: .day(day1), end: .day(day2), outcome: .finished)])
        let requeuedDone = makeItem(
            title: "Reread",
            added: day1,
            queued: true,
            attempts: [Attempt(start: .day(day1), end: .day(day2), outcome: .finished)]
        )
        let missingFromLibrary = UUID()

        let rawOrder = [d.id, inProgress.id, c.id, c.id, done.id, missingFromLibrary, requeuedDone.id]
        let items = [a, b, c, d, inProgress, done, requeuedDone]

        let reconciled = QueueEngine.reconcile(items: items, queueOrder: rawOrder)
        XCTAssertEqual(reconciled, [d.id, c.id, requeuedDone.id, b.id, a.id])
    }

    func testOrderedItemsPreservesGlobalRankWhenFilteredByType() {
        struct Wrapper: Identifiable, Equatable, Sendable {
            let item: Item
            var id: UUID { item.id }
        }

        let b1 = makeItem(type: .book, title: "Book 1", added: day1)
        let f1 = makeItem(type: .film, title: "Film 1", added: day1)
        let b2 = makeItem(type: .book, title: "Book 2", added: day1)
        let s1 = makeItem(type: .series, title: "Series 1", added: day1)
        let f2 = makeItem(type: .film, title: "Film 2", added: day2)
        let pausedFilm = makeItem(type: .film, title: "Paused Film", added: day1, attempts: [Attempt(start: .day(day1), paused: true)])

        let order = [b1.id, f1.id, b2.id, s1.id, pausedFilm.id]
        let wrappers = [b1, f1, b2, s1, f2, pausedFilm].map(Wrapper.init)

        let all = QueueEngine.orderedItems(wrappers, queueOrder: order, typeFilter: nil, item: \.item)
        XCTAssertEqual(all.map(\.id), [b1.id, f1.id, b2.id, s1.id, f2.id])
        XCTAssertEqual(all.map(\.rank), [1, 2, 3, 4, 5])

        let filmsOnly = QueueEngine.orderedItems(wrappers, queueOrder: order, typeFilter: .film, item: \.item)
        XCTAssertEqual(filmsOnly.map(\.id), [f1.id, f2.id])
        XCTAssertEqual(filmsOnly.map(\.rank), [2, 5])

        let itemsOverload = QueueEngine.orderedItems([b1, f1, b2, s1, f2, pausedFilm], queueOrder: order, typeFilter: .book)
        XCTAssertEqual(itemsOverload.map(\.element.id), [b1.id, b2.id])
        XCTAssertEqual(itemsOverload.map(\.rank), [1, 3])
    }

    func testInsertAtTopNextAndBottomHandlesEmptySingleAndExistingDuplicates() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        // Empty queue: all placements yield [a]
        XCTAssertEqual(QueueEngine.insert(a, into: [], at: .top), [a])
        XCTAssertEqual(QueueEngine.insert(a, into: [], at: .next), [a])
        XCTAssertEqual(QueueEngine.insert(a, into: [], at: .bottom), [a])

        // Non-empty queue [a, b, c]
        XCTAssertEqual(QueueEngine.insert(d, into: [a, b, c], at: .top), [d, a, b, c])
        XCTAssertEqual(QueueEngine.insert(d, into: [a, b, c], at: .next), [a, d, b, c])
        XCTAssertEqual(QueueEngine.insert(d, into: [a, b, c], at: .bottom), [a, b, c, d])

        // Single-element queue [a] + .next -> [a, d]
        XCTAssertEqual(QueueEngine.insert(d, into: [a], at: .next), [a, d])

        // Existing element moved without duplication
        XCTAssertEqual(QueueEngine.insert(c, into: [a, b, c], at: .top), [c, a, b])
        XCTAssertEqual(QueueEngine.insert(c, into: [a, b, c], at: .next), [a, c, b])
        XCTAssertEqual(QueueEngine.insert(a, into: [a, b, c], at: .bottom), [b, c, a])
    }

    func testMoveUnfilteredReordersGlobalList() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()
        let order = [a, b, c, d]

        // Move item at index 2 (c) to top (0) -> [c, a, b, d]
        XCTAssertEqual(
            QueueEngine.move(fromOffsets: IndexSet(integer: 2), toOffset: 0, in: order, visibleIDs: order),
            [c, a, b, d]
        )

        // Move item at index 0 (a) past index 2 (toOffset 3) -> [b, c, a, d]
        XCTAssertEqual(
            QueueEngine.move(fromOffsets: IndexSet(integer: 0), toOffset: 3, in: order, visibleIDs: order),
            [b, c, a, d]
        )

        // No-op move (moving index 1 to offset 1 or 2) -> unchanged
        XCTAssertEqual(
            QueueEngine.move(fromOffsets: IndexSet(integer: 1), toOffset: 2, in: order, visibleIDs: order),
            order
        )
    }

    func testMoveFilteredPreservesHiddenItemsPositionsAndOrder() {
        let b1 = UUID()
        let f1 = UUID()
        let b2 = UUID()
        let f2 = UUID()
        let s1 = UUID()
        let f3 = UUID()

        let order = [b1, f1, b2, f2, s1, f3]
        let visibleFilms = [f1, f2, f3]

        // Move f3 (visible offset 2) to top of films (toOffset 0)
        // Expected: b1, b2, s1 stay at indices 0, 2, 4; films at 1, 3, 5 become f3, f1, f2
        let movedUp = QueueEngine.move(
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0,
            in: order,
            visibleIDs: visibleFilms
        )
        XCTAssertEqual(movedUp, [b1, f3, b2, f1, s1, f2])

        // Move f1 (visible offset 0) to bottom of films (toOffset 3)
        let movedDown = QueueEngine.move(
            fromOffsets: IndexSet(integer: 0),
            toOffset: 3,
            in: order,
            visibleIDs: visibleFilms
        )
        XCTAssertEqual(movedDown, [b1, f2, b2, f3, s1, f1])

        // Multi-selection move and out-of-bounds/empty offsets
        let multiMoved = QueueEngine.move(
            fromOffsets: IndexSet([0, 2]),
            toOffset: 2,
            in: order,
            visibleIDs: visibleFilms
        )
        // visibleFilms [f1, f2, f3] moving indices [0, 2] to offset 2 -> remaining [f2], removedBefore 1, insert at 1 -> [f2, f1, f3]
        XCTAssertEqual(multiMoved, [b1, f2, b2, f1, s1, f3])
        XCTAssertEqual(QueueEngine.move(fromOffsets: IndexSet(), toOffset: 0, in: order, visibleIDs: visibleFilms), order)
    }

    func testQueueAgainAndSubsequentStartAttemptLifecycleWithQueueEngine() throws {
        let book1 = makeItem(type: .book, title: "Dune", added: day1)
        let book2 = makeItem(type: .book, title: "Foundation", added: day2)
        var finishedBook = makeItem(
            type: .book,
            title: "Solaris",
            added: day1,
            attempts: [Attempt(start: .day(day1), end: .day(day2), outcome: .finished, format: .paper)]
        )
        var droppedFilm = makeItem(
            type: .film,
            title: "Tenet",
            added: day1,
            attempts: [Attempt(start: .day(day1), end: .day(day2), outcome: .dropped)]
        )

        var order = QueueEngine.reconcile(items: [book1, book2, finishedBook, droppedFilm], queueOrder: [])
        XCTAssertEqual(order, [book1.id, book2.id])

        // Queue finishedBook at .next -> [book1, finishedBook, book2]
        try finishedBook.queueAgain()
        order = QueueEngine.insert(finishedBook.id, into: order, at: .next)
        XCTAssertEqual(
            QueueEngine.orderedItems([book1, book2, finishedBook, droppedFilm], queueOrder: order).map(\.element.id),
            [book1.id, finishedBook.id, book2.id]
        )

        // Queue droppedFilm at .top -> [droppedFilm, book1, finishedBook, book2]
        try droppedFilm.queueAgain()
        order = QueueEngine.insert(droppedFilm.id, into: order, at: .top)
        XCTAssertEqual(
            QueueEngine.orderedItems([book1, book2, finishedBook, droppedFilm], queueOrder: order).map(\.element.id),
            [droppedFilm.id, book1.id, finishedBook.id, book2.id]
        )

        // Start a new attempt on finishedBook -> clears queued and drops out of reconciled queue
        try finishedBook.startAttempt(on: day3, format: .audiobook)
        let afterStart = QueueEngine.reconcile(items: [book1, book2, finishedBook, droppedFilm], queueOrder: order)
        XCTAssertEqual(afterStart, [droppedFilm.id, book1.id, book2.id])
        XCTAssertEqual(finishedBook.attempts.count, 2)
        XCTAssertEqual(finishedBook.status, .inProgress)
    }
}
