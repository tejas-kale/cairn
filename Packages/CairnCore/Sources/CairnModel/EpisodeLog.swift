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

    /// The entry at the open attempt's position, for "Watched up to S1 E3, 18 Dec"; nil when no entry matches it.
    public var watchedUpTo: EpisodeEntry? {
        guard case let .seasonEpisode(season, episode)? = openAttempt?.progress else { return nil }
        return openAttempt?.episodes.first { $0.season == season && $0.episode == episode }
    }

    /// Whether `season`/`episode` is the last episode of the final season, as far as the stored counts know.
    public func isFinalEpisode(season: Int, episode: Int) -> Bool {
        guard let finalSeason = seasonEpisodeCounts.keys.max(), season == finalSeason,
              let count = seasonEpisodeCounts[finalSeason] else {
            return false
        }
        return episode >= count
    }

    /// Logs a finished episode dated `date` on the open attempt, starting one first if the series is queued.
    /// The position moves only forward. The season's last episode records its season finish; the final
    /// episode of a bounded run is reported so the caller can ask before finishing.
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

        var result = EpisodeLogResult()
        if openAttemptIndex == nil, status == .queued {
            try startAttempt(on: date)
            result.startedAttempt = true
        }
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }

        let entry = EpisodeEntry(season: season, episode: episode, date: date)
        attempts[idx].episodes.removeAll { $0.season == season && $0.episode == episode }
        attempts[idx].episodes.append(entry)
        attempts[idx].episodes.sort { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return rhs.isAfter(season: lhs.season, episode: lhs.episode)
        }

        if case let .seasonEpisode(currentSeason, currentEpisode)? = attempts[idx].progress,
           !entry.isAfter(season: currentSeason, episode: currentEpisode) {
            // An earlier episode: the position stays where it is.
        } else {
            attempts[idx].progress = .seasonEpisode(season: season, episode: episode)
        }
        attempts[idx].progressLogged = loggedAt

        if let count = seasonEpisodeCounts[season], episode >= count,
           !attempts[idx].seasons.contains(where: { $0.season == season }) {
            try addSeasonFinish(season: season, on: .day(date))
            result.finishedSeason = season
        }
        result.offersSeriesFinish = boundedRun == true && isFinalEpisode(season: season, episode: episode)
        return result
    }

    /// Deletes one entry from the latest attempt. The position becomes the highest remaining entry,
    /// or stays as it is when none are left.
    public mutating func deleteEpisodeEntry(_ entry: EpisodeEntry) throws {
        guard let idx = attempts.indices.last else {
            throw AttemptError.noOpenAttempt
        }
        attempts[idx].episodes.removeAll { $0 == entry }
        let highest = attempts[idx].episodes.max { lhs, rhs in
            rhs.isAfter(season: lhs.season, episode: lhs.episode)
        }
        if let highest {
            attempts[idx].progress = .seasonEpisode(season: highest.season, episode: highest.episode)
        }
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
    /// Day and short month in the user's locale, such as "18 Dec".
    public var shortDisplay: String {
        guard let date = date() else { return isoString }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
