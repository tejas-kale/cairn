import Foundation

public enum FrontmatterError: Error, Equatable {
    case missingFrontmatter
    case unterminatedFrontmatter
    case missingField(String)
    case invalidValue(field: String, value: String)
}

/// Reads and writes item Markdown files (YAML front matter + exact Markdown body).
/// Preserves unknown front-matter keys (including multi-line YAML entries) and the exact Markdown body.
public enum FrontmatterCodec {
    private static let knownKeys: Set<String> = [
        "id", "type", "title", "creator", "year", "length", "ids", "bounded_run", "season_episodes",
        "refreshed", "added", "reason_added", "tags", "summary", "genres", "link", "queued",
        "deadline", "rating", "attempts",
    ]

    // MARK: - Encode

    public static func encode(_ doc: ItemDocument) -> String {
        let i = doc.item
        var lines = ["---"]
        lines.append("id: \(i.id.uuidString.lowercased())")
        lines.append("type: \(i.type.rawValue)")
        lines.append("title: \(YAMLSubset.formatScalar(i.title))")
        if let creator = i.creator, !creator.isEmpty {
            lines.append("creator: \(YAMLSubset.formatScalar(creator))")
        }
        if let year = i.year {
            lines.append("year: \(year)")
        }
        if let length = i.length {
            lines.append("length: {\(length.unit.rawValue): \(length.value)}")
        }
        if !i.ids.isEmpty {
            let pairs = i.ids.keys.sorted().map { key in
                "\(YAMLSubset.formatScalar(key)): \(YAMLSubset.formatScalar(i.ids[key] ?? "", quoteNumericStrings: true))"
            }
            lines.append("ids: {\(pairs.joined(separator: ", "))}")
        }
        if let bounded = i.boundedRun {
            lines.append("bounded_run: \(bounded ? "true" : "false")")
        }
        if !i.seasonEpisodeCounts.isEmpty {
            let pairs = i.seasonEpisodeCounts.keys.sorted().map { "\($0): \(i.seasonEpisodeCounts[$0] ?? 0)" }
            lines.append("season_episodes: {\(pairs.joined(separator: ", "))}")
        }
        if let refreshed = i.refreshed {
            lines.append("refreshed: \(refreshed.isoString)")
        }
        lines.append("added: \(i.added.isoString)")
        if let reason = i.reasonAdded, !reason.isEmpty {
            lines.append("reason_added: \(YAMLSubset.formatScalar(reason))")
        }
        if !i.tags.isEmpty {
            let formatted = i.tags.map { YAMLSubset.formatScalar($0) }.joined(separator: ", ")
            lines.append("tags: [\(formatted)]")
        }
        if let summary = i.summary, !summary.isEmpty {
            lines.append("summary: \(YAMLSubset.formatScalar(summary))")
        }
        if !i.genres.isEmpty {
            lines.append("genres: [\(i.genres.map(formatGenre).joined(separator: ", "))]")
        }
        if let link = i.link {
            lines.append("link: \(YAMLSubset.formatScalar(link.absoluteString))")
        }
        if i.queued {
            lines.append("queued: true")
        }
        if let deadline = i.deadline {
            var parts = ["date: \(deadline.date.isoString)"]
            if let note = deadline.note, !note.isEmpty {
                parts.append("note: \(YAMLSubset.formatScalar(note))")
            }
            lines.append("deadline: {\(parts.joined(separator: ", "))}")
        }
        if let rating = i.rating {
            lines.append("rating: {value: \(rating.value), scale: \(rating.scale), origin: \(rating.origin.rawValue)}")
        }
        if !i.attempts.isEmpty {
            lines.append("attempts:")
            for attempt in i.attempts {
                lines.append("  - \(encodeAttempt(attempt))")
            }
        }
        lines.append(contentsOf: i.extraFrontmatter)
        lines.append("---")
        return lines.joined(separator: "\n") + "\n" + doc.body
    }

    /// An unquoted apostrophe inside a flow list reads as an opening quote, so "Children's" is always quoted.
    private static func formatGenre(_ genre: String) -> String {
        genre.contains("'") ? YAMLSubset.quote(genre) : YAMLSubset.formatScalar(genre)
    }

