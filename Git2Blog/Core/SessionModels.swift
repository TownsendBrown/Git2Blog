import Foundation

struct GitHubUser: Codable, Equatable, Sendable {
    let id: Int64
    let login: String
}

struct OAuthCredential: Codable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
    let clientID: String

    var needsRefresh: Bool { expiresAt.map { $0.timeIntervalSinceNow < 60 } ?? false }
}

struct SavedSession: Codable, Sendable {
    let user: GitHubUser
    var credential: OAuthCredential
}
