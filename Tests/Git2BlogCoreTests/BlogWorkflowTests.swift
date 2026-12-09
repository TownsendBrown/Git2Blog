import XCTest
@testable import Git2BlogCore

final class BlogWorkflowTests: XCTestCase {
    func testDraftsSurviveRelaunchAndAreSeparatedByAccount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalStore(directory: directory)
        var draft = Draft(accountID: 7, blogID: 42)
        draft.title = "Local writing"
        draft.body = "Only on the device"
        draft.includesPaper = true
        draft.markdown = "# My paper\n\nStill a draft."
        let library = AccountLibrary(blogs: [try blog()], drafts: [draft])
        try store.save(library, accountID: 7)
        XCTAssertEqual(try LocalStore(directory: directory).load(accountID: 7), library)
        XCTAssertEqual(try store.load(accountID: 8), AccountLibrary())
    }

    func testCorruptLibraryIsReportedWithoutOverwritingIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("account-7.json")
        let original = Data("incomplete file".utf8)
        try original.write(to: file)
        XCTAssertThrowsError(try LocalStore(directory: directory).load(accountID: 7))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testCoreJSONMatchesExistingSchemaAndKeepsMarkdownSeparate() throws {
        var draft = validDraft()
        draft.linksText = " https://example.com \n\nhttps://swift.org\n"
        draft.includesPaper = true
        draft.markdown = "# A paper"
        draft.prepareForPublication(now: Date(timeIntervalSince1970: 1_700_000_000))
        let post = try draft.corePost()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(post.json().utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["date", "title", "links", "body", "paper"]))
        XCTAssertEqual(post.links, ["https://example.com", "https://swift.org"])
        XCTAssertTrue(post.paper.hasPrefix("papers/"))
        XCTAssertFalse(try post.json().contains("# A paper"))
        XCTAssertEqual(try JSONDecoder().decode(CorePost.self, from: Data(post.json().utf8)), post)
    }

    func testEditingKeepsOriginalDateAndPathsAndRejectsBadLinks() throws {
        var draft = validDraft()
        draft.originalDate = "2026-09-26T15:38:54Z"
        draft.originalPostPath = "main/2026-09-26-1538Z.json"
        draft.originalPaperPath = "papers/dailydriving.md"
        draft.includesPaper = true
        draft.markdown = "Edited paper"
        draft.prepareForPublication()
        XCTAssertEqual(try draft.corePost().date, draft.originalDate)
        XCTAssertEqual(draft.publication?.postPath, draft.originalPostPath)
        XCTAssertEqual(try draft.corePost().paper, "papers/dailydriving.md")
        draft.linksText = "javascript:alert(1)"
        XCTAssertThrowsError(try draft.validate())
        XCTAssertFalse(BlogPaths.isPaper("papers/../outside.md"))
        XCTAssertFalse(BlogPaths.isPost("main/post_template.json"))
        XCTAssertEqual(Blog.repositoryName(from: " My Travel Notes-git2blog "), "my-travel-notes-git2blog")
    }

    func testDiscoveryPaginatesBeforeFilteringBySuffix() async throws {
        var first = (0..<100).map { blogObject(name: "project-\($0)", id: Int64($0)) }
        first[15] = blogObject(name: "first-git2blog", id: 15)
        let transport = ScriptedTransport([
            Step("GET", "/user/repos", json: first, query: ["page": "1", "affiliation": "owner"]),
            Step("GET", "/user/repos", json: [blogObject(name: "second-git2blog", id: 200)], query: ["page": "2"])
        ])
        let result = try await GitHubClient(token: "test", transport: transport).blogs()
        XCTAssertEqual(result.map(\.name), ["first-git2blog", "second-git2blog"])
        await transport.assertFinished()
    }

    func testRepositoryCreationUsesSuffixAndInitializesRepository() async throws {
        let transport = ScriptedTransport([
            Step("POST", "/user/repos", json: blogObject(), check: { request in
                let body = try object(request)
                XCTAssertEqual(body["name"] as? String, "notes-git2blog")
                XCTAssertEqual(body["auto_init"] as? Bool, true)
                XCTAssertEqual(body["private"] as? Bool, false)
            })
        ])
        let created = try await GitHubClient(token: "test", transport: transport).createBlog(name: "notes-git2blog")
        XCTAssertEqual(created.name, "notes-git2blog")
        await transport.assertFinished()
    }

    func testPublishingWithoutPaperOnlyWritesJSON() async throws {
        try await assertPublication(includesPaper: false)
    }

    func testPublishingWithPaperWritesBothFilesInOneCommit() async throws {
        try await assertPublication(includesPaper: true)
    }

    func testChangedPublishedPostIsNeverOverwritten() async throws {
        var draft = validDraft()
        draft.originalPostPath = "main/original.json"
        draft.originalPostSHA = "original"
        draft.prepareForPublication()
        let transport = ScriptedTransport(snapshotSteps(entries: [entry("main/original.json", sha: "someone-elses-edit")]) + [
            Step("GET", "/git/blobs/someone-elses-edit", json: blob("Different content"))
        ])
        do {
            _ = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
            XCTFail("A conflicting post must not be overwritten")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed on GitHub")) }
        await transport.assertFinished()
    }

    func testEditingPublishedPairUpdatesOriginalPathsAndKeepsPublicationDate() async throws {
        var draft = validDraft()
        draft.originalPostPath = "main/2026-09-26-1538Z.json"
        draft.originalPostSHA = "original-post"
        draft.originalDate = "2026-09-26T15:38:54Z"
        draft.originalPaperPath = "papers/dailydriving.md"
        draft.originalPaperSHA = "original-paper"
        draft.includesPaper = true
        draft.markdown = "# Updated paper"
        draft.prepareForPublication()
        let entries = [entry(draft.originalPostPath!, sha: "original-post"), entry(draft.originalPaperPath!, sha: "original-paper")]
        // Replace the empty snapshot in the shared write script with the original files.
        let writes = try publicationSteps(draft: draft).dropFirst(3)
        let transport = ScriptedTransport(snapshotSteps(entries: entries) + [Step("GET", "/git/blobs/original-post", json: blob("Original JSON"))] + writes)
        let result = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
        XCTAssertEqual(result.path, draft.originalPostPath)
        XCTAssertEqual(result.post.paper, draft.originalPaperPath)
        XCTAssertEqual(result.post.date, draft.originalDate)
        await transport.assertFinished()
    }

    func testChangedPaperIsNeverOverwritten() async throws {
        var draft = validDraft()
        draft.originalPostPath = "main/original.json"
        draft.originalPostSHA = "original"
        draft.originalPaperPath = "papers/original.md"
        draft.originalPaperSHA = "original-paper"
        draft.includesPaper = true
        draft.markdown = "My paper edits"
        draft.prepareForPublication()
        let entries = [entry("main/original.json", sha: "original"), entry("papers/original.md", sha: "changed-paper")]
        let transport = ScriptedTransport(snapshotSteps(entries: entries) + [Step("GET", "/git/blobs/original", json: blob("Original JSON"))])
        do {
            _ = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
            XCTFail("A conflicting paper must not be overwritten")
        } catch { XCTAssertTrue(error.localizedDescription.contains("paper changed")) }
        await transport.assertFinished()
    }

    func testRetryAfterLostResponseRecognizesPublishedPairWithoutWritingAgain() async throws {
        var draft = validDraft()
        draft.includesPaper = true
        draft.markdown = "# Published paper"
        draft.prepareForPublication()
        let plan = try XCTUnwrap(draft.publication)
        let entries = [entry(plan.postPath, sha: "post-sha"), entry(plan.paperPath, sha: "paper-sha")]
        let transport = ScriptedTransport(snapshotSteps(entries: entries) + [
            Step("GET", "/git/blobs/post-sha", json: blob(try draft.corePost().json())),
            Step("GET", "/git/blobs/paper-sha", json: blob(draft.markdown))
        ])
        let result = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
        XCTAssertEqual(result.path, plan.postPath)
        await transport.assertFinished()
    }

    func testBranchUpdateFailureLeavesPreparedDraftOnDevice() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var draft = validDraft()
        draft.prepareForPublication()
        let store = LocalStore(directory: directory)
        let original = AccountLibrary(blogs: [try blog()], drafts: [draft])
        try store.save(original, accountID: 7)
        let steps = try publicationSteps(draft: draft, patchStatus: 409)
        let transport = ScriptedTransport(steps)
        do {
            _ = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
            XCTFail("Branch update should fail")
        } catch { XCTAssertTrue(error.localizedDescription.contains("could not advance")) }
        XCTAssertEqual(try store.load(accountID: 7), original)
        await transport.assertFinished()
    }

    func testDeviceFlowRequestsOnlyPublicRepositoryScopeAndHandlesPolling() async throws {
        let transport = ScriptedTransport([
            Step("POST", "/login/device/code", json: ["device_code": "device", "user_code": "ABCD-EFGH", "verification_uri": "https://github.com/login/device", "expires_in": 900, "interval": 5], check: { request in
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                XCTAssertTrue(body.contains("scope=public_repo"))
                XCTAssertFalse(body.contains("client_secret"))
            }),
            Step("POST", "/login/oauth/access_token", json: ["error": "authorization_pending"]),
            Step("POST", "/login/oauth/access_token", json: ["error": "slow_down"]),
            Step("POST", "/login/oauth/access_token", json: ["access_token": "test-token"])
        ])
        let auth = GitHubAuth(transport: transport)
        let authorization = try await auth.authorize(clientID: "test-client")
        if case .pending = try await auth.poll(authorization, clientID: "test-client") {} else { XCTFail("Expected pending") }
        if case .slowDown = try await auth.poll(authorization, clientID: "test-client") {} else { XCTFail("Expected slow down") }
        if case .authorized(let credential) = try await auth.poll(authorization, clientID: "test-client") {
            XCTAssertEqual(credential.accessToken, "test-token")
        } else { XCTFail("Expected an authorized token") }
        await transport.assertFinished()
    }

    func testDisabledDeviceFlowExplainsConfigurationOnHTTPError() async throws {
        let transport = ScriptedTransport([Step("POST", "/login/device/code", json: ["error": "device_flow_disabled"], status: 400)])
        do {
            _ = try await GitHubAuth(transport: transport).authorize(clientID: "test-client")
            XCTFail("Disabled device flow must be reported")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Enable Device Flow")) }
        await transport.assertFinished()
    }

    private func assertPublication(includesPaper: Bool) async throws {
        var draft = validDraft()
        draft.includesPaper = includesPaper
        draft.markdown = includesPaper ? "# Companion paper" : ""
        draft.prepareForPublication()
        let transport = ScriptedTransport(try publicationSteps(draft: draft))
        let result = try await GitHubClient(token: "test", transport: transport).publish(draft, to: blog())
        XCTAssertEqual(result.path, draft.publication?.postPath)
        XCTAssertEqual(result.post.paper.isEmpty, !includesPaper)
        XCTAssertEqual(result.sha, "published-post")
        await transport.assertFinished()
    }
}
