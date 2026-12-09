import Foundation

protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    let session: URLSession
    init(session: URLSession = .shared) { self.session = session }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw AppError.message("GitHub returned an invalid response.")
        }
        return (data, response)
    }
}

struct GitHubAPIError: LocalizedError, Sendable {
    let status: Int
    let message: String
    var errorDescription: String? {
        if status == 401 { return "Your GitHub session is no longer valid. Sign in again in Settings. Your drafts are still on this device." }
        if status == 403 { return "GitHub denied this request. Check your repository permissions or API rate limit. \(message)" }
        return "\(message) (GitHub \(status))"
    }
}

struct GitTreeEntry: Decodable, Sendable {
    let path: String
    let type: String
    let sha: String
    let mode: String
}

struct RepositorySnapshot: Sendable {
    let headSHA: String
    let treeSHA: String
    let entries: [GitTreeEntry]
    var files: [String: String] {
        Dictionary(entries.filter { $0.type == "blob" }.map { ($0.path, $0.sha) }, uniquingKeysWith: { first, _ in first })
    }
}

struct PostListing: Sendable {
    let posts: [PublishedPost]
    let skippedPaths: [String]
}

struct RepositoryFile: Sendable {
    let content: String
    let sha: String
}

/// All repository writes add to a base tree and advance the branch without force.
struct GitHubClient: Sendable {
    let token: String
    let transport: any HTTPTransport
    init(token: String, transport: any HTTPTransport = URLSessionTransport()) {
        self.token = token
        self.transport = transport
    }

    func currentUser() async throws -> GitHubUser {
        try await request(["user"])
    }

