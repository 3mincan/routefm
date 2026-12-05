import SwiftUI

/// A sheet with a title, content, optional footer and Cancel / confirm buttons: a fixed-width panel on
/// the Mac, a navigation page with toolbar buttons on iPhone and iPad.
struct FormSheet<Content: View, Footer: View>: View {
    let title: String
    let confirmTitle: String
    var confirmRole: ButtonRole?
    var canConfirm = true
    var width: CGFloat = 520
    let onConfirm: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
            footer
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, role: confirmRole, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding()
        .frame(width: width)
        #else
        NavigationStack {
            // The footer sits below the content rather than in a safe-area inset: the content's list is
            // inside a stack, so it would scroll on under a transparent footer.
            VStack(spacing: 8) {
                content
                if Footer.self != EmptyView.self {
                    footer
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle, role: confirmRole, action: onConfirm)
                        .disabled(!canConfirm)
                }
            }
        }
        #endif
    }
}

extension FormSheet where Footer == EmptyView {
    init(title: String, confirmTitle: String, confirmRole: ButtonRole? = nil, canConfirm: Bool = true, width: CGFloat = 520,
         onConfirm: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, confirmTitle: confirmTitle, confirmRole: confirmRole, canConfirm: canConfirm, width: width,
                  onConfirm: onConfirm, content: content, footer: { EmptyView() })
    }
}

extension View {
    /// Host names, URLs and user names: no autocapitalization or autocorrection on iOS.
    func urlField() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        #else
        self
        #endif
    }

    /// User names and keys: no autocapitalization or autocorrection on iOS.
    func plainField() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        self
        #endif
    }
}
