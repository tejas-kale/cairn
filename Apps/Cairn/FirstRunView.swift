import SwiftUI
import CairnModel

/// The first-run guide sheet (spec §12.4). Step order and completion live in `FirstRunGuide`; this view only shows the current step.
struct FirstRunView: View {
    let model: AppModel
    let step: FirstRunStep

    private var stepNumber: Int {
        (FirstRunStep.allCases.firstIndex(of: step) ?? 0) + 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Welcome to Cairn")
                    .font(.headline)
                Spacer()
                Text("Step \(stepNumber) of \(FirstRunStep.allCases.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Label(title, systemImage: systemImage)
                .font(.title3.weight(.semibold))

            Text(message)
                .fixedSize(horizontal: false, vertical: true)

            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            if let section = step.settingsSection {
                Text("Skipped steps stay in Settings › \(section).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack {
                Button("Close Guide") {
                    model.dismissFirstRun()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if step != .libraryReady {
                    Button("Skip") {
                        model.skipFirstRunStep()
                    }
                }

                Button(primaryActionTitle) {
                    performPrimaryAction()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isImportStep && model.isImporting)
            }
        }
        .padding(24)
        .frame(width: 480, height: 300)
    }

    private var isImportStep: Bool {
        step == .goodreadsImport || step == .imdbImport
    }

    private var title: String {
        switch step {
        case .libraryReady: "Your library is ready"
        case .clippingsFolder: "Pick the Clippings folder"
        case .deepwellFolder: "Pick Deepwell's library"
        case .goodreadsImport: "Import from Goodreads"
        case .imdbImport: "Import from IMDb"
        }
    }

    private var systemImage: String {
        switch step {
        case .libraryReady: "checkmark.circle"
        case .clippingsFolder: "doc.text"
        case .deepwellFolder: "tray.full"
        case .goodreadsImport: "book"
        case .imdbImport: "film"
        }
    }

    private var message: String {
        switch step {
        case .libraryReady:
            model.isLocalFallback
                ? "iCloud Drive isn't available, so Cairn keeps its library on this Mac for now."
                : "Cairn keeps its library in iCloud Drive › Cairn, as plain Markdown files."
        case .clippingsFolder:
            "Cairn reads finished articles, videos and episodes from your Clippings notes. It never changes them."
        case .deepwellFolder:
            "Choose iCloud Drive › Deepwell so pieces you finish there appear in the look-back. Cairn never changes Deepwell's library."
        case .goodreadsImport:
            "Optional. Choose a Goodreads library export (.csv) to bring in your books, shelves and reading dates."
        case .imdbImport:
            "Optional. Choose your IMDb watchlist, ratings and check-ins CSVs (any you have) to bring in your films and series."
        }
    }

    private var detail: String? {
        switch step {
        case .libraryReady: model.location?.url.path
        case .clippingsFolder: model.clippingsFolderURL.path
        case .deepwellFolder: model.deepwellFolderURL?.path
        case .goodreadsImport, .imdbImport:
            model.isImporting ? "An import is running…" : nil
        }
    }

    private var primaryActionTitle: String {
        switch step {
        case .libraryReady: "Continue"
        case .clippingsFolder, .deepwellFolder: "Choose…"
        case .goodreadsImport: "Import Goodreads CSV…"
        case .imdbImport: "Import IMDb CSVs…"
        }
    }

    private func performPrimaryAction() {
        let done: Bool
        switch step {
        case .libraryReady: done = true
        case .clippingsFolder: done = FolderPickers.chooseClippingsFolder(model: model)
        case .deepwellFolder: done = FolderPickers.chooseDeepwellFolder(model: model)
        case .goodreadsImport: done = model.promptAndImportGoodreadsCSV()
        case .imdbImport: done = model.promptAndImportIMDbCSVs()
        }
        if done {
            model.completeFirstRunStep()
        }
    }
}
