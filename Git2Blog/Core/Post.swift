import Foundation

/// The on-GitHub format. Local draft metadata never goes into this JSON.
struct CorePost: Codable, Equatable, Sendable {
    var date: String
    var title: String
    var links: [String]
    var body: String
    var paper: String

    var publicationDate: Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: date) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: date) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: date)
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self) + "\n"
    }
}

struct PublishedPost: Codable, Equatable, Identifiable, Sendable {
    var id: String { path }
    let path: String
    let sha: String
    let commitSHA: String
    let post: CorePost
}
