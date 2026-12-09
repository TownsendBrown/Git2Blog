import Foundation

enum BlogPaths {
    static func isPost(_ path: String) -> Bool {
        path.hasPrefix("main/") && path.hasSuffix(".json") && path != "main/post_template.json"
            && !path.dropFirst(5).contains("/")
    }

    static func isPaper(_ path: String) -> Bool {
        path.hasPrefix("papers/") && path.hasSuffix(".md")
            && !path.components(separatedBy: "/").contains(where: { $0 == ".." || $0 == "." || $0.isEmpty })
    }
}
