import SwiftUI
import CairnImport

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Goodreads") {
                    HStack(spacing: 12) {
                        if model.isImporting {
                            ProgressView()
                                .controlSize(.small)
                            if let progress = model.importProgress {
                                Text("\(progress.processed)/\(progress.total)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("Import Goodreads CSV…") {
                            model.promptAndImportGoodreadsCSV()
                        }
                        .disabled(model.phase == .opening || model.isImporting)
                    }
                }

                if let report = model.lastImportReport {
                    LabeledContent("Last import") {
                        Text("\(report.addedCount) added, \(report.updatedCount) updated, \(report.reviewCount) for review")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !model.pendingReviewLists.isEmpty {
                    LabeledContent("Review list") {
                        HStack(spacing: 12) {
                            Text("\(model.pendingReviewRowCount) pending")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("Open Review List…") {
                                model.openPendingReviewList()
                            }
                        }
                    }
                }

                LabeledContent("Ignored IDs") {
                    HStack(spacing: 12) {
                        Text("\(model.ignoredIDCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Clear") {
                            model.clearIgnoredIDs()
                        }
                        .disabled(model.phase == .opening || model.ignoredIDCount == 0)
                    }
                }
            } header: {
                Text("Imports & Ignored IDs")
            } footer: {
                Text("Re-running an import adds only new items and attempts. Deleted items' external IDs are stored in Cairn.yaml so re-imports skip them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
