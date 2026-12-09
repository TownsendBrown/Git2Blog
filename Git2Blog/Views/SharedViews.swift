import SwiftUI

struct MessageBanner: View {
    let text: String
    var isError = false
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Color.orange : Color.teal)
                .padding(.top, 12)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss message")
            }
        }
        .padding(.leading)
        .padding(.trailing, 4)
        .background((isError ? Color.orange : Color.teal).opacity(0.09))
    }
}

struct AccountRequiredView: View {
    let onConnect: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Your blog starts here", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            Text("Connect GitHub to create a blog, write posts, and keep your words in your own repository.")
        } actions: {
            Button("Connect GitHub", action: onConnect)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

struct StatusLabel: View {
    let isDraft: Bool

    var body: some View {
        Text(isDraft ? "Draft" : "Published")
            .font(.caption.weight(.medium))
            .foregroundStyle(isDraft ? Color.orange : Color.teal)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background((isDraft ? Color.orange : Color.teal).opacity(0.12), in: Capsule())
    }
}
