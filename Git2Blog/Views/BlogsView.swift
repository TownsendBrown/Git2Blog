import SwiftUI

struct BlogsView: View {
    let controller: LibraryController
    let onConnect: () -> Void
    let onSelect: (Blog) -> Void
    @State private var showingCreate = false

    var body: some View {
        NavigationStack {
            Group {
                if controller.user == nil {
                    AccountRequiredView(onConnect: onConnect)
                } else {
                    List(controller.blogs) { blog in
                        Button { onSelect(blog) } label: {
                            BlogRow(blog: blog, draftCount: controller.draftCount(in: blog))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Link("View on GitHub", destination: blog.htmlURL) }
                    }
                    .refreshable { await controller.refreshBlogs() }
                    .overlay {
                        if controller.blogs.isEmpty {
                            if controller.isRefreshingBlogs {
                                ProgressView("Looking for your blogs…")
                            } else {
                                ContentUnavailableView {
                                    Label("A home for your writing", systemImage: "books.vertical")
                                } description: {
                                    Text("Create a blog to start writing. Your words live in your own GitHub repository.")
                                } actions: {
                                    Button("Create a Blog") { showingCreate = true }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(!controller.canSaveLocally)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Blogs")
            .safeAreaInset(edge: .top, spacing: 0) {
                if let error = controller.errorMessage {
                    MessageBanner(text: error, isError: true) { controller.errorMessage = nil }
                } else if let notice = controller.notice {
                    MessageBanner(text: notice) { controller.notice = nil }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await controller.refreshBlogs() } } label: {
                        Label("Refresh Blogs", systemImage: "arrow.clockwise")
                    }
                    .disabled(controller.user == nil || controller.isRefreshingBlogs || controller.isCreatingBlog)
                    Button { showingCreate = true } label: { Label("New Blog", systemImage: "plus") }
                        .disabled(controller.user == nil || !controller.canSaveLocally || controller.isCreatingBlog)
                }
            }
            .sheet(isPresented: $showingCreate) {
                CreateBlogView(controller: controller) {
                    if let blog = controller.selectedBlog { onSelect(blog) }
                }
                .presentationDetents([.large])
            }
        }
    }
}
