import Foundation
import Observation

enum AppScreen: Hashable {
    case blogs
    case posts
    case settings
}

/// Connects the account and library controllers and owns app navigation.
@MainActor @Observable
final class AppController {
    let account: SessionController
    let library: LibraryController
    var screen: AppScreen = .blogs

    @ObservationIgnored private var didStart = false

    init(
        credentials: any SessionStoring = KeychainStore(),
        storage: any LibraryStoring = LocalStore(),
        transport: any HTTPTransport = URLSessionTransport(),
        preferences: UserDefaults = .standard
    ) {
        let account = SessionController(credentials: credentials, transport: transport)
        self.account = account
        library = LibraryController(account: account, storage: storage, preferences: preferences)
    }

    func start() async {
        guard !didStart else { return }
        didStart = true
        account.restore()
        library.activate(account.user)
        if account.errorMessage != nil { screen = .settings }
        await library.refreshBlogs()
    }

    func signIn(clientID: String) {
        guard !library.isBusy else { return }
        account.beginSignIn(clientID: clientID) { [weak self] in
            guard let self else { return }
            library.activate(account.user)
            await library.refreshBlogs()
        }
    }

    func signOut() {
        guard !library.isBusy else { return }
        do {
            try account.signOut()
            library.activate(nil)
        } catch {
            account.report(error)
        }
    }

    func showPosts(in blog: Blog) {
        library.selectedBlogID = blog.id
        screen = .posts
    }
}
