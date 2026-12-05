import SwiftUI

/// The themes as small previews of a two-pane window, in a grid.
struct ThemePicker: View {
    @Binding var selection: AppTheme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 14) {
            ForEach(AppTheme.allCases) { theme in
                Button {
                    selection = theme
                } label: {
                    VStack(spacing: 6) {
                        ThemeSwatch(theme: theme)
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(selection == theme ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                                  lineWidth: selection == theme ? 3 : 1)
                            }
                        Text(theme.title)
                            .font(.callout)
                            .fontWeight(selection == theme ? .semibold : .regular)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == theme ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// A miniature window in a theme's colors: tab bar, two panes of rows, one selected.
private struct ThemeSwatch: View {
    let theme: AppTheme

    var body: some View {
        Group {
            if let palette = theme.palette {
                window(palette)
            } else {
                // System: half light, half dark.
                HStack(spacing: 0) {
                    window(.light).frame(width: 52, alignment: .leading).clipped()
                    window(.dark).frame(width: 52, alignment: .trailing).clipped()
                }
            }
        }
        .frame(width: 104, height: 68)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private func window(_ palette: ThemePalette) -> some View {
        VStack(spacing: 0) {
            palette.chrome.color.frame(height: 12)
            HStack(spacing: 2) {
                pane(palette, selectedRow: 1)
                pane(palette, selectedRow: nil)
            }
            .padding(3)
        }
        .frame(width: 104, height: 68)
        .background(palette.background.color)
    }

    private func pane(_ palette: ThemePalette, selectedRow: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<4) { row in
                let selected = row == selectedRow
                Capsule()
                    .fill(selected ? palette.selectionText.color : (row == 0 ? palette.text : palette.secondaryText).color)
                    .frame(width: row.isMultiple(of: 2) ? 30 : 22, height: 4)
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity, minHeight: 9, alignment: .leading)
                    .background(selected ? palette.accent.color : .clear, in: .rect(cornerRadius: 2))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
