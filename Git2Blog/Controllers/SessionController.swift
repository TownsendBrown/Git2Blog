import Foundation
import Observation

/// Owns sign-in, cancellation, and Keychain credentials. It has no view or draft logic.
@MainActor @Observable
final class SessionController {
    private(set) var session: SavedSession?
    private(set) var isRestoring = true
    private(set) var isSigningIn = false
    private(set) var deviceAuthorization: DeviceAuthorization?
    var errorMessage: String?

    @ObservationIgnored private let credentials: any SessionStoring
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private var authTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<OAuthCredential, Error>?
    @ObservationIgnored private var authAttempt = UUID()
    @ObservationIgnored private var generation = UUID()

    init(credentials: any SessionStoring, transport: any HTTPTransport) {
        self.credentials = credentials
        self.transport = transport
    }

    var user: GitHubUser? { session?.user }

    func restore() {
        defer { isRestoring = false }
        do {
            session = try credentials.load()
        } catch {
            report(error)
        }
    }

    func beginSignIn(clientID: String, onSignIn: @escaping @MainActor () async -> Void) {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            errorMessage = "Enter your GitHub OAuth Client ID in Settings first."
            return
        }
        cancelSignIn()
        let attempt = authAttempt
        isSigningIn = true
        errorMessage = nil
        authTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if authAttempt == attempt {
                    isSigningIn = false
                    deviceAuthorization = nil
                }
            }
            do {
                let auth = GitHubAuth(transport: transport)
                let authorization = try await auth.authorize(clientID: clientID)
                try Task.checkCancellation()
                deviceAuthorization = authorization
                let deadline = Date().addingTimeInterval(Double(authorization.expiresIn))
                var interval = max(authorization.interval, 5)
                while Date() < deadline {
                    try await Task.sleep(for: .seconds(interval))
                    let result = try await auth.poll(authorization, clientID: clientID)
                    try Task.checkCancellation()
                    switch result {
                    case .pending:
                        continue
                    case .slowDown:
                        interval += 5
                    case .authorized(let credential):
                        let client = GitHubClient(token: credential.accessToken, transport: transport)
                        let user = try await client.currentUser()
                        try Task.checkCancellation()
                        let saved = SavedSession(user: user, credential: credential)
                        try credentials.save(saved)
                        refreshTask?.cancel()
                        refreshTask = nil
                        generation = UUID()
                        session = saved
                        await onSignIn()
                        return
                    }
                }
                throw AppError.message("Your sign-in code expired. Start sign-in again.")
            } catch {
                if authAttempt == attempt { report(error) }
            }
        }
    }

    func cancelSignIn() {
        authTask?.cancel()
        authTask = nil
        authAttempt = UUID()
        deviceAuthorization = nil
        isSigningIn = false
    }

    func signOut() throws {
        try credentials.remove()
        cancelSignIn()
        refreshTask?.cancel()
        refreshTask = nil
        generation = UUID()
        session = nil
        errorMessage = nil
    }

    func authenticatedClient() async throws -> GitHubClient {
        guard let current = session else {
            throw AppError.message("Sign in with GitHub in Settings.")
        }
        let requestGeneration = generation
        guard current.credential.needsRefresh else {
            return GitHubClient(token: current.credential.accessToken, transport: transport)
        }

        let task: Task<OAuthCredential, Error>
        if let existing = refreshTask {
            task = existing
        } else {
            let auth = GitHubAuth(transport: transport)
            task = Task { try await auth.refresh(current.credential) }
            refreshTask = task
        }
        defer {
            if generation == requestGeneration { refreshTask = nil }
        }
        let credential = try await task.value
        guard generation == requestGeneration else { throw CancellationError() }

        // Save rotated tokens before a subsequent request can fail.
        let saved = SavedSession(user: current.user, credential: credential)
        try credentials.save(saved)
        session = saved
        let client = GitHubClient(token: credential.accessToken, transport: transport)
        let verified = try await client.currentUser()
        guard verified.id == current.user.id, generation == requestGeneration else {
            throw CancellationError()
        }
        return client
    }

    func report(_ error: Error) {
        guard !error.isCancelledRequest else { return }
        errorMessage = error.localizedDescription
    }
}
