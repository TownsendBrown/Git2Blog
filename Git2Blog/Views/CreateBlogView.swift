import SwiftUI

struct CreateBlogView: View {
    let controller: LibraryController
    let onCreate: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var isNameFocused: Bool

    private var repositoryName: String { Blog.repositoryName(from: name) }

    var body: some View {
        NavigationStack {
            Form {
                if let error = controller.errorMessage {
                    Section { MessageBanner(text: error, isError: true) { controller.errorMessage = nil } }
                }
                Section("Blog name") {
                    TextField("e.g. field notes", text: $name)
                        .autocorrectionDisabled()
                        .focused($isNameFocused)
                        .submitLabel(.done)
                        .onSubmit(create)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("GitHub repository").foregroundStyle(.secondary)
                        Text(repositoryName.isEmpty ? "<name>-git2blog" : repositoryName).textSelection(.enabled)
                    }
                    .font(.callout)
                }
                Section {
                    Label("Created in @\(controller.user?.login ?? "")", systemImage: "person.crop.circle")
                    Label("Public GitHub repository", systemImage: "globe")
                    Text("Write posts here and publish them to GitHub when you’re ready.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if controller.isCreatingBlog { Section { ProgressView("Creating your blog…") } }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("New Blog")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(controller.isCreatingBlog)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(repositoryName.isEmpty || repositoryName.count > 100 || controller.isCreatingBlog)
                }
            }
            .interactiveDismissDisabled(controller.isCreatingBlog)
            #if os(macOS)
            .frame(minWidth: 440, idealWidth: 520, minHeight: 440)
            #endif
        }
    }

    private func create() {
        guard !repositoryName.isEmpty, repositoryName.count <= 100, !controller.isCreatingBlog else { return }
        isNameFocused = false
        Task {
            if await controller.createBlog(name: name) {
                dismiss()
                onCreate()
            }
        }
    }
}
