import Foundation
import Security

extension Notification.Name {
    static let telnoSessionExpired = Notification.Name("telnoSessionExpired")
}

typealias J = [String: Any]

func dict(_ value: Any?) -> J {
    if let value = value as? J { return value }
    return [:]
}

func list(_ value: Any?) -> [J] {
    if let array = value as? [Any] { return array.compactMap { $0 as? J } }
    if let object = value as? J { return object.a("items") }
    return []
}

extension Dictionary where Key == String, Value == Any {
    func s(_ key: String, _ fallback: String = "") -> String {
        guard let value = self[key] else { return fallback }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return fallback
    }

    func i(_ key: String, _ fallback: Int = 0) -> Int {
        guard let value = self[key] else { return fallback }
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String, let parsed = Int(text) { return parsed }
        return fallback
    }

    func dbl(_ key: String, _ fallback: Double = 0) -> Double {
        guard let value = self[key] else { return fallback }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String, let parsed = Double(text) { return parsed }
        return fallback
    }

    func b(_ key: String, _ fallback: Bool = false) -> Bool {
        guard let value = self[key] else { return fallback }
        if let number = value as? NSNumber { return number.boolValue }
        if let flag = value as? Bool { return flag }
        if let text = value as? String {
            return ["1", "true", "yes", "on"].contains(text.lowercased())
        }
        return fallback
    }

    func o(_ key: String) -> J {
        guard let value = self[key] as? J else { return [:] }
        return value
    }

    func a(_ key: String) -> [J] {
        guard let value = self[key] as? [Any] else { return [] }
        return value.compactMap { $0 as? J }
    }

    func has(_ key: String) -> Bool {
        guard let value = self[key] else { return false }
        return !(value is NSNull)
    }
}

enum CookieVault {
    private static let service = "us.innotel.console"
    private static let account = "my-telno-session"

    private static func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func save(_ value: String) {
        let query = baseQuery()
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}

enum APIError: Error {
    case sessionExpired
    case paymentRequired(String)
    case onboardingRequired(String?, String)
    case forbidden(String)
    case http(Int, String)
    case network(String)

    var text: String {
        switch self {
        case .sessionExpired:
            return "Your session ended. Sign in again."
        case .paymentRequired(let message):
            return message
        case .onboardingRequired(_, let message):
            return message
        case .forbidden(let message):
            return message
        case .http(_, let message):
            return message
        case .network(let message):
            return message
        }
    }
}

func apiMessage(_ error: Error) -> String {
    if let apiError = error as? APIError { return apiError.text }
    return "Something went wrong. Try again."
}

/// The Telno platform client. Every request uses the session cookies collected
/// from the My Telno sign-in sheet and calls the public platform endpoint.
final class TelnoAPI: NSObject, URLSessionTaskDelegate {
    static let shared = TelnoAPI()
    static let baseURL = URL(string: "https://my.telno.services")!

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // A redirect on an API call means the edge wants a fresh sign-in.
        completionHandler(nil)
    }

    func get(_ path: String, query: [String: String] = [:]) async throws -> Any {
        let request = try makeRequest(method: "GET", path: path, body: nil, query: query)
        return try await perform(request)
    }

    func post(_ path: String, _ body: J = [:]) async throws -> Any {
        let request = try makeRequest(method: "POST", path: path, body: body, query: [:])
        return try await perform(request)
    }

    func patch(_ path: String, _ body: J) async throws -> Any {
        let request = try makeRequest(method: "PATCH", path: path, body: body, query: [:])
        return try await perform(request)
    }

    func delete(_ path: String) async throws -> Any {
        let request = try makeRequest(method: "DELETE", path: path, body: nil, query: [:])
        return try await perform(request)
    }

    private func makeRequest(method: String, path: String, body: J?, query: [String: String]) throws -> URLRequest {
        let full = TelnoAPI.baseURL.absoluteString + "/api" + path
        guard var components = URLComponents(string: full) else {
            throw APIError.http(0, "The request address is not valid.")
        }
        if !query.isEmpty {
            components.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        guard let url = components.url else {
            throw APIError.http(0, "The request address is not valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookies = CookieVault.read(), !cookies.isEmpty {
            request.setValue(cookies, forHTTPHeaderField: "Cookie")
        }
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Any {
        let data: Data
        let response: URLResponse
        do {
            let result = try await session.data(for: request)
            data = result.0
            response = result.1
        } catch {
            throw APIError.network("Cannot reach Telno. Check your connection and try again.")
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("Telno returned an unexpected response.")
        }
        let status = http.statusCode
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()

        if (300..<400).contains(status) { throw APIError.sessionExpired }
        if status == 401 { throw APIError.sessionExpired }
        if status == 402 {
            let parsed = parseError(data)
            let message = parsed.message.isEmpty
                ? "This account needs an active plan. Open My Telno to manage billing."
                : parsed.message
            throw APIError.paymentRequired(message)
        }
        if status == 403 {
            let parsed = parseError(data)
            let message = parsed.message.isEmpty ? "This account cannot open that part of Telno." : parsed.message
            if parsed.code == "onboarding_required" {
                throw APIError.onboardingRequired(parsed.next, message)
            }
            throw APIError.forbidden(message)
        }
        if contentType.contains("text/html") {
            throw APIError.sessionExpired
        }
        guard (200..<300).contains(status) else {
            let parsed = parseError(data)
            let message = parsed.message.isEmpty ? "Request failed (\(status))." : parsed.message
            throw APIError.http(status, message)
        }
        if data.isEmpty { return [:] }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.allowFragments])
        } catch {
            throw APIError.http(status, "Telno returned a response the app could not read.")
        }
    }

    private func parseError(_ data: Data) -> (code: String, message: String, next: String?) {
        if let object = try? JSONSerialization.jsonObject(with: data) as? J {
            if let rawError = object["error"] {
                if let text = rawError as? String, !text.isEmpty {
                    return ("", text, nil)
                }
                if let details = rawError as? J {
                    let code = details.s("code")
                    var message = details.s("message")
                    if message.isEmpty { message = details.s("detail") }
                    if message.isEmpty, let nested = details["error"] as? String { message = nested }
                    let next = details.o("details").s("next")
                    return (code, message, next.isEmpty ? nil : next)
                }
            }
            var message = object.s("message")
            if message.isEmpty { message = object.s("detail") }
            if !message.isEmpty { return ("", message, nil) }
        }
        let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty || raw.hasPrefix("<") { return ("", "", nil) }
        return ("", String(raw.prefix(240)), nil)
    }
}
