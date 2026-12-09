import SwiftUI

struct BlogRow: View {
    let blog: Blog
    let draftCount: Int

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "book.closed.fill")
                .font(.title2)
                .foregroundStyle(.teal)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(blog.displayName).font(.headline).foregroundStyle(.primary)
                Text(blog.fullName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if blog.archived {
                    Label("Archived", systemImage: "archivebox").font(.caption).foregroundStyle(.orange)
                }
                if draftCount > 0 {
                    Text("\(draftCount) draft\(draftCount == 1 ? "" : "s") on this device")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
