import SwiftUI

/// Settings that belong together, set into a panel. Rows are separated automatically
struct Well<Content: View>: View {
    @Environment(\.palette) private var palette
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.tile).padding(.leading, 12) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { palette.hairline.frame(height: 1).padding(.leading, 12) }
                    }
                }
            }
            .concentric(gap: 10, fill: palette.well)
        }
    }
}

/// A label on the left, a native control on the right
struct Row<Control: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).font(.system(size: 15)).frame(width: 24).foregroundStyle(palette.secondary) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.detail).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 16)
            control
        }
        .font(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    var isAvailable = true
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, detail: detail) { Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            .disabled(!isAvailable)
    }
}
