import AICore
import SwiftUI

/// Saves, replaces or removes a provider's API key in the Keychain; shows only the last four characters.
struct APIKeyField: View {
    let provider: AIProvider
    var onChange: () -> Void = {}
    @State private var draft = ""
    @State private var savedSuffix: String?
    @State private var error: String?
    @FocusState private var isFocused: Bool

    private let store = APIKeyStore()

    var body: some View {
        LabeledContent("API key") {
            if let savedSuffix {
                HStack {
                    Text("••••\(savedSuffix)")
                        .monospaced()
                        .foregroundStyle(.secondary)
                    Button("Remove", role: .destructive) {
                        store.delete(for: provider)
                        load()
                        onChange()
                    }
                }
            } else {
                HStack {
                    SecureField("API key", text: $draft, prompt: Text("Paste your key"))
                        .labelsHidden()
                        .focused($isFocused)
                        .onSubmit(save)
                        // Pasting a whole key is the usual way in: save it then, without needing Return or Save.
                        .onChange(of: draft) { old, new in
                            if Self.looksLikePastedKey(old: old, new: new) { save() }
                        }
                        .onChange(of: isFocused) { _, focused in
                            if !focused, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { save() }
                        }
                    Button("Save", action: save)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear {
            load()
            // No key yet: the field is what the user came for (e.g. from "Add API Key…" in an AI bar).
            if savedSuffix == nil { isFocused = true }
        }
        .onChange(of: provider) { load() }
        if let error {
            Text(error).foregroundStyle(.red)
        }
    }

    private func save() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try store.save(draft, for: provider)
            draft = ""
            error = nil
            load()
            onChange()
        } catch {
            self.error = "Could not save the key: \(error.localizedDescription)"
        }
    }

    /// A key arriving all at once (from empty to a long, space-free string) was pasted, not typed.
    static func looksLikePastedKey(old: String, new: String) -> Bool {
        let key = new.trimmingCharacters(in: .whitespacesAndNewlines)
        return old.isEmpty && key.count >= 20 && !key.contains(" ")
    }

    private func load() {
        savedSuffix = store.key(for: provider).map { String($0.suffix(4)) }
    }
}
