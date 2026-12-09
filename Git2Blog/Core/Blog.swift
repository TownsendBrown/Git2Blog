import Foundation

struct Blog: Codable, Equatable, Identifiable, Sendable {
    static let suffix = "-git2blog"

    let id: Int64
    let name: String
    let fullName: String
    let owner: GitHubUser
    let defaultBranch: String
    let htmlURL: URL
    let description: String?
    let isPrivate: Bool
    let archived: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description, archived
        case fullName = "full_name", defaultBranch = "default_branch"
        case htmlURL = "html_url", isPrivate = "private"
    }

    var displayName: String {
        name.hasSuffix(Self.suffix) ? String(name.dropLast(Self.suffix.count)) : name
    }

    static func repositoryName(from input: String) -> String {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        if name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        name = name.replacingOccurrences(of: "[^a-z0-9._-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-._"))
        return name.isEmpty ? "" : name + suffix
    }
}
