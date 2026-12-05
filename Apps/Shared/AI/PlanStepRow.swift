import AICore
import SwiftUI

struct PlanStepRow: View {
    let step: PlanStep
    let directory: URL

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(url: step.operation.subject, systemImage: symbol)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(2)
                if !step.reason.isEmpty {
                    Text(step.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var symbol: String {
        switch step.operation {
        case .createDirectory: "folder.badge.plus"
        case .move: "arrow.right.doc.on.clipboard"
        case .rename: "pencil"
        case .moveToTrash: "trash"
        }
    }

    private var title: String {
        switch step.operation {
        case .createDirectory(let url):
            String(localized: "Create folder “\(relative(url))”")
        case .move(let from, let folder):
            String(localized: "Move “\(relative(from))” to “\(folder == directory ? directory.lastPathComponent : relative(folder))”")
        case .rename(let url, let newName):
            String(localized: "Rename “\(relative(url))” to “\(newName)”")
        case .moveToTrash(let url):
            String(localized: "Move “\(relative(url))” to the Trash")
        }
    }

    private func relative(_ url: URL) -> String {
        let base = directory.standardizedFileURL.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
    }
}
