import SwiftUI

struct PostsView: View {
    @Bindable var controller: LibraryController
    let onConnect: () -> Void
    let onManageBlogs: () -> Void
    @State private var editingDraft: Draft?
    @State private var openingPost = false
    @State private var deletingDraft: Draft?

    var body: some View {
        NavigationStack {
            Group {
                if controller.user == nil {
                    AccountRequiredView(onConnect: onConnect)
                } else if controller.blogs.isEmpty {
                    if controller.isRefreshingBlogs {
                        ProgressView("Looking for your blogs…")
                    } else {
                        ContentUnavailableView {
                            Label("A home for your posts", systemImage: "book.closed")
                        } description: {
                            Text("Create a blog to start writing.")
                        } actions: {
                            Button("Manage Blogs", action: onManageBlogs).buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        blogSelector
                        List {
                            if !controller.selectedDrafts.isEmpty {
                                Section("Drafts · on this device") {
                                    ForEach(controller.selectedDrafts) { draft in
                                        Button { editingDraft = draft } label: {
                                            PostRow(title: draft.displayTitle,
                                                    subtitle: draft.isEditingPublished ? "Editing a published post" : "Saved on this device",
                                                    date: draft.updatedAt, isDraft: true, hasPaper: draft.includesPaper)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("Delete Draft", role: .destructive) { deletingDraft = draft }
                                        }
                                        .swipeActions {
                                            Button("Delete", role: .destructive) { deletingDraft = draft }
                                        }
                                    }
                                }
                            }
                            if !controller.selectedPosts.isEmpty {
                                Section("Published") {
                                    ForEach(controller.selectedPosts) { post in
                                        Button { edit(post) } label: {
                                            PostRow(title: post.post.title, subtitle: "Edit as a local draft",
                                                    date: post.post.publicationDate, isDraft: false, hasPaper: !post.post.paper.isEmpty)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(openingPost)
                                    }
                                }
                            }
                        }
                        .refreshable { await refresh() }
                        .overlay {
                            if controller.selectedDrafts.isEmpty && controller.selectedPosts.isEmpty {
                                if controller.isLoadingSelectedPosts {
                                    ProgressView("Loading posts…")
                                } else {
                                    ContentUnavailableView {
                                        Label("Start with a thought", systemImage: "square.and.pencil")
                                    } description: {
                                        Text("Write a post and publish when you’re ready. Drafts stay on this device.")
                                    } actions: {
                                        Button("New Post", action: newPost)
                                            .buttonStyle(.borderedProminent)
                                            .disabled(!controller.canCreatePost)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Posts")
            .safeAreaInset(edge: .top, spacing: 0) {
                if let error = controller.errorMessage {
                    MessageBanner(text: error, isError: true) { controller.errorMessage = nil }
                } else if let notice = controller.notice {
                    MessageBanner(text: notice) { controller.notice = nil }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await refresh() } } label: { Label("Refresh Posts", systemImage: "arrow.clockwise") }
                        .disabled(controller.selectedBlog == nil || controller.isLoadingSelectedPosts)
                    Button(action: newPost) { Label("New Post", systemImage: "plus") }
                        .disabled(!controller.canCreatePost)
                }
            }
            .task(id: controller.selectedBlogID) { await refresh() }
            .sheet(item: $editingDraft) { draft in
                PostEditorView(draft: draft, library: controller)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .confirmationDialog("Delete this local draft?", isPresented: Binding(
                get: { deletingDraft != nil },
                set: { if !$0 { deletingDraft = nil } }
            )) {
                Button("Delete Draft", role: .destructive, action: deleteDraft)
            } message: {
                Text("The published post on GitHub will stay as it is.")
            }
            .overlay {
                if openingPost {
                    ProgressView("Preparing a local draft…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var blogSelector: some View {
        HStack(spacing: 12) {
            Image(systemName: "book.closed").foregroundStyle(.teal).accessibilityHidden(true)
            Picker("Blog", selection: $controller.selectedBlogID) {
                ForEach(controller.blogs) { blog in
                    Text(blog.displayName).tag(Optional(blog.id))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("blogSelector")
            Spacer(minLength: 0)
            if controller.isLoadingSelectedPosts { ProgressView().controlSize(.small) }
        }
        .frame(minHeight: 44)
        .padding(.horizontal)
        .padding(.vertical, 4)
        .background(.teal.opacity(0.04))
    }

    private func refresh() async {
        if let blog = controller.selectedBlog { await controller.refreshPosts(in: blog) }
    }

    private func newPost() {
        editingDraft = controller.newDraft()
    }

    private func deleteDraft() {
        guard let draft = deletingDraft else { return }
        do {
            try controller.deleteDraft(draft)
        } catch {
            controller.report(error)
        }
        deletingDraft = nil
    }

    private func edit(_ post: PublishedPost) {
        guard let blog = controller.selectedBlog, !openingPost else { return }
        openingPost = true
        Task {
            editingDraft = await controller.edit(post, in: blog)
            openingPost = false
        }
    }
}
