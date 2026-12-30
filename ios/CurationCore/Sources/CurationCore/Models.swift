import Foundation

public enum MediaType: String, Codable, Sendable {
    case video
    case photo
    case album
}

public enum MediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case video
    case photo

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: return "All"
        case .video: return "Videos"
        case .photo: return "Photos"
        }
    }
}

public struct MediaItem: Codable, Identifiable, Hashable, Sendable {
    public let tweetURL: String
    public let text: String
    public let screenName: String?
    public let type: MediaType
    public let url: String
    public let urls: [String]?
    public let thumbnailURL: String?
    public let width: Int?
    public let height: Int?
    public let durationMillis: Int?
    public let sourceList: String?
    public let sourceListNum: String?

    public var id: String { tweetURL }

    public enum CodingKeys: String, CodingKey {
        case tweetURL = "tweet_url"
        case text
        case screenName = "screen_name"
        case type
        case url
        case urls
        case thumbnailURL = "thumbnail_url"
        case width
        case height
        case durationMillis = "duration_millis"
        case sourceList = "source_list"
        case sourceListNum = "source_list_num"
    }

    public init(
        tweetURL: String,
        text: String,
        screenName: String? = nil,
        type: MediaType,
        url: String,
        urls: [String]? = nil,
        thumbnailURL: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationMillis: Int? = nil,
        sourceList: String? = nil,
        sourceListNum: String? = nil
    ) {
        self.tweetURL = tweetURL
        self.text = text
        self.screenName = screenName
        self.type = type
        self.url = url
        self.urls = urls
        self.thumbnailURL = thumbnailURL
        self.width = width
        self.height = height
        self.durationMillis = durationMillis
        self.sourceList = sourceList
        self.sourceListNum = sourceListNum
    }

    public var isAlbum: Bool {
        type == .album || (type == .photo && (urls?.count ?? 0) > 1)
    }

    public var albumURLs: [String] {
        if let urls, !urls.isEmpty { return urls }
        return [url]
    }

    public var videoURLs: [String] {
        if let urls, !urls.isEmpty { return urls }
        return [url]
    }

    public var authorHandle: String {
        if let screenName, !screenName.isEmpty, screenName != "unknown", screenName != "i" {
            return "@\(screenName)"
        }
        let parts = tweetURL.split(separator: "/").map(String.init)
        if parts.count >= 4, parts[2] != "unknown", parts[2] != "i" {
            return "@\(parts[2])"
        }
        return "View Tweet"
    }

    public var durationLabel: String? {
        guard let millis = durationMillis, millis > 0 else { return nil }
        let totalSeconds = Int((Double(millis) / 1000.0).rounded())
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    public var resolutionLabel: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(min(width, height))p"
    }
}

public struct SavedItem: Codable, Identifiable, Hashable, Sendable {
    public let tweetURL: String
    public let text: String
    public let screenName: String?
    public let type: MediaType
    public let url: String
    public let urls: [String]?
    public let thumbnailURL: String?
    public let width: Int?
    public let height: Int?
    public let durationMillis: Int?
    public let sourceList: String?
    public let sourceListNum: String?
    public let savedAt: String

    public var id: String { tweetURL }

    public enum CodingKeys: String, CodingKey {
        case tweetURL = "tweet_url"
        case text
        case screenName = "screen_name"
        case type
        case url
        case urls
        case thumbnailURL = "thumbnail_url"
        case width
        case height
        case durationMillis = "duration_millis"
        case sourceList = "source_list"
        case sourceListNum = "source_list_num"
        case savedAt = "saved_at"
    }

    public var asMediaItem: MediaItem {
        MediaItem(
            tweetURL: tweetURL,
            text: text,
            screenName: screenName,
            type: type,
            url: url,
            urls: urls,
            thumbnailURL: thumbnailURL,
            width: width,
            height: height,
            durationMillis: durationMillis,
            sourceList: sourceList,
            sourceListNum: sourceListNum
        )
    }
}

public struct MediaCollection: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let createdAt: String
    public let tweetURLs: [String]

    public enum CodingKeys: String, CodingKey {
        case id
        case name
        case createdAt = "created_at"
        case tweetURLs = "tweet_urls"
    }
}

public struct BotStats: Codable, Hashable, Sendable {
    public let loved: Int
    public let skipped: Int

    public init(loved: Int = 0, skipped: Int = 0) {
        self.loved = loved
        self.skipped = skipped
    }
}

public struct QueueResponse: Codable, Sendable {
    public let queue: [MediaItem]
    public let stats: BotStats
    public let activeList: String
    public let totalCount: Int
    public let hasMore: Bool

    public enum CodingKeys: String, CodingKey {
        case queue
        case stats
        case activeList = "active_list"
        case totalCount
        case hasMore
    }
}

public struct ActionResponse: Codable, Sendable {
    public let success: Bool
    public let remainingCount: Int
}

public struct SavedResponse: Codable, Sendable {
    public let items: [SavedItem]
    public let collections: [MediaCollection]
    public let totalCount: Int
    public let hasMore: Bool
}

public struct CollectionsResponse: Codable, Sendable {
    public let collections: [MediaCollection]
}

public struct CreateCollectionResponse: Codable, Sendable {
    public let collection: MediaCollection
    public let collections: [MediaCollection]
}

public struct ScrapeRequest: Codable, Hashable, Sendable {
    public let id: String
    public let listNum: String
    public let targetCount: Int
    public let status: String
    public let requestedAt: String
    public let updatedAt: String
    public let added: Int?
    public let message: String?

    public enum CodingKeys: String, CodingKey {
        case id
        case listNum = "list_num"
        case targetCount = "target_count"
        case status
        case requestedAt = "requested_at"
        case updatedAt = "updated_at"
        case added
        case message
    }
}

public struct ScrapeStatusResponse: Codable, Sendable {
    public let request: ScrapeRequest?
    public let listCounts: [String: Int]
    public let activeList: String?
    public let totalCount: Int?

    public enum CodingKeys: String, CodingKey {
        case request
        case listCounts
        case activeList = "active_list"
        case totalCount
    }
}

public enum MediaURLHelper {
    public static let browserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    public static let twitterReferer = "https://twitter.com/"

    public static func optimizedImageURL(_ raw: String, size: String = "large") -> String {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              host.contains("pbs.twimg.com"),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return raw }

        var items = comps.queryItems ?? []
        func upsert(_ name: String, _ value: String) {
            if let idx = items.firstIndex(where: { $0.name == name }) {
                items[idx].value = value
            } else {
                items.append(URLQueryItem(name: name, value: value))
            }
        }

        if items.contains(where: { $0.name == "format" }) {
            upsert("format", "jpg")
            upsert("name", size)
        } else {
            let extMatch = comps.path.lowercased()
            if extMatch.hasSuffix(".jpg") || extMatch.hasSuffix(".jpeg") || extMatch.hasSuffix(".png") {
                comps.path = (comps.path as NSString).deletingPathExtension
                upsert("format", "jpg")
                upsert("name", size)
            }
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url?.absoluteString ?? raw
    }

    public static func proxyURL(baseURL: URL, target: String) -> URL? {
        var comps = URLComponents(
            url: baseURL.appendingPathComponent("api/proxy"),
            resolvingAgainstBaseURL: false
        )
        comps?.queryItems = [URLQueryItem(name: "url", value: target)]
        return comps?.url
    }

    public static func normalizeBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              comps.host != nil
        else { return nil }
        while comps.path.hasSuffix("/") {
            comps.path.removeLast()
        }
        return comps.url
    }
}
