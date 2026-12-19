import XCTest
@testable import CairnModel

final class FrontmatterCodecTests: XCTestCase {
    func testMinimalItemRoundTrip() throws {
        let id = UUID(uuidString: "7F3C1234-5678-49AB-CDEF-0123456789AB")!
        let item = Item(
            id: id,
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            added: CalendarDate(year: 2026, month: 11, day: 24)
        )
        let doc = ItemDocument(item: item, body: "")
        let encoded = FrontmatterCodec.encode(doc)

        XCTAssertTrue(encoded.contains("id: 7f3c1234-5678-49ab-cdef-0123456789ab"))
        XCTAssertTrue(encoded.contains("type: book"))
        XCTAssertTrue(encoded.contains("title: Dune"))
        XCTAssertTrue(encoded.contains("creator: Frank Herbert"))
        XCTAssertTrue(encoded.contains("year: 1965"))
        XCTAssertTrue(encoded.contains("added: 2026-11-24"))
        XCTAssertFalse(encoded.contains("refreshed:"))
        XCTAssertFalse(encoded.contains("queued:"))

        let decoded = try FrontmatterCodec.decode(encoded)
        XCTAssertEqual(decoded, doc)
    }

    func testMinimalItemWithoutOptionalCreatorAndYear() throws {
        let id = UUID()
        let item = Item(
            id: id,
            type: .course,
            title: "CS50: Introduction to Computer Science",
            added: CalendarDate(year: 2026, month: 11, day: 24)
        )
        let encoded = FrontmatterCodec.encode(ItemDocument(item: item, body: ""))
        XCTAssertFalse(encoded.contains("creator:"))
        XCTAssertFalse(encoded.contains("year:"))

        let decoded = try FrontmatterCodec.decode(encoded)
        XCTAssertEqual(decoded.item, item)
    }

    func testFullSpecItemRoundTrip() throws {
        let id = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let item = Item(
            id: id,
            type: .series,
            title: "Andor: Season 1 & 2",
            creator: "Tony Gilroy",
            year: 2022,
            length: ItemLength(value: 24, unit: .episodes),
            ids: ["imdb": "tt9253284", "tmdb": "83867"],
            boundedRun: true,
            refreshed: CalendarDate(year: 2026, month: 11, day: 24),
            added: CalendarDate(year: 2026, month: 10, day: 1),
            reasonAdded: "Recommended by friend: \"must watch\"",
            tags: ["sci-fi", "thriller"],
            link: URL(string: "https://www.themoviedb.org/tv/83867#details"),
            queued: true,
            deadline: Deadline(date: CalendarDate(year: 2027, month: 2, day: 15), note: "before finale"),
            rating: Rating(value: 9, scale: 10, origin: .imdb),
            attempts: [
                Attempt(
                    start: .unknown,
                    end: .month(year: 2023, month: 4),
                    outcome: .finished,
                    origin: .imdb
                ),
                Attempt(
                    start: .day(CalendarDate(year: 2026, month: 11, day: 20)),
                    paused: true,
                    format: .paper,
                    progress: .seasonEpisode(season: 2, episode: 5),
                    seasons: [
                        SeasonFinish(season: 1, end: .day(CalendarDate(year: 2026, month: 11, day: 22)))
                    ],
                    origin: .cairn
                ),
            ]
        )
        let body = "\nMy review & notes.\n\n---\n\nSecond section.\n"
        let doc = ItemDocument(item: item, body: body)

        let encoded = FrontmatterCodec.encode(doc)
        let decoded = try FrontmatterCodec.decode(encoded)

        XCTAssertEqual(decoded.item, item)
        XCTAssertEqual(decoded.body, body)
    }

    func testPreservesUnknownFrontmatterKeysIncludingMultilineEntriesAndExactBody() throws {
        let raw = """
        ---
        id: 7f3c1234-5678-49ab-cdef-0123456789ab
        type: book
        title: 'Dune: Special Edition' # inline comment
        added: 2026-11-24
        custom_scalar: keep me
        custom_nested:
          first: 1
          second:
            - alpha
            - beta
        custom_block_scalar: |
          Line one

          Line three after blank line
        tags:
          - sci-fi
          - classic
        ---

        Leading blank line, exact spacing.

        ---
        A horizontal rule in the body!
        No trailing newline
        """

        var decoded = try FrontmatterCodec.decode(raw)
        XCTAssertEqual(decoded.item.title, "Dune: Special Edition")
        XCTAssertEqual(decoded.item.tags, ["sci-fi", "classic"])
        XCTAssertEqual(
            decoded.body,
            """

            Leading blank line, exact spacing.

            ---
            A horizontal rule in the body!
            No trailing newline
            """
        )

        // Mutate known field and re-encode
        decoded.item.creator = "Frank Herbert"
        let reencoded = FrontmatterCodec.encode(decoded)

        XCTAssertTrue(reencoded.contains("custom_scalar: keep me"))
        XCTAssertTrue(reencoded.contains("custom_nested:\n  first: 1\n  second:\n    - alpha\n    - beta"))
        XCTAssertTrue(reencoded.contains("custom_block_scalar: |\n  Line one\n\n  Line three after blank line"))

        let redecoded = try FrontmatterCodec.decode(reencoded)
        XCTAssertEqual(redecoded.item.creator, "Frank Herbert")
        XCTAssertEqual(redecoded.item.extraFrontmatter, decoded.item.extraFrontmatter)
        XCTAssertEqual(redecoded.body, decoded.body)
    }

