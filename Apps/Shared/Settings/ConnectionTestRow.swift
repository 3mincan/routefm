import AICore
import SwiftUI

/// "Test Connection": one tiny request with the current settings.
struct ConnectionTestRow: View {
    let provider: AIProvider
    @State private var result: Result<Void, Error>?
    @State private var isTesting = false

    var body: some View {
        LabeledContent {
            HStack {
                switch result {
                case .success:
                    Label("Connected", systemImage: "checkmark.circle").foregroundStyle(.green)
                case .failure(let error):
                    Label(error.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red)
                        .lineLimit(2)
                case nil:
                    EmptyView()
                }
                Button("Test Connection", action: test)
                    .disabled(isTesting)
            }
        } label: {
            if isTesting { ProgressView().controlSize(.small) }
        }
        .onChange(of: provider) { result = nil }
    }

    private func test() {
        isTesting = true
        result = nil
        Task {
            do {
                try await AISettings.current().makeModel().testConnection()
                result = .success(())
            } catch {
                result = .failure(error)
            }
            isTesting = false
        }
    }
}
