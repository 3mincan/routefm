import DeviceCore
import SwiftUI

/// Lists the phone items the AI picked; nothing is copied until the user confirms.
struct PhoneCopyReviewView: View {
    let review: PhoneAICommandModel.Review
    let phone: PhoneBrowser
    let destinationName: String
    let onApply: ([DeviceMediaItem.ID]) -> Void
    @State private var excluded: Set<DeviceMediaItem.ID> = []
    @Environment(\.dismiss) private var dismiss

    private var included: [DeviceMediaItem.ID] {
        review.items.map(\.item.id).filter { !excluded.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(review.summary, systemImage: "sparkles")
                .font(.headline)
            if review.items.isEmpty {
                ContentUnavailableView("Nothing to Copy", systemImage: "checkmark.circle", description: Text("The AI did not pick any items."))
            } else {
                List(review.items, id: \.item.id) { entry in
                    Toggle(isOn: isIncluded(entry.item.id)) {
                        HStack(spacing: 10) {
                            PhoneThumbnail(phone: phone, item: entry.item)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.name)
                                Text(entry.reason.isEmpty ? (entry.item.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "") : entry.reason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
            if !review.rejected.isEmpty {
                DisclosureGroup("Skipped \(review.rejected.count) proposals") {
                    ForEach(review.rejected, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
            }
            HStack {
                Text("Copies go to “\(destinationName)”. Nothing on the phone changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy \(included.count) Items") {
                    onApply(included)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(included.isEmpty)
            }
        }
        .padding()
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 520)
    }

    private func isIncluded(_ id: DeviceMediaItem.ID) -> Binding<Bool> {
        Binding {
            !excluded.contains(id)
        } set: { isOn in
            if isOn { excluded.remove(id) } else { excluded.insert(id) }
        }
    }
}
