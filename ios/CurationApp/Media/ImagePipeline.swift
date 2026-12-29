import SwiftUI
import UIKit
import CurationCore

actor ImagePipeline {
    static let shared = ImagePipeline()

    private let cache: URLCache
    private let session: URLSession
    private let memoryCache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        let urlCache = URLCache(
            memoryCapacity: 50 * 1024 * 1024,
            diskCapacity: 300 * 1024 * 1024,
            diskPath: "curation_image_cache"
        )
        self.cache = urlCache
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        self.session = URLSession(configuration: config)
        self.memoryCache.countLimit = 250
    }

    func image(
        for rawURL: String,
        size: String = "large",
        baseURL: URL? = nil,
        apiToken: String? = nil,
        forceProxy: Bool = false
    ) async -> UIImage? {
        let optimized = MediaURLHelper.optimizedImageURL(rawURL, size: size)
        if let cached = memoryCache.object(forKey: optimized as NSString) {
            return cached
        }
        if let existing = inFlight[optimized] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> {
            let result = await self.fetchDecoded(
                optimized: optimized,
                baseURL: baseURL,
                apiToken: apiToken,
                forceProxy: forceProxy
            )
            if let result {
                self.memoryCache.setObject(result, forKey: optimized as NSString)
            }
            return result
        }
        inFlight[optimized] = task
        let img = await task.value
        inFlight.removeValue(forKey: optimized)
        return img
    }

    func prefetch(
        urls: [String],
        size: String = "large",
        baseURL: URL? = nil,
        apiToken: String? = nil,
        forceProxy: Bool = false
    ) {
        for url in urls.prefix(4) {
            Task { _ = await image(for: url, size: size, baseURL: baseURL, apiToken: apiToken, forceProxy: forceProxy) }
        }
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        cache.removeAllCachedResponses()
    }

    func diskUsageBytes() -> Int {
        cache.currentDiskUsage
    }

    private func fetchDecoded(
        optimized: String,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool
    ) async -> UIImage? {
        let candidates: [(URL, Bool)] = {
            var list: [(URL, Bool)] = []
            if !forceProxy, let direct = URL(string: optimized) {
                list.append((direct, false))
            }
            if let baseURL, let proxied = MediaURLHelper.proxyURL(baseURL: baseURL, target: optimized) {
                list.append((proxied, true))
            }
            return list
        }()

        for (targetURL, isProxy) in candidates {
            var req = URLRequest(url: targetURL, timeoutInterval: 15)
            req.setValue(MediaURLHelper.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(MediaURLHelper.twitterReferer, forHTTPHeaderField: "Referer")
            if isProxy, let token = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let decoded = UIImage(data: data) {
                return await decoded.byPreparingForDisplay() ?? decoded
            }
        }
        return nil
    }
}

struct CachedAsyncImage: View {
    @Environment(AppSettings.self) private var settings

    let urlString: String
    var size: String = "large"
    var contentMode: ContentMode = .fit

    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.35))
            } else {
                ProgressView()
                    .tint(.white.opacity(0.7))
            }
        }
        .task(id: "\(urlString)|\(size)|\(settings.forceProxy)") {
            uiImage = nil
            failed = false
            let img = await ImagePipeline.shared.image(
                for: urlString,
                size: size,
                baseURL: settings.normalizedBaseURL,
                apiToken: settings.apiToken,
                forceProxy: settings.forceProxy
            )
            if let img {
                uiImage = img
            } else {
                failed = true
            }
        }
    }
}
