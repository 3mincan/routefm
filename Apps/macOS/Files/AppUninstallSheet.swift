import AppKit
import FileCore
import SwiftUI

/// Uninstall… on an app: its size and last use, then every file it keeps outside its bundle, each with
/// why it belongs to the app. What stays selected moves to the Trash (undoable), the app included.
struct AppUninstallSheet: View {
    let appURL: URL
    /// Moves the chosen items to the Trash; runs after the app has quit.
    let onUninstall: ([URL]) -> Void
    @State private var info: AppBundleInfo?
    @State private var report: AppUninstallReport?
    @State private var selection: Set<URL> = []
    @State private var message: String?
    @State private var isQuitting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if let report {
                list(report)
            } else {
                ProgressView("Looking for files the app keeps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let message {
                Text(message).foregroundStyle(.red).font(.callout)
            }
            footer
        }
        .padding()
        .frame(width: 640, height: 500)
        .task { await scan() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path(percentEncoded: false)))
                .resizable()
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(appURL.deletingPathExtension().lastPathComponent).font(.title3.bold())
                    if let version = info?.version {
                        Text(version).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 16) {
                    Label(String(localized: "Size: \(format(report?.appSize))"), systemImage: "internaldrive")
                    Label(String(localized: "Last opened: \(lastOpened)"), systemImage: "clock")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func list(_ report: AppUninstallReport) -> some View {
        List {
            row(url: appURL, caption: String(localized: "The app"), size: report.appSize)
            ForEach(report.leftovers) { leftover in
                row(url: leftover.url, caption: caption(for: leftover.reason), size: leftover.size)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    private func row(url: URL, caption: String, size: Int64?) -> some View {
        Toggle(isOn: Binding(
            get: { selection.contains(url) },
            set: { isOn in if isOn { selection.insert(url) } else { selection.remove(url) } }
        )) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
                    .resizable()
                    .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.displayPath(url)).lineLimit(1).truncationMode(.middle)
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(format(size)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    private var footer: some View {
        HStack {
            Text(String(localized: "To move to the Trash: \(format(selectedSize))"))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Move to Trash", role: .destructive) { Task { await uninstall() } }
                .keyboardShortcut(.defaultAction)
                .disabled(report == nil || selection.isEmpty || isQuitting)
        }
    }

    // MARK: Data

    private var selectedSize: Int64 {
        guard let report else { return 0 }
        let leftovers = report.leftovers.filter { selection.contains($0.url) }.compactMap(\.size).reduce(0, +)
        return leftovers + (selection.contains(appURL) ? report.appSize ?? 0 : 0)
    }

    private var lastOpened: String {
        guard let report else { return "…" }
        return report.lastUsed?.formatted(date: .abbreviated, time: .omitted) ?? String(localized: "Unknown")
    }

    private func format(_ size: Int64?) -> String {
        size.map { $0.formatted(.byteCount(style: .file)) } ?? "—"
    }

    private func caption(for reason: AppLeftover.Reason) -> String {
        switch reason {
        case .bundleIdentifier(let identifier): String(localized: "Named after \(identifier)")
        case .applicationGroup(let group): String(localized: "App group \(group)")
        case .launchJob: String(localized: "Starts a program inside the app")
        case .appName: String(localized: "Named after the app")
        }
    }

    static func displayPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let home = UserDirectories.home.path(percentEncoded: false)
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        return path.hasPrefix(trimmedHome + "/") ? "~" + path.dropFirst(trimmedHome.count) : path
    }

    private func scan() async {
        let url = appURL
        let (info, others) = await Task.detached(priority: .userInitiated) {
            (AppBundleInfo(appURL: url), AppUninstallScanner.installedApps(excluding: url))
        }.value
        guard let info else {
            message = String(localized: "This is not an app RouteFM can read.")
            return
        }
        self.info = info
        let report = await AppUninstallScanner(otherApps: others).scan(info)
        self.report = report
        // What is the app's own is preselected; the user reviews the list before anything moves.
        selection = Set([appURL] + report.leftovers.filter(\.isSuggested).map(\.url))
    }

    /// The app has to quit first: a running app writes its files again.
    private func uninstall() async {
        message = nil
        if let identifier = info?.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            if !running.isEmpty {
                isQuitting = true
                running.forEach { $0.terminate() }
                for _ in 0..<50 where running.contains(where: { !$0.isTerminated }) {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                isQuitting = false
                if running.contains(where: { !$0.isTerminated }) {
                    message = String(localized: "“\(appURL.deletingPathExtension().lastPathComponent)” is still open. Quit it, then try again.")
                    return
                }
            }
        }
        // The app's own bundle goes last, so its leftovers are gone before its icon leaves the list.
        let urls = (report?.leftovers.map(\.url) ?? []).filter(selection.contains) + (selection.contains(appURL) ? [appURL] : [])
        onUninstall(urls)
        dismiss()
    }
}
