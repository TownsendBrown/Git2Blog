import SwiftUI

struct PostRow: View {
    let title: String
    let subtitle: String
    let date: Date?
    let isDraft: Bool
    let hasPaper: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.primary).lineLimit(3)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { metadata }
                VStack(alignment: .leading, spacing: 6) { metadata }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var metadata: some View {
        StatusLabel(isDraft: isDraft)
        if hasPaper { Label("Paper", systemImage: "doc.text").font(.caption).foregroundStyle(.secondary) }
        if let date {
            Text(date, format: .dateTime.month(.abbreviated).day()).font(.caption).foregroundStyle(.secondary)
        }
    }
}

#Preview("Post on a phone") {
    List {
        PostRow(title: "A thought worth keeping", subtitle: "Saved on this device", date: .now, isDraft: true, hasPaper: true)
        PostRow(title: "A longer title that should wrap comfortably on a small screen", subtitle: "Edit as a local draft", date: .now, isDraft: false, hasPaper: false)
    }
}
