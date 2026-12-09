import SwiftUI

struct PostEditorView: View {
    @State private var controller: PostEditorController
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case links
        case body
        case paper
    }

    init(draft: Draft, library: LibraryController) {
        _controller = State(initialValue: PostEditorController(draft: draft, library: library))
    }

    var body: some View {
        @Bindable var controller = controller
        NavigationStack {
            Form {
                if let error = controller.errorMessage {
                    Section { MessageBanner(text: error, isError: true) { controller.errorMessage = nil } }
                }
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            StatusLabel(isDraft: true)
                            Spacer()
                            saveStatus
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            StatusLabel(isDraft: true)
                            saveStatus
                        }
                    }
                    Text(controller.blogName).font(.caption).foregroundStyle(.secondary)
                } footer: {
                    if controller.draft.isEditingPublished {
                        Text("Publishing this draft updates its original post on GitHub.")
                    }
                }
                Section("Post") {
                    TextField("Title", text: $controller.draft.title, axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .focused($focusedField, equals: .title)
                        .accessibilityIdentifier("postTitle")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Links (optional)").font(.subheadline).foregroundStyle(.secondary)
                        TextField("https://example.com\nOne link per line", text: $controller.draft.linksText, axis: .vertical)
                            .lineLimit(2...5)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .links)
                            #if os(iOS)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            #endif
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Body").font(.subheadline).foregroundStyle(.secondary)
                        TextEditor(text: $controller.draft.body)
                            .frame(minHeight: 160)
                            .focused($focusedField, equals: .body)
                            .accessibilityLabel("Post body")
                            .accessibilityIdentifier("postBody")
                    }
                }
                Section {
                    Toggle("Add a paper", isOn: $controller.draft.includesPaper)
                    if controller.draft.includesPaper {
                        TextEditor(text: $controller.draft.markdown)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 220)
                            .focused($focusedField, equals: .paper)
                            .accessibilityLabel("Paper Markdown")
                            .accessibilityIdentifier("paperMarkdown")
                    }
                } header: {
                    Text("Paper (optional)")
                } footer: {
                    Text("A paper is a longer Markdown document linked to this post.")
                }
                Section {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label("Delete Local Draft", systemImage: "trash")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .disabled(controller.isPublishing)
            .navigationTitle(controller.draft.isEditingPublished ? "Edit Post" : "New Post")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        focusedField = nil
                        if controller.save() { dismiss() }
                    }
                    .disabled(controller.isPublishing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        focusedField = nil
                        Task { if await controller.publish() { dismiss() } }
                    } label: {
                        if controller.isPublishing { ProgressView().controlSize(.small) }
                        else { Text("Publish") }
                    }
                    .disabled(!controller.canPublish)
                }
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { focusedField = nil }
                }
                #endif
            }
            .interactiveDismissDisabled(controller.isPublishing || controller.saveFailed)
            .confirmationDialog("Delete this local draft?", isPresented: $confirmingDelete) {
                Button("Delete Draft", role: .destructive) {
                    focusedField = nil
                    if controller.deleteDraft() { dismiss() }
                }
            } message: {
                Text("Any published version stays on GitHub.")
            }
            #if os(macOS)
            .frame(minWidth: 500, idealWidth: 640, minHeight: 560, idealHeight: 720)
            #endif
        }
    }

    private var saveStatus: some View {
        Label(controller.saveFailed ? "Could not save" : "Saved on this device",
              systemImage: controller.saveFailed ? "exclamationmark.circle" : "internaldrive")
            .font(.caption)
            .foregroundStyle(controller.saveFailed ? Color.orange : Color.secondary)
    }
}
