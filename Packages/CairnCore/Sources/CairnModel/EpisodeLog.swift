import Foundation

/// One finished episode of a series, logged on an attempt with the day it was watched (GLOSSARY.md: Episode entry).
public struct EpisodeEntry: Hashable, Codable, Sendable {
    public var season: Int
    public var episode: Int
    public var date: CalendarDate

    public init(season: Int, episode: Int, date: CalendarDate) {
        self.season = season
        self.episode = episode
        self.date = date
    }

    /// Whether this entry is further into the series than `season`/`episode`, comparing season first.
    func isAfter(season otherSeason: Int, episode otherEpisode: Int) -> Bool {
        (season, episode) > (otherSeason, otherEpisode)
    }
}

/// What logging an episode did beyond adding its entry.
public struct EpisodeLogResult: Equatable, Sendable {
    /// The item was queued and logging started its attempt on the entry's date.
    public var startedAttempt: Bool
    /// The season whose last episode this was, when the season finish was recorded by this log.
    public var finishedSeason: Int?
    /// The final episode of a bounded run: ask "Finish the series?" before finishing the attempt.
    public var offersSeriesFinish: Bool

    public init(startedAttempt: Bool = false, finishedSeason: Int? = nil, offersSeriesFinish: Bool = false) {
        self.startedAttempt = startedAttempt
        self.finishedSeason = finishedSeason
        self.offersSeriesFinish = offersSeriesFinish
    }
}

extension Item {
    /// Whether an episode can be logged now: a series with an open attempt, or a queued one that logging starts.
    public var canLogEpisode: Bool {
        type == .series && (openAttemptIndex != nil || status == .queued)
    }

