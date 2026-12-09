import XCTest
@testable import Git2BlogCore

func validDraft() -> Draft {
    var draft = Draft(accountID: 7, blogID: 42)
    draft.title = "A post"
    draft.body = "A core post body."
    return draft
}

func blogObject(name: String = "notes-git2blog", id: Int64 = 42) -> [String: Any] {
    ["id": id, "name": name, "full_name": "writer/\(name)", "owner": ["id": 7, "login": "writer"],
     "default_branch": "main", "html_url": "https://github.com/writer/\(name)", "private": false, "archived": false]
}

func blog() throws -> Blog {
    try JSONDecoder().decode(Blog.self, from: JSONSerialization.data(withJSONObject: blogObject()))
}

func entry(_ path: String, sha: String) -> [String: String] {
    ["path": path, "sha": sha, "type": "blob", "mode": "100644"]
}

func blob(_ content: String) -> [String: String] {
    ["encoding": "base64", "content": Data(content.utf8).base64EncodedString()]
}

func snapshotSteps(entries: [[String: String]]) -> [Step] {
    [Step("GET", "/git/ref/heads/main", json: ["object": ["sha": "head"]]),
     Step("GET", "/git/commits/head", json: ["sha": "head", "tree": ["sha": "root"]]),
     Step("GET", "/git/trees/root", json: ["sha": "root", "tree": entries, "truncated": false])]
}

func publicationSteps(draft: Draft, patchStatus: Int = 200) throws -> [Step] {
    let plan = try XCTUnwrap(draft.publication)
    var entries = [entry(plan.postPath, sha: "published-post")]
    if draft.includesPaper { entries.append(entry(plan.paperPath, sha: "published-paper")) }
    let expectedPaths = entries.compactMap { $0["path"] }.sorted()
    return snapshotSteps(entries: []) + [
        Step("POST", "/git/trees", json: ["sha": "new-tree", "tree": [], "truncated": false], check: { request in
            let body = try object(request)
            XCTAssertEqual(body["base_tree"] as? String, "root")
            let files = try XCTUnwrap(body["tree"] as? [[String: Any]])
            XCTAssertEqual(files.compactMap { $0["path"] as? String }.sorted(), expectedPaths)
            let jsonFile = try XCTUnwrap(files.first { ($0["path"] as? String) == plan.postPath })
            let content = try XCTUnwrap(jsonFile["content"] as? String)
            let post = try JSONDecoder().decode(CorePost.self, from: Data(content.utf8))
            XCTAssertEqual(post.paper, draft.includesPaper ? plan.paperPath : "")
        }),
        Step("GET", "/git/trees/new-tree", json: ["sha": "new-tree", "tree": entries, "truncated": false]),
        Step("POST", "/git/commits", json: ["sha": "new-commit", "tree": ["sha": "new-tree"]], check: { request in
            let body = try object(request)
            XCTAssertEqual(body["parents"] as? [String], ["head"])
            XCTAssertEqual(body["tree"] as? String, "new-tree")
        }),
        Step("PATCH", "/git/refs/heads/main", json: patchStatus == 200 ? ["object": ["sha": "new-commit"]] : ["message": "Branch moved"], status: patchStatus, check: { request in
            let body = try object(request)
            XCTAssertEqual(body["force"] as? Bool, false)
            XCTAssertEqual(body["sha"] as? String, "new-commit")
        })
    ]
}

func object(_ request: URLRequest) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
}

struct Step: Sendable {
    let method: String
    let pathSuffix: String
    let data: Data
    let status: Int
    let query: [String: String]
    let check: (@Sendable (URLRequest) throws -> Void)?

    init(_ method: String, _ pathSuffix: String, json: Any, status: Int = 200, query: [String: String] = [:], check: (@Sendable (URLRequest) throws -> Void)? = nil) {
        self.method = method
        self.pathSuffix = pathSuffix
        self.data = try! JSONSerialization.data(withJSONObject: json)
        self.status = status
        self.query = query
        self.check = check
    }
}

actor ScriptedTransport: HTTPTransport {
    private var steps: [Step]
    init(_ steps: [Step]) { self.steps = steps }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard !steps.isEmpty else { XCTFail("Unexpected network request"); throw AppError.message("Unexpected request") }
        let step = steps.removeFirst()
        XCTAssertEqual(request.httpMethod, step.method)
        XCTAssertTrue(request.url!.path.hasSuffix(step.pathSuffix), "Expected \(step.pathSuffix), got \(request.url!.path)")
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for (key, value) in step.query { XCTAssertEqual(query.first { $0.name == key }?.value, value) }
        try step.check?(request)
        return (step.data, HTTPURLResponse(url: request.url!, statusCode: step.status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    func assertFinished(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(steps.isEmpty, "\(steps.count) expected network requests were not sent", file: file, line: line)
    }
}
