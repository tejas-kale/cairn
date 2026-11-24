import SwiftUI
import CairnModel

extension AttemptProgress {
    var displayString: String {
        switch self {
        case .page(let page):
            "Page \(page)"
        case .percent(let percent):
            "\(percent.formatted(.number.precision(.fractionLength(0...1))))%"
        case .minutes(let minutes):
            "\(minutes) min"
        case let .seasonEpisode(season, episode):
            "S\(season) E\(episode)"
        case .episodes(let episodes):
            episodes == 1 ? "1 episode" : "\(episodes) episodes"
        case .lessons(let lessons):
            lessons == 1 ? "1 lesson" : "\(lessons) lessons"
        }
    }
}

extension AttemptFormat {
    static let standardBookFormats: [AttemptFormat] = [.paper, .ebook, .audiobook]

    var displayName: String {
        switch rawValue {
        case "paper": "Paper"
        case "ebook": "Ebook"
        case "audiobook": "Audiobook"
        default: rawValue.capitalized
        }
    }
}

extension Origin {
    var displayName: String {
        switch self {
        case .cairn: "Cairn"
        case .goodreads: "Goodreads"
        case .imdb: "IMDb"
        }
    }
}

extension FuzzyDate {
    var displayString: String {
        rawString ?? "Unknown"
    }

    var displayWithPrecision: String {
        if case .unknown = self {
            return "Unknown (unknown precision)"
        }
        return "\(displayString) (\(precision.rawValue))"
    }
}

extension ItemLength {
    var displayString: String {
        let unitLabel: String
        if value == 1 {
            switch unit {
            case .pages: unitLabel = "page"
            case .episodes: unitLabel = "episode"
            case .lessons: unitLabel = "lesson"
            case .minutes: unitLabel = "minute"
            }
        } else {
            unitLabel = unit.rawValue
        }
        return "\(value) \(unitLabel)"
    }
}

extension ItemStatus {
    var tintColor: Color {
        switch self {
        case .queued: .secondary
        case .inProgress: .blue
        case .paused: .orange
        case .done: .green
        case .dropped: .red
        }
    }
}

struct StatusBadge: View {
    let status: ItemStatus

    var body: some View {
        Text(status.displayName)
            .font(.caption.weight(.medium))
            .foregroundStyle(status.tintColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.tintColor.opacity(0.14), in: Capsule())
    }
}

struct LibraryStatusBanners: View {
    let model: AppModel

    var body: some View {
        if model.isLocalFallback {
            HStack(spacing: 8) {
                Image(systemName: "icloud.slash")
                    .foregroundStyle(.secondary)
                Text("iCloud Drive is unavailable. Cairn is using a local library folder on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.4))
            Divider()
        }

        if model.isImporting {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                let service = model.importingServiceName ?? "library"
                if let progress = model.importProgress, progress.total > 0 {
                    Text("Importing \(service) (\(progress.processed)/\(progress.total)): \(progress.currentTitle)")
                        .font(.callout)
                        .lineLimit(1)
                } else {
                    Text("Importing \(service)…")
                        .font(.callout)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.blue.opacity(0.08))
            Divider()
        } else if !model.pendingReviewLists.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "tray.full")
                    .foregroundStyle(.secondary)
                Text("\(model.pendingReviewRowCount) imported \(model.pendingReviewRowCount == 1 ? "row" : "rows") waiting in the review list.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Review…") {
                    model.openPendingReviewList()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.35))
            Divider()
        }

        if let error = model.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.callout)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.12))
            Divider()
        }
    }
}