    /// The latest attempt's episode entries, newest first (spec §3, issue #63).
    public var currentEpisodeEntries: [EpisodeEntry] {
        (attempts.last?.episodes ?? []).sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.isAfter(season: rhs.season, episode: rhs.episode)
        }
    }

    /// The latest entry at the open attempt's position, for "Watched up to S1 E3, 18 Dec"; nil when none matches.
    public var watchedUpTo: EpisodeEntry? {
        guard case let .seasonEpisode(season, episode)? = openAttempt?.progress else { return nil }
        return openAttempt?.episodes
            .filter { $0.season == season && $0.episode == episode }
            .max { $0.date < $1.date }
    }

    /// The episode after the open attempt's position: the next season's first once a season's known count
    /// is reached, and S1 E1 before anything is logged. Used by +1 and the Mac Log Progress popover.
    public func nextEpisode() -> (season: Int, episode: Int) {
        guard case let .seasonEpisode(season, episode)? = openAttempt?.progress else { return (1, 1) }
        if let count = seasonEpisodeCounts[season], episode >= count, seasonEpisodeCounts[season + 1] != nil {
            return (season + 1, 1)
        }
        let (next, overflow) = episode.addingReportingOverflow(1)
        return (season, overflow ? episode : next)
    }

    /// Whether `season`/`episode` is the last episode of the final season, as far as the stored counts know.
    public func isFinalEpisode(season: Int, episode: Int) -> Bool {
        guard let finalSeason = seasonEpisodeCounts.keys.max(), season == finalSeason else { return false }
        return seasonEpisodeCounts[finalSeason] == episode
    }

    /// Logs a finished episode dated `date` on the open attempt, starting one first if the series is queued.
    /// The position moves only forward. The season's last episode records its season finish; the final
    /// episode of a bounded run is reported so the caller can ask before finishing. Logging an episode
    /// again (a rewatch) adds a second entry; a mistaken entry is deleted and logged again.
    @discardableResult
    public mutating func logEpisode(
        season: Int,
        episode: Int,
        on date: CalendarDate,
        at loggedAt: Date = Date()
    ) throws -> EpisodeLogResult {
        guard type == .series else {
            throw AttemptError.unsupportedProgressUnit(type)
        }
        guard season >= 1 else { throw AttemptError.invalidSeasonNumber }
        guard episode >= 1 else { throw AttemptError.invalidEpisodeNumber }
        if let count = seasonEpisodeCounts[season], episode > count {
            throw AttemptError.episodeBeyondSeason(season: season, count: count)
        }

        var result = EpisodeLogResult()
        if openAttemptIndex == nil, status == .queued {
            try startAttempt(on: date)
            result.startedAttempt = true
        }
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }

        let entry = EpisodeEntry(season: season, episode: episode, date: date)
        if !attempts[idx].episodes.contains(entry) {
            attempts[idx].episodes.append(entry)
            attempts[idx].episodes.sort(by: EpisodeEntry.fileOrder)
        }
        // Logging it again undoes an earlier deletion of the same entry on another device.
        attempts[idx].deletedEpisodes.removeAll { $0 == entry }

        if case let .seasonEpisode(currentSeason, currentEpisode)? = attempts[idx].progress,
           !entry.isAfter(season: currentSeason, episode: currentEpisode) {
            // An earlier episode: the position stays where it is.
        } else {
            attempts[idx].progress = .seasonEpisode(season: season, episode: episode)
        }
        attempts[idx].progressLogged = loggedAt

        if seasonEpisodeCounts[season] == episode,
           !attempts[idx].seasons.contains(where: { $0.season == season }) {
            try addSeasonFinish(season: season, on: .day(date))
            result.finishedSeason = season
        }
        result.offersSeriesFinish = boundedRun == true && isFinalEpisode(season: season, episode: episode)
        return result
    }

    /// Deletes one entry from the latest attempt. The position becomes the highest remaining entry,
    /// or stays as it is when none are left. Deleting the season finale's entry also removes the season
    /// finish it recorded (same day), so logging it again records the finish on the new date.
    public mutating func deleteEpisodeEntry(_ entry: EpisodeEntry) throws {
        guard let idx = attempts.indices.last else {
            throw AttemptError.noOpenAttempt
        }
        guard let position = attempts[idx].episodes.firstIndex(of: entry) else { return }
        attempts[idx].episodes.remove(at: position)
        if !attempts[idx].deletedEpisodes.contains(entry) {
            attempts[idx].deletedEpisodes.append(entry)
            attempts[idx].deletedEpisodes.sort(by: EpisodeEntry.fileOrder)
        }

        if seasonEpisodeCounts[entry.season] == entry.episode {
            attempts[idx].seasons.removeAll { $0.season == entry.season && $0.end == .day(entry.date) }
        }

        let highest = attempts[idx].episodes.max { lhs, rhs in
            rhs.isAfter(season: lhs.season, episode: lhs.episode)
        }
        if let highest {
            attempts[idx].progress = .seasonEpisode(season: highest.season, episode: highest.episode)
        }
    }
}

extension EpisodeEntry {
    /// The order entries are written in: by date, then season and episode.
    public static func fileOrder(_ lhs: EpisodeEntry, _ rhs: EpisodeEntry) -> Bool {
        (lhs.date, lhs.season, lhs.episode) < (rhs.date, rhs.season, rhs.episode)
    }
}

/// A pending "Finish the series?" question after the final episode of a bounded run was logged.
public struct SeriesFinishOffer: Identifiable, Hashable, Sendable {
    public var itemID: UUID
    public var title: String
    /// The final episode's date, used as the attempt's end when the user confirms.
    public var date: CalendarDate

    public var id: UUID { itemID }

    public init(itemID: UUID, title: String, date: CalendarDate) {
        self.itemID = itemID
        self.title = title
        self.date = date
    }
}

extension CalendarDate {
    /// Include the year for dates outside the current year.
    public var shortDisplay: String {
        shortDisplay(relativeTo: .today())
    }

    public func shortDisplay(relativeTo today: CalendarDate) -> String {
        guard let date = date() else { return isoString }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return date.formatted(year == today.year ? style : style.year())
    }
}
