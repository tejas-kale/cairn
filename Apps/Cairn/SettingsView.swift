import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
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
}
