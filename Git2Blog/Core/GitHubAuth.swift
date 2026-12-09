import Foundation

struct DeviceAuthorization: Decodable, Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: URL
    let expiresIn: Int
    let interval: Int
    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code", userCode = "user_code", verificationURI = "verification_uri"
        case expiresIn = "expires_in", interval
    }
}

enum DevicePollResult: Sendable {
    case pending, slowDown
    case authorized(OAuthCredential)
}

struct GitHubAuth: Sendable {
    let transport: any HTTPTransport

    init(transport: any HTTPTransport = URLSessionTransport()) { self.transport = transport }

    func authorize(clientID: String) async throws -> DeviceAuthorization {
        let data = try await post("device/code", values: ["client_id": clientID, "scope": "public_repo"])
        try checkError(data)
        let authorization = try JSONDecoder().decode(DeviceAuthorization.self, from: data)
        guard authorization.verificationURI.scheme == "https", authorization.verificationURI.host == "github.com" else {
            throw AppError.message("GitHub returned an unexpected sign-in URL.")
        }
        return authorization
    }

    func poll(_ authorization: DeviceAuthorization, clientID: String) async throws -> DevicePollResult {
        let data = try await post("oauth/access_token", values: [
            "client_id": clientID, "device_code": authorization.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
        ])
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        switch response.error {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case .some: try checkError(data)
        case .none: break
        }
        return .authorized(try response.credential(clientID: clientID))
    }

    func refresh(_ credential: OAuthCredential) async throws -> OAuthCredential {
        guard let refreshToken = credential.refreshToken else {
            throw AppError.message("Your GitHub session expired. Sign in again in Settings.")
        }
        let data = try await post("oauth/access_token", values: [
            "client_id": credential.clientID, "refresh_token": refreshToken, "grant_type": "refresh_token"
        ])
        try checkError(data)
        return try JSONDecoder().decode(TokenResponse.self, from: data).credential(clientID: credential.clientID)
    }

    private func post(_ path: String, values: [String: String]) async throws -> Data {
        guard let url = URL(string: "https://github.com/login/\(path)") else {
            throw AppError.message("The GitHub sign-in address is invalid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = values.sorted(by: { $0.key < $1.key }).map {
            URLQueryItem(name: $0.key, value: $0.value)
        }
        // Form decoding treats '+' as a space; preserve literal plus signs in credentials.
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            if let failure = try? JSONDecoder().decode(TokenResponse.self, from: data), failure.error != nil {
                try checkError(data)
            }
            throw AppError.message("GitHub sign-in failed (HTTP \(response.statusCode)). Try again.")
        }
        return data
    }

    private func checkError(_ data: Data) throws {
        let result = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let error = result.error else { return }
        let message: String
        switch error {
        case "device_flow_disabled": message = "Enable Device Flow in your GitHub OAuth app’s settings, then try again."
        case "incorrect_client_credentials": message = "Check the OAuth Client ID in Settings. Use the Client ID, not a client secret."
        case "expired_token": message = "The sign-in code expired. Start sign-in again."
        case "access_denied": message = "GitHub sign-in was cancelled."
        case "bad_refresh_token": message = "Your GitHub session expired. Sign in again in Settings."
        default: message = result.errorDescription ?? "GitHub sign-in failed: \(error)."
        }
        throw AppError.message(message)
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let error: String?
    let errorDescription: String?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
        case error, errorDescription = "error_description"
    }
    func credential(clientID: String) throws -> OAuthCredential {
        guard let accessToken, !accessToken.isEmpty else { throw AppError.message("GitHub did not return an access token.") }
        return OAuthCredential(accessToken: accessToken, refreshToken: refreshToken,
                               expiresAt: expiresIn.map { Date().addingTimeInterval(Double($0)) }, clientID: clientID)
    }
}