    func testDecodesHandEditedBlockAttemptsAndBlockMaps() throws {
        let raw = """
        ---
        id: 7f3c1234-5678-49ab-cdef-0123456789ab
        type: book
        title: The Dispossessed
        creator: Ursula K. Le Guin
        year: 1974
        added: 2026-11-24
        length:
          pages: 387
        deadline:
          date: 2027-01-10
          note: winter reading
        attempts:
          - start: 2026-11-20
            start_precision: day
            format: audiobook
            progress:
              minutes: 140
            origin: cairn
        ---
        Notes here.
        """

        let decoded = try FrontmatterCodec.decode(raw)
        XCTAssertEqual(decoded.item.length, ItemLength(value: 387, unit: .pages))
        XCTAssertEqual(decoded.item.deadline, Deadline(date: CalendarDate(year: 2027, month: 1, day: 10), note: "winter reading"))
        XCTAssertEqual(decoded.item.attempts.count, 1)
        XCTAssertEqual(decoded.item.attempts[0].start, .day(CalendarDate(year: 2026, month: 11, day: 20)))
        XCTAssertEqual(decoded.item.attempts[0].format, .audiobook)
        XCTAssertEqual(decoded.item.attempts[0].progress, .minutes(140))
        XCTAssertEqual(decoded.item.status, .inProgress)
        XCTAssertEqual(decoded.body, "Notes here.")
    }

    func testInvalidFrontmatterThrowsExpectedErrors() {
        XCTAssertThrowsError(try FrontmatterCodec.decode("no frontmatter")) { error in
            XCTAssertEqual(error as? FrontmatterError, .missingFrontmatter)
        }
        XCTAssertThrowsError(try FrontmatterCodec.decode("---\nid: 7f3c1234-5678-49ab-cdef-0123456789ab\n")) { error in
            XCTAssertEqual(error as? FrontmatterError, .unterminatedFrontmatter)
        }
        XCTAssertThrowsError(try FrontmatterCodec.decode("---\ntype: book\ntitle: Dune\nadded: 2026-11-24\n---\n")) { error in
            XCTAssertEqual(error as? FrontmatterError, .missingField("id"))
        }
        XCTAssertThrowsError(try FrontmatterCodec.decode("---\nid: 7f3c1234-5678-49ab-cdef-0123456789ab\ntype: magazine\ntitle: X\nadded: 2026-11-24\n---\n")) { error in
            XCTAssertEqual(error as? FrontmatterError, .invalidValue(field: "type", value: "magazine"))
        }
    }

    func testEpisodeEntriesAndSeasonCountsRoundTrip() throws {
        let item = Item(
            id: UUID(uuidString: "7f3c1234-5678-49ab-cdef-0123456789ab")!,
            type: .series,
            title: "Severance",
            boundedRun: true,
            seasonEpisodeCounts: [1: 9, 2: 10],
            added: CalendarDate(year: 2026, month: 12, day: 1),
            attempts: [
                Attempt(
                    start: .day(CalendarDate(year: 2026, month: 12, day: 1)),
                    progress: .seasonEpisode(season: 1, episode: 3),
                    episodes: [
                        EpisodeEntry(season: 1, episode: 2, date: CalendarDate(year: 2026, month: 12, day: 17)),
                        EpisodeEntry(season: 1, episode: 3, date: CalendarDate(year: 2026, month: 12, day: 18)),
                    ],
                    deletedEpisodes: [
                        EpisodeEntry(season: 1, episode: 4, date: CalendarDate(year: 2026, month: 12, day: 18)),
                    ]
                ),
            ]
        )
        let encoded = FrontmatterCodec.encode(ItemDocument(item: item))
        XCTAssertTrue(encoded.contains("season_episodes: {1: 9, 2: 10}"), encoded)
        XCTAssertTrue(encoded.contains("episodes: [{season: 1, episode: 2, date: 2026-12-17}, {season: 1, episode: 3, date: 2026-12-18}]"), encoded)
        XCTAssertEqual(try FrontmatterCodec.decode(encoded).item, item)
    }

    func testItemsWithoutEpisodeEntriesOrSeasonCountsStillLoad() throws {
        let raw = """
        ---
        id: 7f3c1234-5678-49ab-cdef-0123456789ab
        type: series
        title: Severance
        added: 2026-12-01
        attempts:
          - {start: 2026-12-01, start_precision: day, progress: {season: 1, episode: 3}, origin: cairn}
        ---
        """
        let item = try FrontmatterCodec.decode(raw).item
        XCTAssertEqual(item.seasonEpisodeCounts, [:])
        XCTAssertEqual(item.attempts[0].episodes, [])
        XCTAssertEqual(item.attempts[0].progress, .seasonEpisode(season: 1, episode: 3))
    }
}
