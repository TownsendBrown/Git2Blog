import Foundation
import Observation

/// Coordinates account-scoped models, disk storage, and GitHub operations.
@MainActor @Observable
final class LibraryController {
    private(set) var user: GitHubUser?
    private(set) var library = AccountLibrary()
    private(set) var canSaveLocally = true
    private(set) var isRefreshingBlogs = false
    private(set) var isCreatingBlog = false
    private(set) var isPublishing = false
    private(set) var loadingPosts: Set<Int64> = []
    var errorMessage: String?
    var notice: String?
    var selectedBlogID: Int64? {
        didSet {
            guard let accountID = user?.id else { return }
            preferences.set(selectedBlogID.map(String.init), forKey: "selectedBlog.\(accountID)")
        }
    }

    @ObservationIgnored private let account: SessionController
    @ObservationIgnored private let storage: any LibraryStoring
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var postRevisions: [Int64: Int] = [:]

    init(account: SessionController, storage: any LibraryStoring, preferences: UserDefaults) {
        self.account = account
        self.storage = storage
        self.preferences = preferences
    }

    var blogs: [Blog] { library.blogs }
    var draftCount: Int { library.drafts.count }
    var isBusy: Bool { isPublishing || isCreatingBlog }
    var selectedBlog: Blog? { blogs.first { $0.id == selectedBlogID } }
    var canCreatePost: Bool { canSaveLocally && selectedBlog?.archived == false }
    var isLoadingSelectedPosts: Bool {
        guard let id = selectedBlogID else { return false }
        return loadingPosts.contains(id)
    }
    var selectedPosts: [PublishedPost] {
        guard let id = selectedBlogID else { return [] }
        return library.posts[String(id)] ?? []
    }
    var selectedDrafts: [Draft] {
        library.drafts.filter { $0.blogID == selectedBlogID }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func draftCount(in blog: Blog) -> Int {
        library.drafts.filter { $0.blogID == blog.id }.count
    }

    func blog(for draft: Draft) -> Blog? {
        blogs.first { $0.id == draft.blogID }
    }

    func activate(_ user: GitHubUser?) {
        generation = UUID()
        postRevisions = [:]
        self.user = user
        library = AccountLibrary()
        loadingPosts = []
        isRefreshingBlogs = false
        errorMessage = nil
        notice = nil
        canSaveLocally = true
        guard let user else {
            selectedBlogID = nil
            return
        }
        do {
            library = try storage.load(accountID: user.id)
        } catch {
            canSaveLocally = false
            errorMessage = "The on-device library could not be read. It has not been overwritten. \(error.localizedDescription)"
        }
        let savedID = preferences.string(forKey: "selectedBlog.\(user.id)").flatMap(Int64.init)
        selectedBlogID = blogs.first(where: { $0.id == savedID })?.id ?? blogs.first?.id
    }

    func refreshBlogs() async {
        guard user != nil, !isRefreshingBlogs else { return }
        let requestGeneration = generation
        isRefreshingBlogs = true
        defer {
            if generation == requestGeneration { isRefreshingBlogs = false }
        }
        do {
            let client = try await account.authenticatedClient()
            let blogs = try await client.blogs()
            guard generation == requestGeneration else { return }
            var next = library
            next.blogs = blogs
            try persist(next)
            if !blogs.contains(where: { $0.id == selectedBlogID }) {
                selectedBlogID = blogs.first?.id
            }
        } catch {
            if generation == requestGeneration { report(error) }
        }
    }

    func createBlog(name: String) async -> Bool {
        guard user != nil, !isCreatingBlog else { return false }
        let requestGeneration = generation
        isCreatingBlog = true
        errorMessage = nil
        defer { isCreatingBlog = false }
        do {
            guard canSaveLocally else { throw storageError }
            let client = try await account.authenticatedClient()
            let blog = try await client.createBlog(name: Blog.repositoryName(from: name))
            guard generation == requestGeneration else { return false }
            var next = library
            next.blogs.append(blog)
            next.blogs.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            // Keep a remotely created repository visible even if the local cache cannot be saved.
            do {
                try persist(next)
            } catch {
                library = next
                report(AppError.message("The blog was created, but its local cache could not be saved. \(error.localizedDescription)"))
            }
            selectedBlogID = blog.id
            do {
                try await client.initializeFolders(in: blog)
                notice = "Created \(blog.displayName). You can write your first post."
            } catch {
                errorMessage = "The blog was created. Folder setup could not finish; publishing will create the folders it needs. \(error.localizedDescription)"
            }
            return true
        } catch {
            if generation == requestGeneration { report(error) }
            return false
        }
    }

    func refreshPosts(in blog: Blog) async {
        guard user != nil, !loadingPosts.contains(blog.id) else { return }
        let requestGeneration = generation
        let revision = postRevisions[blog.id, default: 0]
        loadingPosts.insert(blog.id)
        defer {
            if generation == requestGeneration { loadingPosts.remove(blog.id) }
        }
        do {
            let client = try await account.authenticatedClient()
            let result = try await client.posts(in: blog)
            guard generation == requestGeneration, postRevisions[blog.id, default: 0] == revision else { return }
            var next = library
            next.posts[String(blog.id)] = result.posts
            try persist(next)
            if !result.skippedPaths.isEmpty {
                errorMessage = "Some files do not match the blog post format and were skipped: \(result.skippedPaths.joined(separator: ", "))."
            }
        } catch {
            if generation == requestGeneration { report(error) }
        }
    }

    func newDraft() -> Draft? {
        guard let accountID = user?.id, let blog = selectedBlog, canCreatePost else { return nil }
        do {
            let draft = Draft(accountID: accountID, blogID: blog.id)
            try saveDraft(draft)
            return draft
        } catch {
            report(error)
            return nil
        }
    }

    func saveDraft(_ draft: Draft) throws {
        guard draft.accountID == user?.id, blog(for: draft) != nil else {
            throw AppError.message("Sign in to the account and blog that own this draft.")
        }
        var next = library
        next.save(draft)
        try persist(next)
    }

    func deleteDraft(_ draft: Draft) throws {
        guard !isPublishing, draft.accountID == user?.id else {
            throw AppError.message("This draft cannot be deleted right now.")
        }
        var next = library
        next.drafts.removeAll { $0.id == draft.id }
        try persist(next)
    }

    func edit(_ published: PublishedPost, in blog: Blog) async -> Draft? {
        guard let accountID = user?.id else { return nil }
        let requestGeneration = generation
        if let existing = library.drafts.first(where: { $0.blogID == blog.id && $0.originalPostPath == published.path }) {
            return existing
        }
        do {
            var draft = Draft(editing: published, accountID: accountID, blogID: blog.id)
            if !published.post.paper.isEmpty {
                let client = try await account.authenticatedClient()
                let paper = try await client.paper(in: blog, path: published.post.paper, commit: published.commitSHA)
                draft.includesPaper = true
                draft.markdown = paper.content
                draft.originalPaperPath = published.post.paper
                draft.originalPaperSHA = paper.sha
            }
            guard generation == requestGeneration else { return nil }
            try saveDraft(draft)
            return draft
        } catch {
            if generation == requestGeneration { report(error) }
            return nil
        }
    }

    func publish(draftID: UUID) async throws {
        guard let accountID = user?.id, !isPublishing,
              var draft = library.drafts.first(where: { $0.id == draftID && $0.accountID == accountID }),
              let blog = blog(for: draft) else {
            throw AppError.message("The draft is unavailable for this account.")
        }
        isPublishing = true
        let requestGeneration = generation
        defer { isPublishing = false }
        var uploaded = false
        do {
            try draft.validate()
            draft.prepareForPublication()
            try saveDraft(draft)
            let client = try await account.authenticatedClient()
            let post = try await client.publish(draft, to: blog)
            uploaded = true
            guard generation == requestGeneration else { throw CancellationError() }
            postRevisions[blog.id, default: 0] += 1
            var next = library
            next.recordPublication(post, replacing: draft)
            try persist(next)
            notice = "Published “\(post.post.title)” to \(blog.displayName)."
        } catch {
            guard generation == requestGeneration else { throw CancellationError() }
            let message = uploaded
                ? "The post was published on GitHub, but the local library could not be updated. Your draft is kept. Retrying will check the published files."
                : "Your draft is kept on this device."
            throw AppError.message("\(error.localizedDescription) \(message)")
        }
    }

    func report(_ error: Error) {
        guard !error.isCancelledRequest else { return }
        errorMessage = error.localizedDescription
    }

    private var storageError: AppError {
        .message("The local library is unavailable. Restart the app after checking device storage. Your saved files have not been overwritten.")
    }

    private func persist(_ next: AccountLibrary) throws {
        guard canSaveLocally, let accountID = user?.id else { throw storageError }
        try storage.save(next, accountID: accountID)
        library = next
    }
}
