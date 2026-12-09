import Foundation

protocol LibraryStoring {
    func load(accountID: Int64) throws -> AccountLibrary
    func save(_ library: AccountLibrary, accountID: Int64) throws
}

/// Account-separated, atomic storage. Credentials are stored separately in Keychain.
struct LocalStore: LibraryStoring, Sendable {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("Git2Blog", isDirectory: true)
    }

    func load(accountID: Int64) throws -> AccountLibrary {
        let file = fileURL(accountID: accountID)
        guard FileManager.default.fileExists(atPath: file.path) else { return AccountLibrary() }
        return try JSONDecoder().decode(AccountLibrary.self, from: Data(contentsOf: file))
    }

    func save(_ library: AccountLibrary, accountID: Int64) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(library)
        try data.write(to: fileURL(accountID: accountID), options: .atomic)
    }

    private func fileURL(accountID: Int64) -> URL {
        directory.appendingPathComponent("account-\(accountID).json")
    }
}
