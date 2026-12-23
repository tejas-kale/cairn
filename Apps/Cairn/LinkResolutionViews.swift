import AppKit
import SwiftUI
import CairnModel
import CairnQueue
import CairnMetadata

enum AddModeChoice: String, CaseIterable, Identifiable {
    case queue = "Queue"
    case startedToday = "Started today"
    case finishedOn = "Finished on…"

    var id: Self { self }
}

enum AddAction: Hashable {
    case queue(QueuePlacement)
    case startedToday(format: AttemptFormat?)
    case finishedOn(date: CalendarDate, format: AttemptFormat?)
}

/// Shared add-step bar (Queue Top/Next/Bottom, Started today, Finished on…) reusable by SearchAddSheet and the Share Extension (#27).
struct AddOptionsBar: View {
    @Binding var addMode: AddModeChoice
    @Binding var queuePlacement: QueuePlacement
    @Binding var bookFormat: AttemptFormat
    @Binding var finishedDate: Date
    let showBookFormatPicker: Bool
    var formatLabel: String = "Book format"

    private static let bookFormats: [(AttemptFormat, String)] = [
        (.paper, "Paper"),
        (.ebook, "Ebook"),
        (.audiobook, "Audiobook"),
    ]

    var selectedAction: AddAction {
        switch addMode {
        case .queue:
            .queue(queuePlacement)
        case .startedToday:
            .startedToday(format: showBookFormatPicker ? bookFormat : nil)
        case .finishedOn:
            .finishedOn(date: CalendarDate(date: finishedDate), format: showBookFormatPicker ? bookFormat : nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Add as", selection: $addMode) {
                ForEach(AddModeChoice.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 12) {
                switch addMode {
                case .queue:
                    Text("Placement")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Picker("Placement", selection: $queuePlacement) {
                        ForEach(QueuePlacement.allCases) { placement in
                            Text(placement.displayName).tag(placement)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    Spacer()

                case .startedToday:
                    if showBookFormatPicker {
                        Text(formatLabel)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Picker("Format", selection: $bookFormat) {
                            ForEach(Self.bookFormats, id: \.0) { format, label in
                                Text(label).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 250)
                    } else {
                        Text("Creates an open attempt dated today.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                case .finishedOn:
                    DatePicker("Date", selection: $finishedDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()

                    if showBookFormatPicker {
                        Picker("Format", selection: $bookFormat) {
                            ForEach(Self.bookFormats, id: \.0) { format, label in
                                Text(label).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 230)
                    }
                    Spacer()
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Anchored macOS share-sheet button (`NSSharingServicePicker`) so Deepwell's share extension can receive a URL (spec §6).
struct SharePickerButton: NSViewRepresentable {
    let title: String
    let items: [Any]
    var isProminent: Bool = false

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: title,
            target: context.coordinator,
            action: #selector(Coordinator.presentPicker(_:))
        )
        button.bezelStyle = .rounded
        if isProminent {
            button.keyEquivalent = "\r"
        }
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        nsView.title = title
        context.coordinator.items = items
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(items: items)
    }

    final class Coordinator: NSObject {
        var items: [Any]

        init(items: [Any]) {
            self.items = items
        }

        @MainActor @objc func presentPicker(_ sender: NSButton) {
            let picker = NSSharingServicePicker(items: items)
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}

/// View shown for `.unknownLink` allowing the user to add the page as a `.course` (prefilled from Open Graph) or send it to Deepwell.
struct UnknownLinkView: View {
    let url: URL
    let imageURL: URL?
    let description: String?
    let coverCache: CoverCache
    @Binding var courseTitle: String
    @Binding var lessonsText: String
    let submitTitle: String
    let state: AddRowState
    let onOpen: (UUID) -> Void
    let onAddAsCourse: (_ title: String, _ lessonsCount: Int?) -> Void

    private var trimmedTitle: String {
        courseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedLessonsCount: Int? {
        let trimmed = lessonsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed)
    }

    private var hasValidLessonsInput: Bool {
        let trimmed = lessonsText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard let count = Int(trimmed) else { return false }
        return count > 0
    }

    private var canAddCourse: Bool {
        !trimmedTitle.isEmpty && hasValidLessonsInput
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                CoverThumbnailView(
                    url: imageURL,
                    itemType: .course,
                    coverCache: coverCache,
                    size: CGSize(width: 64, height: 64)
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(trimmedTitle.isEmpty ? (url.host ?? url.absoluteString) : trimmedTitle)
                        .font(.headline)
                        .lineLimit(2)

                    Text(url.absoluteString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .padding(.top, 2)
                    }
                }
            }

            Form {
                TextField("Course title", text: $courseTitle)
                TextField("Lessons (optional)", text: $lessonsText)
            }
            .formStyle(.grouped)

            HStack(spacing: 12) {
                SharePickerButton(title: "Send to Deepwell", items: [url])

                Spacer()

                AddStateButton(
                    state: state,
                    title: submitTitle,
                    isProminent: true,
                    isDisabled: !canAddCourse,
                    onAdd: { onAddAsCourse(trimmedTitle, parsedLessonsCount) },
                    onOpen: onOpen
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// View shown for `.sendToDeepwell` (known article and video sites in `Cairn.yaml`) offering Deepwell directly without asking about courses.
struct SendToDeepwellView: View {
    let url: URL
    let title: String?
    let imageURL: URL?
    let siteName: String
    let coverCache: CoverCache

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            if let imageURL {
                CoverThumbnailView(
                    url: imageURL,
                    itemType: .course,
                    coverCache: coverCache,
                    size: CGSize(width: 72, height: 72)
                )
            } else {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 36))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 6) {
                Text(title ?? siteName)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text("Links from \(siteName) go to Deepwell, not Cairn.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 24)
            }

            SharePickerButton(title: "Send to Deepwell", items: [url], isProminent: true)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Where one addable work stands in the Add Item sheet.
enum AddRowState: Equatable {
    case ready
    case saving
    case added
    case inLibrary(UUID)
}

/// The add button for a work: Add, then a spinner, then a green Added; or "In library" with Open.
struct AddStateButton: View {
    let state: AddRowState
    let title: String
    var isProminent = false
    var isDisabled = false
    let onAdd: () -> Void
    let onOpen: (UUID) -> Void

    var body: some View {
        switch state {
        case .ready:
            if isProminent {
                Button(title, action: onAdd)
                    .buttonStyle(.borderedProminent)
                    .disabled(isDisabled)
            } else {
                Button(title, action: onAdd)
                    .buttonStyle(.bordered)
                    .disabled(isDisabled)
            }
        case .saving:
            Button("Adding…") {}
                .buttonStyle(.bordered)
                .disabled(true)
        case .added:
            // Not `.disabled`, which would grey out the green; it takes no clicks instead.
            Button {} label: {
                Label("Added", systemImage: "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .allowsHitTesting(false)
            .focusable(false)
        case .inLibrary(let id):
            HStack(spacing: 8) {
                Text("In library")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open") { onOpen(id) }
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct CandidateRow: View {
    let candidate: MatchCandidate
    let coverCache: CoverCache
    let actionTitle: String
    let state: AddRowState
    let onOpen: (UUID) -> Void
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnailView(
                url: candidate.coverURL,
                itemType: candidate.type,
                coverCache: coverCache
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let creator = candidate.creator, !creator.isEmpty {
                        Text(creator)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let year = candidate.year {
                        Text(String(year))
                            .foregroundStyle(.tertiary)
                    }
                    if let length = candidate.length {
                        Text("\(length.value) \(length.unit.rawValue)")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.subheadline)
            }

            Spacer()

            Text(candidate.type.displayName)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())

            AddStateButton(state: state, title: actionTitle, onAdd: onSelect, onOpen: onOpen)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if state == .ready { onSelect() }
        }
    }
}

struct CoverThumbnailView: View {
    let url: URL?
    let itemType: ItemType
    let coverCache: CoverCache
    var size: CGSize = CGSize(width: 36, height: 52)

    @State private var image: NSImage?

    private var placeholderSystemImage: String {
        switch itemType {
        case .book: "book.closed"
        case .film: "film"
        case .series: "tv"
        case .album: "opticaldisc"
        case .podcast: "mic"
        case .course: "graduationcap"
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(.quaternary.opacity(0.6))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: placeholderSystemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let data = try? await coverCache.data(for: url),
               let decoded = NSImage(data: data) {
                image = decoded
            }
        }
    }
}
