import SwiftUI
import CairnModel

struct AddByHandSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var type: ItemType = .book
    @State private var title = ""
    @State private var creator = ""
    @State private var yearText = ""

    let onAdd: (ItemType, String, Int?, String?) -> Void

    private var parsedYear: Int? {
        let trimmed = yearText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed)
    }

    private var canSubmit: Bool {
        let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let trimmedYear = yearText.trimmingCharacters(in: .whitespacesAndNewlines)
        let validYear = trimmedYear.isEmpty || Int(trimmedYear) != nil
        return hasTitle && validYear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add item by hand")
                .font(.title2.weight(.semibold))

            Form {
                Picker("Type", selection: $type) {
                    ForEach(ItemType.allCases, id: \.self) { itemType in
                        Text(itemType.displayName).tag(itemType)
                    }
                }
                TextField("Title", text: $title)
                TextField("Creator (optional)", text: $creator)
                TextField("Year (optional)", text: $yearText)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add to Queue") {
                    onAdd(type, title, parsedYear, creator)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
