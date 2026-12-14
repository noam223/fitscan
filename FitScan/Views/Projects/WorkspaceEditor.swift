import SwiftUI

enum WorkspaceNames {
    static func next(_ base: String, among names: [String]) -> String {
        let taken = Set(names.map { $0.lowercased() })
        var index = 1
        while taken.contains("\(base) \(index)".lowercased()) { index += 1 }
        return "\(base) \(index)"
    }
}

struct WorkspaceEditor<Fields: View>: View {
    let title: LocalizedStringKey
    let nameLabel: LocalizedStringKey
    @Binding var name: String
    let suggestion: String?
    let save: (String) -> Void
    @ViewBuilder var fields: Fields

    @Environment(\.dismiss) private var dismiss

    private var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (suggestion ?? "") : trimmed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(nameLabel) {
                    TextField(nameLabel, text: $name, prompt: suggestion.map { Text($0) })
                        .font(.title3.weight(.medium))
                        .textInputAutocapitalization(.words)
                        .frame(minHeight: 44)
                }
                fields
            }
            .fieldBackground()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                WorkspaceAction(title: "common.save", symbol: "checkmark",
                                target: suggestion == nil ? nil : resolvedName) {
                    save(resolvedName)
                    dismiss()
                }
                .disabled(resolvedName.isEmpty)
            }
        }
    }
}
