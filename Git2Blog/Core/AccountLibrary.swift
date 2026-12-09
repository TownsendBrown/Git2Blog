import Foundation

struct AccountLibrary: Codable, Equatable, Sendable {
    var blogs: [Blog] = []
    var drafts: [Draft] = []
    var posts: [String: [PublishedPost]] = [:]

    mutating func save(_ draft: Draft, now: Date = Date()) {
        var saved = draft
        saved.updatedAt = now
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
            // An open editor may predate the persisted publication plan used for retries.
            saved.publication = drafts[index].publication ?? draft.publication
            drafts[index] = saved
        } else {
            drafts.append(saved)
        }
    }

    mutating func recordPublication(_ post: PublishedPost, replacing draft: Draft) {
        drafts.removeAll { $0.id == draft.id }
        let key = String(draft.blogID)
        var published = posts[key] ?? []
        published.removeAll { $0.path == post.path }
        published.append(post)
        posts[key] = published.sorted {
            ($0.post.publicationDate ?? .distantPast) > ($1.post.publicationDate ?? .distantPast)
        }
    }
}
