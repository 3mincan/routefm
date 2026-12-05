import AICore
import SwiftUI

/// Shows every proposed change before anything happens; the user can untick steps.
struct PlanReviewView: View {
    let plan: OperationPlan
    let directory: URL
    let onApply: ([PlanStep]) -> Void
    @State private var excluded: Set<PlanStep.ID> = []
    @Environment(\.dismiss) private var dismiss

    private var included: [PlanStep] { plan.steps.filter { !excluded.contains($0.id) } }

    var body: some View {
        FormSheet(title: plan.summary, confirmTitle: String(localized: "Apply \(included.count) Changes"),
                  canConfirm: !included.isEmpty, width: 640, onConfirm: { onApply(included); dismiss() }) {
            VStack(alignment: .leading, spacing: 12) {
                if plan.steps.isEmpty {
                    ContentUnavailableView("Nothing to Change", systemImage: "checkmark.circle", description: Text("The AI did not propose any changes."))
                } else {
                    List(plan.steps) { step in
                        Toggle(isOn: isIncluded(step)) {
                            PlanStepRow(step: step, directory: directory)
                        }
                    }
                    #if os(macOS)
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                    #endif
                }
                if !plan.rejected.isEmpty {
                    DisclosureGroup("Skipped \(plan.rejected.count) proposals") {
                        ForEach(plan.rejected, id: \.self) { reason in
                            Text(reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, PlanReviewLayout.inset)
                }
            }
            #if os(macOS)
            .frame(minHeight: 380, idealHeight: 480)
            #endif
        } footer: {
            Text(PlanReviewLayout.undoHint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func isIncluded(_ step: PlanStep) -> Binding<Bool> {
        Binding {
            !excluded.contains(step.id)
        } set: { isOn in
            if isOn { excluded.remove(step.id) } else { excluded.insert(step.id) }
        }
    }
}

enum PlanReviewLayout {
    #if os(macOS)
    static let inset: CGFloat = 0
    static let undoHint = String(localized: "Items moved to the Trash can be restored with ⌘Z.")
    #else
    static let inset: CGFloat = 16
    static let undoHint = String(localized: "Deleted items can be brought back with Undo (shake your iPhone). After 30 days they’re removed for good.")
    #endif
}