    private static func encodeAttempt(_ a: Attempt) -> String {
        var parts: [String] = []
        parts.append("start: \(a.start.rawString ?? "null")")
        parts.append("start_precision: \(a.start.precision.rawValue)")
        if let end = a.end {
            parts.append("end: \(end.rawString ?? "null")")
            parts.append("end_precision: \(end.precision.rawValue)")
        }
        if let outcome = a.outcome {
            parts.append("outcome: \(outcome.rawValue)")
        }
        if a.paused {
            parts.append("paused: true")
        }
        if let format = a.format {
            parts.append("format: \(YAMLSubset.formatScalar(format.rawValue))")
        }
        if let progress = a.progress {
            parts.append("progress: \(encodeProgress(progress))")
        }
        if let logged = a.progressLogged {
            parts.append("progress_logged: \(YAMLSubset.quote(progressLoggedFormatter.string(from: logged)))")
        }
        if !a.seasons.isEmpty {
            let encodedSeasons = a.seasons.map { s in
                "{season: \(s.season), end: \(s.end.rawString ?? "null"), end_precision: \(s.end.precision.rawValue)}"
            }.joined(separator: ", ")
            parts.append("seasons: [\(encodedSeasons)]")
        }
        if !a.episodes.isEmpty {
            let encodedEpisodes = a.episodes.map { e in
                "{season: \(e.season), episode: \(e.episode), date: \(e.date.isoString)}"
            }.joined(separator: ", ")
            parts.append("episodes: [\(encodedEpisodes)]")
        }
        if !a.deletedEpisodes.isEmpty {
            let encodedDeleted = a.deletedEpisodes.map { e in
                "{season: \(e.season), episode: \(e.episode), date: \(e.date.isoString)}"
            }.joined(separator: ", ")
            parts.append("deleted_episodes: [\(encodedDeleted)]")
        }
        parts.append("origin: \(a.origin.rawValue)")
        return "{\(parts.joined(separator: ", "))}"
    }

    private static func encodeProgress(_ p: AttemptProgress) -> String {
        switch p {
        case .page(let v): "{page: \(v)}"
        case .percent(let v): "{percent: \(formatNumber(v))}"
        case .minutes(let v): "{minutes: \(v)}"
        case let .seasonEpisode(season, episode): "{season: \(season), episode: \(episode)}"
        case .episodes(let v): "{episodes: \(v)}"
        case .lessons(let v): "{lessons: \(v)}"
        }
    }

    private static func formatNumber(_ d: Double) -> String {
        d == d.rounded() ? String(Int(d)) : String(format: "%.4g", d)
    }

    // MARK: - Decode

