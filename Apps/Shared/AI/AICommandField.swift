import AICore
import SwiftUI

/// The shared look of every pane's AI bar: request field, run/stop, close, and a status line.
struct AICommandField: View {
    @Binding var command: String
    let phase: AICommandPhase
    let scope: String
    let placeholder: LocalizedStringKey
    let onRun: () -> Void
    let onStop: () -> Void
    let onClose: () -> Void
    @FocusState private var isFocused: Bool
    @State private var needsSetup = false

    /// Marketing screenshots show the bar as it looks once a provider is set up.
    private static var isScreenshot: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["ROUTEFM_SCREENSHOT_SCENE"] != nil
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if needsSetup {
                AISetupPrompt()
            }
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                TextField("Ask AI", text: $command, prompt: Text(placeholder))
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(onRun)
                    .disabled(phase.isWorking)
                if phase.isWorking {
                    ProgressView().controlSize(.small)
                    Button("Stop", systemImage: "stop.circle", action: onStop)
                } else {
                    Button("Run", systemImage: "return", action: onRun)
                        .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button("Close", systemImage: "xmark", action: onClose)
            }
            .labelStyle(.iconOnly)
            Group {
                switch phase {
                case .working(let status):
                    Text(status)
                case .message(let message, let isError):
                    Label(message, systemImage: isError ? "exclamationmark.circle" : "checkmark.circle")
                        .foregroundStyle(isError ? .red : .green)
                case .idle:
                    Text(scope)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
        .buttonStyle(.borderless)
        .padding(8)
        .background(.bar)
        .onAppear {
            isFocused = true
            needsSetup = AISettings.needsSetup() && !Self.isScreenshot
        }
        // A key saved in Settings, or another provider chosen, takes effect without reopening the bar.
        .onReceive(NotificationCenter.default.publisher(for: APIKeyStore.didChangeNotification)) { _ in
            needsSetup = AISettings.needsSetup() && !Self.isScreenshot
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            needsSetup = AISettings.needsSetup() && !Self.isScreenshot
        }
        #if os(macOS)
        .onExitCommand(perform: onClose)
        #endif
    }
}
