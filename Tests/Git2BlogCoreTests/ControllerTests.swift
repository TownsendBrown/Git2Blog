import XCTest
@testable import Git2BlogCore

@MainActor
final class ControllerTests: XCTestCase {
    func testRestoreFailureShowsSettingsWithoutOpeningAnotherLibrary() async throws {
        let fixture = try Fixture()
        fixture.credentials.failLoad = true

        await fixture.app.start()

        XCTAssertEqual(fixture.app.screen, .settings)
        XCTAssertNil(fixture.app.account.user)
        XCTAssertTrue(fixture.app.library.blogs.isEmpty)
        XCTAssertNotNil(fixture.app.account.errorMessage)
        XCTAssertFalse(fixture.app.account.isRestoring)
    }

    func testRestoreKeepsCachedDraftsAvailableOfflineAndRepairsMissingSelection() async throws {
        let draft = validDraft()
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]))
        fixture.preferences.set("999", forKey: "selectedBlog.7")

        await fixture.app.start()

        XCTAssertEqual(fixture.app.account.user?.id, 7)
        XCTAssertEqual(fixture.app.library.selectedBlogID, 42)
        XCTAssertEqual(fixture.app.library.selectedDrafts, [draft])
        XCTAssertFalse(fixture.app.account.isRestoring)
        XCTAssertFalse(fixture.app.library.isRefreshingBlogs)
        XCTAssertNotNil(fixture.app.library.errorMessage)
    }

    func testEditorAutosavesFieldChangesThroughTheController() throws {
        let fixture = try Fixture()
        fixture.activate()
        let draft = try XCTUnwrap(fixture.app.library.newDraft())
        let editor = PostEditorController(draft: draft, library: fixture.app.library)

        editor.draft.title = "Written on my phone"
        editor.draft.body = "A local draft"
        editor.draft.includesPaper = true
        editor.draft.markdown = "# Notes"

        let saved = try XCTUnwrap(fixture.storage.libraries[7]?.drafts.first)
        XCTAssertEqual(saved.title, editor.draft.title)
        XCTAssertEqual(saved.markdown, "# Notes")
        XCTAssertTrue(editor.canPublish)
        XCTAssertFalse(editor.saveFailed)
        XCTAssertNil(saved.publication)
    }

    func testFailedSavePreservesLastGoodDraftAndCanBeRetried() throws {
        let draft = validDraft()
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]))
        fixture.activate()
        let editor = PostEditorController(draft: draft, library: fixture.app.library)
        fixture.storage.failSaves = true

        editor.draft.body = "Keep this unsaved edit visible"

        XCTAssertTrue(editor.saveFailed)
        XCTAssertNotNil(editor.errorMessage)
        XCTAssertEqual(fixture.app.library.selectedDrafts.first?.body, draft.body)
        XCTAssertEqual(fixture.storage.libraries[7]?.drafts.first?.body, draft.body)
        fixture.storage.failSaves = false
        XCTAssertTrue(editor.save())
        XCTAssertFalse(editor.saveFailed)
        XCTAssertEqual(fixture.storage.libraries[7]?.drafts.first?.body, editor.draft.body)
    }

    func testLateEditorUpdatesCannotRecreateADeletedDraft() throws {
        let fixture = try Fixture()
        fixture.activate()
        let draft = try XCTUnwrap(fixture.app.library.newDraft())
        let editor = PostEditorController(draft: draft, library: fixture.app.library)

        XCTAssertTrue(editor.deleteDraft())
        editor.draft.body = "A late text binding update"
        XCTAssertTrue(editor.save())

        XCTAssertTrue(editor.isFinished)
        XCTAssertTrue(fixture.app.library.selectedDrafts.isEmpty)
        XCTAssertTrue(fixture.storage.libraries[7]?.drafts.isEmpty == true)
    }

    func testFailedDeletionKeepsEditorAndDraftOpen() throws {
        let fixture = try Fixture()
        fixture.activate()
        let draft = try XCTUnwrap(fixture.app.library.newDraft())
        let editor = PostEditorController(draft: draft, library: fixture.app.library)
        fixture.storage.failSaves = true

        XCTAssertFalse(editor.deleteDraft())
        XCTAssertFalse(editor.isFinished)
        XCTAssertEqual(fixture.app.library.selectedDrafts.count, 1)
        XCTAssertNotNil(editor.errorMessage)
    }

    func testFailedPublicationKeepsDraftAndStableRetryPaths() async throws {
        let draft = validDraft()
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]))
        fixture.activate()
        let editor = PostEditorController(draft: draft, library: fixture.app.library)

        let firstResult = await editor.publish()
        XCTAssertFalse(firstResult)
        let plan = try XCTUnwrap(fixture.app.library.selectedDrafts.first?.publication)
        editor.draft.body = "Edited after the failed upload"
        XCTAssertEqual(fixture.app.library.selectedDrafts.first?.publication, plan)
        let retryResult = await editor.publish()

        XCTAssertFalse(retryResult)
        XCTAssertEqual(fixture.storage.libraries[7]?.drafts.first?.publication, plan)
        XCTAssertFalse(editor.isFinished)
        XCTAssertFalse(editor.isPublishing)
        XCTAssertTrue(editor.errorMessage?.contains("Your draft is kept") == true)
    }

    func testSuccessfulPublicationUpdatesCacheAndFinishesEditor() async throws {
        var draft = validDraft()
        draft.prepareForPublication()
        let transport = ScriptedTransport(try publicationSteps(draft: draft))
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]), transport: transport)
        fixture.activate()
        let editor = PostEditorController(draft: draft, library: fixture.app.library)

        let result = await editor.publish()

        XCTAssertTrue(result)
        XCTAssertTrue(editor.isFinished)
        XCTAssertTrue(fixture.app.library.selectedDrafts.isEmpty)
        XCTAssertEqual(fixture.app.library.selectedPosts.first?.post.title, draft.title)
        XCTAssertTrue(fixture.storage.libraries[7]?.drafts.isEmpty == true)
        editor.draft.body = "A late text binding update"
        XCTAssertTrue(fixture.app.library.selectedDrafts.isEmpty)
        await transport.assertFinished()
    }

    func testDiskFailureAfterRemotePublicationRetainsPreparedDraft() async throws {
        var draft = validDraft()
        draft.prepareForPublication()
        let transport = ScriptedTransport(try publicationSteps(draft: draft))
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]), transport: transport)
        fixture.activate()
        // The draft save succeeds; saving the published library fails.
        fixture.storage.savesBeforeFailure = 2
        let editor = PostEditorController(draft: draft, library: fixture.app.library)

        let result = await editor.publish()

        XCTAssertFalse(result)
        XCTAssertFalse(editor.isFinished)
        XCTAssertEqual(fixture.app.library.selectedDrafts.count, 1)
        XCTAssertTrue(fixture.app.library.selectedPosts.isEmpty)
        XCTAssertTrue(editor.errorMessage?.contains("published on GitHub") == true)
        await transport.assertFinished()
    }

    func testSignOutClearsVisibleLibraryButKeepsAccountDraftsOnDisk() throws {
        let draft = validDraft()
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]))
        fixture.activate()

        fixture.app.signOut()

        XCTAssertNil(fixture.app.account.user)
        XCTAssertNil(fixture.app.library.user)
        XCTAssertTrue(fixture.app.library.blogs.isEmpty)
        XCTAssertEqual(fixture.storage.libraries[7]?.drafts, [draft])
        XCTAssertThrowsError(try fixture.app.library.saveDraft(draft))
    }

    func testKeychainFailureDoesNotPartiallySignOut() throws {
        let fixture = try Fixture()
        fixture.activate()
        fixture.credentials.failRemoval = true

        fixture.app.signOut()

        XCTAssertEqual(fixture.app.account.user?.id, 7)
        XCTAssertEqual(fixture.app.library.user?.id, 7)
        XCTAssertNotNil(fixture.app.account.errorMessage)
    }

    func testSwitchingAccountsHidesThePreviousAccountsDrafts() throws {
        let draft = validDraft()
        let fixture = try Fixture(library: AccountLibrary(blogs: [blog()], drafts: [draft]))
        fixture.activate()
        fixture.app.signOut()
        fixture.credentials.saved = SavedSession(
            user: GitHubUser(id: 8, login: "another-writer"),
            credential: OAuthCredential(accessToken: "other", refreshToken: nil, expiresAt: nil, clientID: "test")
        )

        fixture.activate()

        XCTAssertEqual(fixture.app.library.user?.id, 8)
        XCTAssertTrue(fixture.app.library.selectedDrafts.isEmpty)
        XCTAssertEqual(fixture.app.library.draftCount, 0)
        XCTAssertThrowsError(try fixture.app.library.saveDraft(draft))
        XCTAssertEqual(fixture.storage.libraries[7]?.drafts, [draft])
    }

    func testRefreshFinishingAfterSignOutCannotRestoreOldAccountData() async throws {
        let transport = DeferredTransport()
        let fixture = try Fixture(transport: transport)
        fixture.activate()
        let refresh = Task { await fixture.app.library.refreshBlogs() }
        await transport.waitForRequest()

        fixture.app.signOut()
        try await transport.finish(with: [blogObject()])
        await refresh.value

        XCTAssertNil(fixture.app.library.user)
        XCTAssertTrue(fixture.app.library.blogs.isEmpty)
        XCTAssertFalse(fixture.app.library.isRefreshingBlogs)
        XCTAssertNil(fixture.app.library.errorMessage)
    }

    func testUnreadableLibraryCannotBeOverwrittenByNewDrafts() throws {
        let fixture = try Fixture()
        fixture.storage.failLoads = true
        fixture.activate()

        XCTAssertFalse(fixture.app.library.canSaveLocally)
        XCTAssertNil(fixture.app.library.newDraft())
        XCTAssertThrowsError(try fixture.app.library.saveDraft(validDraft()))
        XCTAssertTrue(fixture.storage.libraries[7]?.drafts.isEmpty == true)
    }
}