    public static func decode(_ text: String) throws -> ItemDocument {
        let (fmLines, body) = try splitFrontmatterAndBody(text)
        let entries = YAMLSubset.splitTopLevelEntries(fmLines)

        var parsed: [String: YAMLSubset.Node] = [:]
        var extras: [String] = []
        for entry in entries {
            if knownKeys.contains(entry.key) {
                parsed[entry.key] = try YAMLSubset.parseEntry(entry)
            } else {
                extras.append(contentsOf: entry.rawLines)
            }
        }

        func scalar(_ k: String) -> String? { parsed[k]?.stringValue }
        func requiredScalar(_ k: String) throws -> String {
            guard let s = scalar(k), !s.isEmpty else { throw FrontmatterError.missingField(k) }
            return s
        }

        let idRaw = try requiredScalar("id")
        guard let id = UUID(uuidString: idRaw) else {
            throw FrontmatterError.invalidValue(field: "id", value: idRaw)
        }

        let typeRaw = try requiredScalar("type")
        guard let type = ItemType(rawValue: typeRaw) else {
            throw FrontmatterError.invalidValue(field: "type", value: typeRaw)
        }

        let title = try requiredScalar("title")
        let creator = scalar("creator").flatMap { $0.isEmpty ? nil : $0 }

        var year: Int?
        if let yearNode = parsed["year"], yearNode != .null {
            guard let raw = yearNode.stringValue, let y = Int(raw) else {
                throw FrontmatterError.invalidValue(field: "year", value: yearNode.stringValue ?? "")
            }
            year = y
        }

        let addedRaw = try requiredScalar("added")
        guard let added = CalendarDate(isoString: addedRaw) else {
            throw FrontmatterError.invalidValue(field: "added", value: addedRaw)
        }

        var refreshed: CalendarDate?
        if let refNode = parsed["refreshed"], refNode != .null {
            guard let raw = refNode.stringValue, let d = CalendarDate(isoString: raw) else {
                throw FrontmatterError.invalidValue(field: "refreshed", value: refNode.stringValue ?? "")
            }
            refreshed = d
        }

        let length = try decodeLength(parsed["length"])
        let ids = try decodeIDs(parsed["ids"])
        let boundedRun = try decodeBool(parsed["bounded_run"], field: "bounded_run")
        let seasonEpisodeCounts = try decodeSeasonEpisodeCounts(parsed["season_episodes"])
        let reasonAdded = scalar("reason_added").flatMap { $0.isEmpty ? nil : $0 }
        let tags = try decodeStringList(parsed["tags"], field: "tags")
        let summary = scalar("summary").flatMap { $0.isEmpty ? nil : $0 }
        let genres = try decodeGenres(parsed["genres"])
        let link: URL? = scalar("link").flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let queued = try decodeBool(parsed["queued"], field: "queued") ?? false
        let deadline = try decodeDeadline(parsed["deadline"])
        let rating = try decodeRating(parsed["rating"])
        let attempts = try decodeAttempts(parsed["attempts"])

        let item = Item(
            id: id,
            type: type,
            title: title,
            creator: creator,
            year: year,
            length: length,
            ids: ids,
            boundedRun: boundedRun,
            seasonEpisodeCounts: seasonEpisodeCounts,
            refreshed: refreshed,
            added: added,
            reasonAdded: reasonAdded,
            tags: tags,
            summary: summary,
            genres: genres,
            link: link,
            queued: queued,
            deadline: deadline,
            rating: rating,
            attempts: attempts,
            extraFrontmatter: extras
        )
        return ItemDocument(item: item, body: body)
    }

    // MARK: - Boundary Splitting

    private static func splitFrontmatterAndBody(_ text: String) throws -> ([String], String) {
        // Handle leading opening delimiter (`---` + \n or \r\n) while keeping body untouched
        let openingPrefix: String
        if text.hasPrefix("---\r\n") {
            openingPrefix = "---\r\n"
        } else if text.hasPrefix("---\n") {
            openingPrefix = "---\n"
        } else {
            throw FrontmatterError.missingFrontmatter
        }

        var cursor = text.index(text.startIndex, offsetBy: openingPrefix.count)
        var fmLines: [String] = []

        while cursor < text.endIndex {
            let lineEnd = text[cursor...].firstIndex(of: "\n") ?? text.endIndex
            var line = String(text[cursor..<lineEnd])
            if line.hasSuffix("\r") { line.removeLast() }

            if line == "---" {
                let bodyStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
                let body = String(text[bodyStart...])
                return (fmLines, body)
            }

            fmLines.append(line)
            if lineEnd < text.endIndex {
                cursor = text.index(after: lineEnd)
            } else {
                break
            }
        }
        throw FrontmatterError.unterminatedFrontmatter
    }

    // MARK: - Field Decoders

    private static func decodeBool(_ node: YAMLSubset.Node?, field: String) throws -> Bool? {
        guard let node, node != .null else { return nil }
        guard let raw = node.stringValue?.lowercased() else {
            throw FrontmatterError.invalidValue(field: field, value: "")
        }
        switch raw {
        case "true", "yes": return true
        case "false", "no": return false
        default: throw FrontmatterError.invalidValue(field: field, value: raw)
        }
    }

    private static func decodeLength(_ node: YAMLSubset.Node?) throws -> ItemLength? {
        guard let node, node != .null else { return nil }
        guard let entries = node.mapEntries, entries.count == 1,
              let unit = LengthUnit(rawValue: entries[0].0),
              let valStr = entries[0].1.stringValue,
              let val = Int(valStr) else {
            throw FrontmatterError.invalidValue(field: "length", value: "invalid")
        }
        return ItemLength(value: val, unit: unit)
    }

    private static func decodeSeasonEpisodeCounts(_ node: YAMLSubset.Node?) throws -> [Int: Int] {
        guard let node, node != .null else { return [:] }
        guard let entries = node.mapEntries else {
            throw FrontmatterError.invalidValue(field: "season_episodes", value: "expected map")
        }
        var out: [Int: Int] = [:]
        for (key, value) in entries {
            guard let season = Int(key), let count = value.stringValue.flatMap({ Int($0) }) else {
                throw FrontmatterError.invalidValue(field: "season_episodes", value: key)
            }
            out[season] = count
        }
        return out
    }

