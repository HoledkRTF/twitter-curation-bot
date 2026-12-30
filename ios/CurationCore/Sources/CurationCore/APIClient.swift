import Foundation

public enum APIError: LocalizedError, Sendable {
    case invalidBaseURL
    case httpError(statusCode: Int, message: String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Please set a valid backend URL in Settings."
        case let .httpError(code, message):
            return message.isEmpty ? "Server returned HTTP \(code)." : message
        case let .decodingError(detail):
            return "Could not decode server response: \(detail)"
        }
    }
}

public enum SwipeAction: String, Codable, Sendable {
    case like
    case skip
}

public struct APIClient: Sendable {
    public let baseURL: URL
    public let apiToken: String?
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(baseURL: URL, apiToken: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        let trimmed = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiToken = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.session = session
    }

    public func authHeaders() -> [String: String] {
        guard let apiToken else { return [:] }
        return ["Authorization": "Bearer \(apiToken)"]
    }

    public func makeRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 20
    ) throws -> URLRequest {
        var comps = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )
        if !queryItems.isEmpty {
            comps?.queryItems = queryItems
        }
        guard let url = comps?.url else { throw APIError.invalidBaseURL }

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let apiToken {
            req.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpError(statusCode: 0, message: "No HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? ""
            throw APIError.httpError(statusCode: http.statusCode, message: msg)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    public func fetchQueue(limit: Int = 30, offset: Int = 0, listNum: String? = nil) async throws -> QueueResponse {
        var queryItems = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let listNum, !listNum.isEmpty {
            queryItems.append(URLQueryItem(name: "list", value: listNum))
        }
        let req = try makeRequest(
            path: "api/queue",
            queryItems: queryItems,
            timeout: 15
        )
        return try await perform(req, as: QueueResponse.self)
    }

    @discardableResult
    public func sendAction(_ action: SwipeAction, tweetURL: String) async throws -> ActionResponse {
        struct Payload: Encodable {
            let action: String
            let tweetUrl: String
        }
        let body = try encoder.encode(Payload(action: action.rawValue, tweetUrl: tweetURL))
        let req = try makeRequest(path: "api/action", method: "POST", body: body, timeout: 30)
        return try await perform(req, as: ActionResponse.self)
    }

    @discardableResult
    public func sendUndo(item: MediaItem, previousAction: SwipeAction) async throws -> ActionResponse {
        struct Payload: Encodable {
            let action: String
            let item: MediaItem
            let previousAction: String
        }
        let body = try encoder.encode(
            Payload(action: "undo", item: item, previousAction: previousAction.rawValue)
        )
        let req = try makeRequest(path: "api/action", method: "POST", body: body, timeout: 15)
        return try await perform(req, as: ActionResponse.self)
    }

    public func switchList(_ listNum: String) async throws {
        let body = try encoder.encode(["active_list": listNum])
        let req = try makeRequest(path: "api/list", method: "POST", body: body, timeout: 10)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Failed to switch list.")
        }
    }

    public func fetchSaved(
        limit: Int = 60,
        offset: Int = 0,
        type: MediaFilter = .all,
        query: String = "",
        collectionId: String? = nil
    ) async throws -> SavedResponse {
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "type", value: type.rawValue),
        ]
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        if let collectionId, !collectionId.isEmpty {
            items.append(URLQueryItem(name: "collectionId", value: collectionId))
        }
        let req = try makeRequest(path: "api/saved", queryItems: items, timeout: 15)
        return try await perform(req, as: SavedResponse.self)
    }

    public func deleteSaved(tweetURL: String) async throws {
        let req = try makeRequest(
            path: "api/saved",
            queryItems: [URLQueryItem(name: "tweetUrl", value: tweetURL)],
            method: "DELETE",
            timeout: 15
        )
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Failed to remove saved item.")
        }
    }

    public func deleteSaved(tweetURLs: [String]) async throws {
        struct Payload: Encodable {
            let tweetUrls: [String]
        }
        let body = try encoder.encode(Payload(tweetUrls: tweetURLs))
        let req = try makeRequest(path: "api/saved", method: "DELETE", body: body, timeout: 30)
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "Failed to remove saved items.")
        }
    }

    public func fetchCollections() async throws -> [MediaCollection] {
        let req = try makeRequest(path: "api/collections", timeout: 15)
        return try await perform(req, as: CollectionsResponse.self).collections
    }

    public func createCollection(name: String) async throws -> CreateCollectionResponse {
        let body = try encoder.encode(["name": name])
        let req = try makeRequest(path: "api/collections", method: "POST", body: body, timeout: 15)
        return try await perform(req, as: CreateCollectionResponse.self)
    }

    public func updateCollection(
        id: String,
        name: String? = nil,
        tweetURL: String? = nil,
        tweetURLs: [String]? = nil,
        included: Bool? = nil
    ) async throws -> [MediaCollection] {
        struct Payload: Encodable {
            let id: String
            let name: String?
            let tweetUrl: String?
            let tweetUrls: [String]?
            let included: Bool?
        }
        let body = try encoder.encode(
            Payload(id: id, name: name, tweetUrl: tweetURL, tweetUrls: tweetURLs, included: included)
        )
        let req = try makeRequest(path: "api/collections", method: "PATCH", body: body, timeout: 15)
        return try await perform(req, as: CollectionsResponse.self).collections
    }

    public func deleteCollection(id: String) async throws -> [MediaCollection] {
        let req = try makeRequest(
            path: "api/collections",
            queryItems: [URLQueryItem(name: "id", value: id)],
            method: "DELETE",
            timeout: 15
        )
        return try await perform(req, as: CollectionsResponse.self).collections
    }

    public func fetchScrapeStatus() async throws -> ScrapeStatusResponse {
        let req = try makeRequest(path: "api/scrape", timeout: 12)
        return try await perform(req, as: ScrapeStatusResponse.self)
    }

    public func requestScrape(listNum: String, targetCount: Int = 30) async throws -> ScrapeStatusResponse {
        struct Payload: Encodable {
            let list_num: String
            let target_count: Int
        }
        let body = try encoder.encode(Payload(list_num: listNum, target_count: targetCount))
        let req = try makeRequest(path: "api/scrape", method: "POST", body: body, timeout: 15)
        return try await perform(req, as: ScrapeStatusResponse.self)
    }
}
