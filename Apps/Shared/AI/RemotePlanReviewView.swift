import AICore
import RemoteCore
import SwiftUI

/// Review for server plans: deletions are marked as permanent.
struct RemotePlanReviewView: View {
    let plan: RemoteAssistant.Plan
    let serverName: String
    let onApply: ([RemoteAssistant.Step]) -> Void
    @State private var excluded: Set<RemoteAssistant.Step.ID> = []
    @Environment(\.dismiss) private var dismiss

    private var included: [RemoteAssistant.Step] { plan.steps.filter { !excluded.contains($0.id) } }
    private var deletes: Int { included.filter { if case .delete = $0.operation { true } else { false } }.count }

    var body: some View {
        FormSheet(title: plan.summary, confirmTitle: String(localized: "Apply \(included.count) Changes"),
                  confirmRole: deletes > 0 ? .destructive : nil, canConfirm: !included.isEmpty, width: 640,
                  onConfirm: { onApply(included); dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                List(plan.steps) { step in
                    Toggle(isOn: Binding { !excluded.contains(step.id) } set: { isOn in
                        if isOn { excluded.remove(step.id) } else { excluded.insert(step.id) }
                    }) {
                        HStack(spacing: 10) {
                            Image(systemName: symbol(step.operation))
                                .font(.title3)
                                .foregroundStyle(isDelete(step) ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title(step.operation))
                                if !step.reason.isEmpty {
                                    Text(step.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if isDelete(step) {
                                Spacer()
                                Text("Permanent").font(.caption.weight(.semibold)).foregroundStyle(.red)
                            }
                        }
                    }
                }
                #if os(macOS)
                .listStyle(.inset(alternatesRowBackgrounds: true))
                #endif
                if !plan.rejected.isEmpty {
                    DisclosureGroup("Skipped \(plan.rejected.count) proposals") {
                        ForEach(plan.rejected, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, PlanReviewLayout.inset)
                }
            }
            #if os(macOS)
            .frame(minHeight: 380, idealHeight: 480)
            #endif
        } footer: {
            Text(deletes > 0
                 ? "\(deletes) items will be deleted permanently from \(serverName). Other changes can be undone with ⌘Z."
                 : "Changes can be undone with ⌘Z.")
                .font(.caption)
                .foregroundStyle(deletes > 0 ? .red : .secondary)
        }
    }

    private func isDelete(_ step: RemoteAssistant.Step) -> Bool {
        if case .delete = step.operation { true } else { false }
    }

    private func symbol(_ operation: RemoteAssistant.Operation) -> String {
        switch operation {
        case .createFolder: "folder.badge.plus"
        case .move: "arrow.right.doc.on.clipboard"
        case .rename: "pencil"
        case .delete: "trash"
        }
    }

    private func title(_ operation: RemoteAssistant.Operation) -> String {
        switch operation {
        case .createFolder(let path): String(localized: "Create folder “\(RemotePath.name(of: path))”")
        case .move(let path, let folder): String(localized: "Move “\(RemotePath.name(of: path))” to “\(folder.isEmpty ? "/" : RemotePath.name(of: folder))”")
        case .rename(let path, let newName): String(localized: "Rename “\(RemotePath.name(of: path))” to “\(newName)”")
        case .delete(let path): String(localized: "Delete “\(RemotePath.name(of: path))”")
        }
    }
}