    private static func decodeIDs(_ node: YAMLSubset.Node?) throws -> [String: String] {
        guard let node, node != .null else { return [:] }
        guard let entries = node.mapEntries else {
            throw FrontmatterError.invalidValue(field: "ids", value: "expected map")
        }
        var out: [String: String] = [:]
        for (k, v) in entries {
            if let s = v.stringValue {
                out[k] = s
            }
        }
        return out
    }

    private static func decodeStringList(_ node: YAMLSubset.Node?, field: String) throws -> [String] {
        guard let node, node != .null else { return [] }
        guard let items = node.listItems else {
            throw FrontmatterError.invalidValue(field: field, value: "expected list")
        }
        return try items.map { item in
            guard let s = item.stringValue else {
                throw FrontmatterError.invalidValue(field: field, value: "expected string")
            }
            return s
        }
    }

    /// Accepts a single genre typed by hand (`genres: Drama`) as well as a list.
    private static func decodeGenres(_ node: YAMLSubset.Node?) throws -> [String] {
        if let single = node?.stringValue { return single.isEmpty ? [] : [single] }
        return try decodeStringList(node, field: "genres")
    }

    private static func decodeDeadline(_ node: YAMLSubset.Node?) throws -> Deadline? {
        guard let node, node != .null else { return nil }
        guard let dateStr = node["date"]?.stringValue,
              let date = CalendarDate(isoString: dateStr) else {
            throw FrontmatterError.invalidValue(field: "deadline", value: "invalid date")
        }
        let note = node["note"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        return Deadline(date: date, note: note)
    }

    private static func decodeRating(_ node: YAMLSubset.Node?) throws -> Rating? {
        guard let node, node != .null else { return nil }
        guard let valStr = node["value"]?.stringValue, let val = Int(valStr),
              let scaleStr = node["scale"]?.stringValue, let scale = Int(scaleStr),
              let originStr = node["origin"]?.stringValue, let origin = Origin(rawValue: originStr) else {
            throw FrontmatterError.invalidValue(field: "rating", value: "invalid rating")
        }
        return Rating(value: val, scale: scale, origin: origin)
    }

    private static func decodeAttempts(_ node: YAMLSubset.Node?) throws -> [Attempt] {
        guard let node, node != .null else { return [] }
        guard let list = node.listItems else {
            throw FrontmatterError.invalidValue(field: "attempts", value: "expected list")
        }
        return try list.map(decodeAttempt)
    }

    private static func decodeAttempt(_ node: YAMLSubset.Node) throws -> Attempt {
        guard node.mapEntries != nil else {
            throw FrontmatterError.invalidValue(field: "attempts", value: "expected map")
        }

        let startPrec = try decodePrecision(node["start_precision"], field: "start_precision")
        let startRaw = node["start"]?.stringValue
        guard let start = FuzzyDate.parse(value: startRaw, precision: startPrec) else {
            throw FrontmatterError.invalidValue(field: "start", value: startRaw ?? "")
        }

        var end: FuzzyDate?
        if node["end"] != nil || node["end_precision"] != nil {
            let endPrec = try decodePrecision(node["end_precision"], field: "end_precision")
            let endRaw = node["end"]?.stringValue
            guard let parsedEnd = FuzzyDate.parse(value: endRaw, precision: endPrec) else {
                throw FrontmatterError.invalidValue(field: "end", value: endRaw ?? "")
            }
            end = parsedEnd
        }

        var outcome: AttemptOutcome?
        if let oNode = node["outcome"], oNode != .null {
            guard let raw = oNode.stringValue, let o = AttemptOutcome(rawValue: raw) else {
                throw FrontmatterError.invalidValue(field: "outcome", value: oNode.stringValue ?? "")
            }
            outcome = o
        }

        let paused = try decodeBool(node["paused"], field: "paused") ?? false
        let format = node["format"]?.stringValue.flatMap { $0.isEmpty ? nil : AttemptFormat(rawValue: $0) }
        let progress = try decodeProgress(node["progress"])
        let progressLogged = decodeProgressLogged(node["progress_logged"])
        let seasons = try decodeSeasons(node["seasons"])
        let episodes = try decodeEpisodes(node["episodes"], field: "episodes")
        let deletedEpisodes = try decodeEpisodes(node["deleted_episodes"], field: "deleted_episodes")

        let origin: Origin
        if let origNode = node["origin"], origNode != .null {
            guard let raw = origNode.stringValue, let o = Origin(rawValue: raw) else {
                throw FrontmatterError.invalidValue(field: "origin", value: origNode.stringValue ?? "")
            }
            origin = o
        } else {
            origin = .cairn
        }

        return Attempt(
            start: start,
            end: end,
            outcome: outcome,
            paused: paused,
            format: format,
            progress: progress,
            progressLogged: progressLogged,
            seasons: seasons,
            episodes: episodes,
            deletedEpisodes: deletedEpisodes,
            origin: origin
        )
    }

    private static func decodePrecision(_ node: YAMLSubset.Node?, field: String) throws -> DatePrecision? {
        guard let node, node != .null else { return nil }
        guard let raw = node.stringValue, let prec = DatePrecision(rawValue: raw) else {
            throw FrontmatterError.invalidValue(field: field, value: node.stringValue ?? "")
        }
        return prec
    }

    /// `progress_logged` is an ISO 8601 UTC timestamp, such as `"2026-12-11T19:42:00Z"`.
    private static let progressLoggedFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// A hand-edited time that does not parse is dropped rather than failing the item: it only gates behind alerts.
    private static func decodeProgressLogged(_ node: YAMLSubset.Node?) -> Date? {
        node?.stringValue.flatMap { progressLoggedFormatter.date(from: $0) }
    }

    private static func decodeProgress(_ node: YAMLSubset.Node?) throws -> AttemptProgress? {
        guard let node, node != .null else { return nil }
        if let p = node["page"]?.stringValue, let v = Int(p) { return .page(v) }
        if let p = node["percent"]?.stringValue, let v = Double(p) { return .percent(v) }
        if let m = node["minutes"]?.stringValue, let v = Int(m) { return .minutes(v) }
        if let s = node["season"]?.stringValue, let sv = Int(s),
           let e = node["episode"]?.stringValue, let ev = Int(e) {
            return .seasonEpisode(season: sv, episode: ev)
        }
        if let ep = node["episodes"]?.stringValue, let v = Int(ep) { return .episodes(v) }
        if let l = node["lessons"]?.stringValue, let v = Int(l) { return .lessons(v) }
        throw FrontmatterError.invalidValue(field: "progress", value: "unrecognized progress")
    }

    private static func decodeSeasons(_ node: YAMLSubset.Node?) throws -> [SeasonFinish] {
        guard let node, node != .null else { return [] }
        guard let list = node.listItems else {
            throw FrontmatterError.invalidValue(field: "seasons", value: "expected list")
        }
        return try list.map { entry in
            guard let sStr = entry["season"]?.stringValue, let season = Int(sStr) else {
                throw FrontmatterError.invalidValue(field: "seasons", value: "missing season")
            }
            let prec = try decodePrecision(entry["end_precision"], field: "end_precision")
            let endRaw = entry["end"]?.stringValue
            guard let end = FuzzyDate.parse(value: endRaw, precision: prec) else {
                throw FrontmatterError.invalidValue(field: "seasons", value: endRaw ?? "")
            }
            return SeasonFinish(season: season, end: end)
        }
    }

    private static func decodeEpisodes(_ node: YAMLSubset.Node?, field: String) throws -> [EpisodeEntry] {
        guard let node, node != .null else { return [] }
        guard let list = node.listItems else {
            throw FrontmatterError.invalidValue(field: field, value: "expected list")
        }
        return try list.map { entry in
            guard let season = entry["season"]?.stringValue.flatMap({ Int($0) }),
                  let episode = entry["episode"]?.stringValue.flatMap({ Int($0) }),
                  let dateRaw = entry["date"]?.stringValue,
                  let date = CalendarDate(isoString: dateRaw) else {
                throw FrontmatterError.invalidValue(field: field, value: "invalid entry")
            }
            return EpisodeEntry(season: season, episode: episode, date: date)
        }
    }
}
