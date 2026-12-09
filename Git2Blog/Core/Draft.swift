import Foundation

struct PublicationPlan: Codable, Equatable, Sendable {
    let date: String
    let postPath: String
    let paperPath: String
}

struct Draft: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let accountID: Int64
    let blogID: Int64
    var title = ""
    var linksText = ""
    var body = ""
    var includesPaper = false
    var markdown = ""
    var updatedAt = Date()
    var originalPostPath: String?
    var originalPostSHA: String?
    var originalDate: String?
    var originalPaperPath: String?
    var originalPaperSHA: String?
    var publication: PublicationPlan?

    var isEditingPublished: Bool { originalPostPath != nil }
    var hasRequiredContent: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var displayTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled post" : title }
    var links: [String] {
        linksText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func validate() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.message("Enter a title before publishing.")
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.message("Enter the core post body before publishing.")
        }
        for link in links {
            guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty, !link.contains(where: \.isWhitespace) else {
                throw AppError.message("Enter each link on its own line as a complete http:// or https:// URL.")
            }
        }
        if includesPaper && markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppError.message("Write your paper, or turn off the paper option before publishing.")
        }
    }

    mutating func prepareForPublication(now: Date = Date()) {
        guard publication == nil else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmmssSSS'Z'"
        let stamp = formatter.string(from: now)
        publication = PublicationPlan(
            date: originalDate ?? ISO8601DateFormatter().string(from: now),
            postPath: originalPostPath ?? "main/\(stamp).json",
            paperPath: originalPaperPath ?? "papers/\(stamp).md"
        )
    }

    func corePost() throws -> CorePost {
        guard let publication else { throw AppError.message("This draft is not ready to publish.") }
        return CorePost(date: publication.date, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        links: links, body: body, paper: includesPaper ? publication.paperPath : "")
    }
}

extension Draft {
    init(editing published: PublishedPost, accountID: Int64, blogID: Int64) {
        self.init(accountID: accountID, blogID: blogID)
        title = published.post.title
        body = published.post.body
        linksText = published.post.links.joined(separator: "\n")
        originalPostPath = published.path
        originalPostSHA = published.sha
        originalDate = published.post.date
    }
}