@MainActor
private final class Fixture {
    let credentials = MemoryCredentials()
    let storage = MemoryLibraryStore()
    let preferences: UserDefaults
    let app: AppController

    init(library: AccountLibrary? = nil, transport: any HTTPTransport = OfflineTransport()) throws {
        preferences = try XCTUnwrap(UserDefaults(suiteName: "Git2Blog-tests-\(UUID().uuidString)"))
        storage.libraries[7] = try library ?? AccountLibrary(blogs: [blog()])
        app = AppController(credentials: credentials, storage: storage, transport: transport, preferences: preferences)
    }

    func activate() {
        app.account.restore()
        app.library.activate(app.account.user)
    }
}

private final class MemoryCredentials: SessionStoring {
    var saved: SavedSession? = SavedSession(
        user: GitHubUser(id: 7, login: "writer"),
        credential: OAuthCredential(accessToken: "test", refreshToken: nil, expiresAt: nil, clientID: "test")
    )
    var failRemoval = false
    var failLoad = false

    func load() throws -> SavedSession? {
        if failLoad { throw AppError.message("Keychain unavailable") }
        return saved
    }
    func save(_ session: SavedSession) throws { saved = session }
    func remove() throws {
        if failRemoval { throw AppError.message("Keychain unavailable") }
        saved = nil
    }
}

private final class MemoryLibraryStore: LibraryStoring {
    var libraries: [Int64: AccountLibrary] = [:]
    var failSaves = false
    var failLoads = false
    var savesBeforeFailure: Int?

    func load(accountID: Int64) throws -> AccountLibrary {
        if failLoads { throw AppError.message("Unreadable library") }
        return libraries[accountID] ?? AccountLibrary()
    }

    func save(_ library: AccountLibrary, accountID: Int64) throws {
        if failSaves || savesBeforeFailure == 0 { throw AppError.message("Storage is full") }
        if let remaining = savesBeforeFailure { savesBeforeFailure = remaining - 1 }
        libraries[accountID] = library
    }
}

private struct OfflineTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

private actor DeferredTransport: HTTPTransport {
    private var pending: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var url: URL?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        url = request.url
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            waiter?.resume()
            waiter = nil
        }
    }

    func waitForRequest() async {
        if pending != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func finish(with json: Any) throws {
        let url = try XCTUnwrap(url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let data = try JSONSerialization.data(withJSONObject: json)
        pending?.resume(returning: (data, response))
        pending = nil
    }
}
