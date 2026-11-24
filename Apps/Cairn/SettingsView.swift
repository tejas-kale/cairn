import SwiftUI
import CairnModel

struct SettingsView: View {
    let model: AppModel

    private var pace: PaceSettings {
        model.snapshot.config.pace
    }

    private func paceBinding(
        _ keyPath: WritableKeyPath<PaceSettings, Int>,
        range: ClosedRange<Int>
    ) -> Binding<Int> {
        Binding(
            get: { pace[keyPath: keyPath] },
            set: { newValue in
                var updated = pace
                updated[keyPath: keyPath] = min(max(range.lowerBound, newValue), range.upperBound)
                model.updatePace(updated)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                paceRow(
                    "Pages per day",
                    range: 1...1000,
                    value: paceBinding(\.pagesPerDay, range: 1...1000)
                )
                paceRow(
                    "Episodes per day",
                    range: 1...50,
                    value: paceBinding(\.episodesPerDay, range: 1...50)
                )
                paceRow(
                    "Lessons every 2 days",
                    range: 1...50,
                    value: paceBinding(\.lessonsPerTwoDays, range: 1...50)
                )

                if pace != .default {
                    HStack {
                        Spacer()
                        Button("Reset to Defaults") {
                            model.updatePace(.default)
                        }
                        .disabled(model.phase == .opening)
                    }
                }
            } header: {
                Text("Pace")
            } footer: {
                Text("Used to work out start-by dates from each item's length. Films and albums always count as 1 day.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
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
                Text("Deleted items' external IDs are stored in Cairn.yaml so re-imports skip them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func paceRow(
        _ label: String,
        range: ClosedRange<Int>,
        value: Binding<Int>
    ) -> some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                TextField(label, value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 64)
                    .disabled(model.phase == .opening)

                Stepper(label, value: value, in: range)
                    .labelsHidden()
                    .disabled(model.phase == .opening)
            }
        }
    }
}