    func blogs() async throws -> [Blog] {
        var blogs: [Blog] = []
        var page = 1
        while true {
            try Task.checkCancellation()
            let batch: [Blog] = try await request(["user", "repos"], query: [
                URLQueryItem(name: "affiliation", value: "owner"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "page", value: String(page))
            ])
            blogs.append(contentsOf: batch.filter { $0.name.hasSuffix(Blog.suffix) })
            if batch.count < 100 { break }
            page += 1
        }
        return blogs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func createBlog(name: String) async throws -> Blog {
        guard name.hasSuffix(Blog.suffix), name.count > Blog.suffix.count, name.count <= 100 else {
            throw AppError.message("Enter a blog name of up to 91 characters before the -git2blog suffix.")
        }
        struct Body: Encodable {
            let name: String
            let description = "A blog managed with Git2Blog. Posts live in main/ and optional Markdown papers in papers/."
            let auto_init = true
            let `private` = false
            let has_issues = false
            let has_wiki = false
        }
        return try await request(["user", "repos"], method: "POST", body: JSONEncoder().encode(Body(name: name)))
    }

    func initializeFolders(in blog: Blog) async throws {
        // Git does not store empty folders. Placeholders are ignored when listing posts.
        var snapshot: RepositorySnapshot?
        for attempt in 0..<4 {
            do {
                snapshot = try await self.snapshot(blog)
                break
            } catch let error as GitHubAPIError where [404, 409].contains(error.status) && attempt < 3 {
                try await Task.sleep(for: .seconds(attempt + 1))
            }
        }
        guard let snapshot else { throw AppError.message("The new repository is still initializing. You can publish once GitHub finishes preparing it.") }
        let files = [FileWrite(path: "main/.gitkeep", content: ""), FileWrite(path: "papers/.gitkeep", content: "")]
        _ = try await commit(files, in: blog, snapshot: snapshot, message: "Set up blog folders")
    }

    func snapshot(_ blog: Blog) async throws -> RepositorySnapshot {
        let reference: ReferenceResponse = try await request(repo(blog) + ["git", "ref", "heads", blog.defaultBranch])
        let commit: CommitResponse = try await request(repo(blog) + ["git", "commits", reference.object.sha])
        let tree = try await tree(blog, sha: commit.tree.sha)
        return RepositorySnapshot(headSHA: reference.object.sha, treeSHA: tree.sha, entries: tree.tree)
    }

    func posts(in blog: Blog) async throws -> PostListing {
        let snapshot = try await snapshot(blog)
        let files = snapshot.entries.filter { $0.type == "blob" && $0.mode != "120000" && BlogPaths.isPost($0.path) }
        var posts: [PublishedPost] = []
        var skipped: [String] = []
        for file in files {
            try Task.checkCancellation()
            let content = try await blob(in: blog, sha: file.sha)
            if let post = try? JSONDecoder().decode(CorePost.self, from: Data(content.utf8)) {
                posts.append(PublishedPost(path: file.path, sha: file.sha, commitSHA: snapshot.headSHA, post: post))
            } else {
                skipped.append(file.path)
            }
        }
        return PostListing(posts: posts.sorted { ($0.post.publicationDate ?? .distantPast) > ($1.post.publicationDate ?? .distantPast) }, skippedPaths: skipped.sorted())
    }

    func paper(in blog: Blog, path: String, commit: String) async throws -> RepositoryFile {
        guard BlogPaths.isPaper(path) else { throw AppError.message("This post's paper must be a Markdown file inside papers/.") }
        let file: ContentResponse = try await request(repo(blog) + ["contents"] + path.components(separatedBy: "/"), query: [URLQueryItem(name: "ref", value: commit)])
        return RepositoryFile(content: try decodeBase64(file.content, encoding: file.encoding), sha: file.sha)
    }

    func publish(_ draft: Draft, to blog: Blog) async throws -> PublishedPost {
        try draft.validate()
        guard !blog.archived else { throw AppError.message("This repository is archived. Unarchive it on GitHub before publishing.") }
        guard draft.blogID == blog.id, let plan = draft.publication,
              BlogPaths.isPost(plan.postPath), BlogPaths.isPaper(plan.paperPath) else {
            throw AppError.message("The draft's destination is invalid.")
        }
        let post = try draft.corePost()
        var writes = [FileWrite(path: plan.postPath, content: try post.json())]
        if draft.includesPaper { writes.append(FileWrite(path: plan.paperPath, content: draft.markdown)) }
        let snapshot = try await snapshot(blog)
        let existing = snapshot.files

        // A response can be lost after GitHub accepts a commit. Retrying must not duplicate a post.
        var alreadyPublished = true
        for file in writes {
            guard let sha = existing[file.path] else { alreadyPublished = false; break }
            if try await blob(in: blog, sha: sha) != file.content { alreadyPublished = false; break }
        }
        if alreadyPublished, let sha = existing[plan.postPath] {
            return PublishedPost(path: plan.postPath, sha: sha, commitSHA: snapshot.headSHA, post: post)
        }

        if draft.originalPostPath != nil {
            guard existing[plan.postPath] == draft.originalPostSHA else {
                throw AppError.message("This post changed on GitHub after you created the draft. Your draft is safe. Refresh posts and review the current published version before trying again.")
            }
        } else if existing[plan.postPath] != nil {
            throw AppError.message("A different post already uses this timestamp. Your draft is safe; create a new draft with this content to publish separately.")
        }
        if draft.includesPaper {
            let expected = draft.originalPaperPath == plan.paperPath ? draft.originalPaperSHA : nil
            guard existing[plan.paperPath] == expected else {
                throw AppError.message("The paper changed on GitHub after this draft was created. Your local draft has been kept; review the published paper before continuing.")
            }
        }

        let result = try await commit(writes, in: blog, snapshot: snapshot,
                                      message: "\(draft.isEditingPublished ? "Update" : "Publish") post: \(post.title)")
        guard let sha = result.files[plan.postPath] else { throw AppError.message("GitHub's commit did not contain the post. Your draft has been kept.") }
        return PublishedPost(path: plan.postPath, sha: sha, commitSHA: result.headSHA, post: post)
    }

    private struct FileWrite: Encodable {
        let path: String
        let content: String
        let mode = "100644"
        let type = "blob"
    }

    private func commit(_ files: [FileWrite], in blog: Blog, snapshot: RepositorySnapshot, message: String) async throws -> RepositorySnapshot {
        struct TreeBody: Encodable { let base_tree: String; let tree: [FileWrite] }
        struct CommitBody: Encodable { let message: String; let tree: String; let parents: [String] }
        struct RefBody: Encodable { let sha: String; let force = false }
        let newTree: TreeResponse = try await request(repo(blog) + ["git", "trees"], method: "POST",
                                                      body: JSONEncoder().encode(TreeBody(base_tree: snapshot.treeSHA, tree: files)))
        let completeTree = try await tree(blog, sha: newTree.sha)
        let newCommit: CommitResponse = try await request(repo(blog) + ["git", "commits"], method: "POST",
                                                          body: JSONEncoder().encode(CommitBody(message: message, tree: newTree.sha, parents: [snapshot.headSHA])))
        do {
            let _: ReferenceResponse = try await request(repo(blog) + ["git", "refs", "heads", blog.defaultBranch], method: "PATCH",
                                                         body: JSONEncoder().encode(RefBody(sha: newCommit.sha)))
        } catch let error as GitHubAPIError where [409, 422].contains(error.status) {
            throw AppError.message("GitHub could not advance the branch. It may have changed or have branch protection enabled. Your draft is safe. Refresh and try again. \(error.message)")
        }
        return RepositorySnapshot(headSHA: newCommit.sha, treeSHA: newTree.sha, entries: completeTree.tree)
    }

    private func tree(_ blog: Blog, sha: String) async throws -> TreeResponse {
        let result: TreeResponse = try await request(repo(blog) + ["git", "trees", sha], query: [URLQueryItem(name: "recursive", value: "1")])
        guard result.truncated != true else { throw AppError.message("This repository is too large to list safely. No files were changed.") }
        return result
    }

    private func blob(in blog: Blog, sha: String) async throws -> String {
        let file: BlobResponse = try await request(repo(blog) + ["git", "blobs", sha])
        return try decodeBase64(file.content, encoding: file.encoding)
    }

    private func decodeBase64(_ content: String, encoding: String) throws -> String {
        guard encoding == "base64", let data = Data(base64Encoded: content, options: .ignoreUnknownCharacters),
              let text = String(data: data, encoding: .utf8) else {
            throw AppError.message("GitHub returned a file that could not be read as UTF-8 text.")
        }
        return text
    }

    private func repo(_ blog: Blog) -> [String] { ["repos", blog.owner.login, blog.name] }

    private func request<Response: Decodable>(_ path: [String], method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil) async throws -> Response {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        let encodedPath = try path.map { component in
            guard let encoded = component.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw AppError.message("The GitHub request path could not be encoded.")
            }
            return encoded
        }.joined(separator: "/")
        guard var components = URLComponents(string: "https://api.github.com/" + encodedPath) else {
            throw AppError.message("The GitHub request address is invalid.")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw AppError.message("The GitHub request address is invalid.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Git2Blog", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let details = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            let messages = [details?.message].compactMap { $0 }
                + (details?.errors?.map { $0.message ?? "\($0.field ?? "repository"): \($0.code ?? "invalid")" } ?? [])
            let message = messages.joined(separator: " ")
            throw GitHubAPIError(status: response.statusCode, message: message.isEmpty ? "The GitHub request failed." : message)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

private struct ObjectResponse: Decodable { let sha: String }
private struct ReferenceResponse: Decodable { let object: ObjectResponse }
private struct CommitResponse: Decodable { let sha: String; let tree: ObjectResponse }
private struct TreeResponse: Decodable { let sha: String; let tree: [GitTreeEntry]; let truncated: Bool? }
private struct BlobResponse: Decodable { let content: String; let encoding: String }
private struct ContentResponse: Decodable { let sha: String; let content: String; let encoding: String }
private struct ErrorResponse: Decodable {
    let message: String
    let errors: [Detail]?
    struct Detail: Decodable { let message: String?; let field: String?; let code: String? }
}
