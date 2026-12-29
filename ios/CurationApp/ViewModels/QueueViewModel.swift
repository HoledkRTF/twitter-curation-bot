import Foundation
import Observation
import CurationCore

@Observable
@MainActor
final class QueueViewModel {
    struct UndoState: Identifiable {
        let id = UUID()
        let item: MediaItem
        let action: SwipeAction
    }

    var items: [MediaItem] = []
    var activeList: String = "1"
    var activeFilter: MediaFilter = .all
    var isLoading = false
    var errorMessage: String?
    var actionError: String?
    var undoState: UndoState?
    var isPlaying = true
    var lastSyncedAt: Date?
    var isScraping = false
    var scrapeMessage: String?

    var listItems: [MediaItem] {
        items.filter { ($0.sourceListNum ?? "1") == activeList }
    }

    var filteredItems: [MediaItem] {
        let scoped = listItems
        switch activeFilter {
        case .all:
            return scoped
        case .video:
            return scoped.filter { $0.type == .video }
        case .photo:
            return scoped.filter { $0.type == .photo || $0.type == .album }
        }
    }

    var currentItem: MediaItem? {
        filteredItems.first
    }

    func setFilter(_ filter: MediaFilter) {
        activeFilter = filter
        isPlaying = true
    }

    private var actionQueue: ActionQueue?
    private var configuredClient: APIClient?
    private var undoClearTask: Task<Void, Never>?
    private var scrapePollTask: Task<Void, Never>?
    private var lastAutoScrapeByList: [String: Date] = [:]
    private var hasMore = false
    private var nextOffset = 0
    private var isLoadingMore = false

    func configure(client: APIClient?) {
        configuredClient = client
        guard let client else {
            actionQueue = nil
            return
        }
        actionQueue = ActionQueue(client: client) { [weak self] msg in
            Task { @MainActor in
                self?.actionError = msg
            }
        }
    }

    func loadInitial() async {
        guard let client = configuredClient else {
            items = []
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.fetchQueue(limit: 40, offset: 0)
            items = res.queue
            activeList = res.activeList
            hasMore = res.hasMore
            nextOffset = res.queue.count
            lastSyncedAt = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func refreshInBackground(force: Bool = false) async {
        guard !isLoading, let client = configuredClient else { return }
        if !force, let last = lastSyncedAt, Date().timeIntervalSince(last) < 15 { return }
        if let actionQueue, await actionQueue.pendingCount > 0 { return }

        do {
            let res = try await client.fetchQueue(limit: 60, offset: 0)
            // Re-check pending actions after network hop so we never resurrect an optimistic swipe.
            if let actionQueue, await actionQueue.pendingCount > 0 { return }
            items = res.queue
            hasMore = res.hasMore
            nextOffset = res.queue.count
            lastSyncedAt = Date()
        } catch {
            // Silent background sync keeps current queue visible on transient failures.
        }
    }

    func autoScrapeIfEmpty() {
        guard !isLoading, !isScraping, listItems.isEmpty, configuredClient != nil else { return }
        let target = activeList
        if let last = lastAutoScrapeByList[target], Date().timeIntervalSince(last) < 60 { return }
        lastAutoScrapeByList[target] = Date()
        Task { await triggerScrape(forList: target) }
    }

    func triggerScrape(forList listNum: String) async {
        guard !isScraping, let client = configuredClient else { return }
        isScraping = true
        scrapeMessage = "Syncing List \(listNum) from Telegram bot…"
        scrapePollTask?.cancel()

        do {
            let initial = try await client.requestScrape(listNum: listNum, targetCount: 30)
            if let msg = initial.request?.message, !msg.isEmpty {
                scrapeMessage = msg
            }
            scrapePollTask = Task { [weak self] in
                guard let self else { return }
                for _ in 0..<24 {
                    try? await Task.sleep(for: .seconds(3))
                    if Task.isCancelled { return }
                    guard let statusRes = try? await client.fetchScrapeStatus(),
                          let req = statusRes.request,
                          req.listNum == listNum
                    else { continue }
                    self.scrapeMessage = req.message
                    if req.status == "done" {
                        await self.loadInitial()
                        self.isScraping = false
                        return
                    }
                    if req.status == "error" {
                        self.isScraping = false
                        return
                    }
                }
                self.scrapeMessage = "Waiting for Telegram bot sync. Make sure bot.py is redeployed, then tap Refresh."
                self.isScraping = false
            }
        } catch {
            scrapeMessage = error.localizedDescription
            isScraping = false
        }
    }

    func loadMoreIfNeeded() async {
        guard hasMore, !isLoadingMore, items.count <= 10, let client = configuredClient else { return }
        isLoadingMore = true
        do {
            let res = try await client.fetchQueue(limit: 40, offset: nextOffset)
            let existing = Set(items.map(\.tweetURL))
            let fresh = res.queue.filter { !existing.contains($0.tweetURL) }
            items.append(contentsOf: fresh)
            hasMore = res.hasMore
            nextOffset += res.queue.count
        } catch {
            actionError = error.localizedDescription
        }
        isLoadingMore = false
    }

    func perform(_ action: SwipeAction, on item: MediaItem) {
        items.removeAll { $0.tweetURL == item.tweetURL }
        isPlaying = true
        actionError = nil

        undoClearTask?.cancel()
        undoState = UndoState(item: item, action: action)
        undoClearTask = Task {
            try? await Task.sleep(for: .seconds(3.0))
            if !Task.isCancelled {
                undoState = nil
            }
        }

        if let actionQueue {
            Task { await actionQueue.enqueue(action: action, tweetURL: item.tweetURL) }
        }
        Task { await loadMoreIfNeeded() }
    }

    func undoLast() {
        guard let undoState else { return }
        undoClearTask?.cancel()
        self.undoState = nil
        items.insert(undoState.item, at: 0)
        isPlaying = true
        if let actionQueue {
            Task { await actionQueue.enqueueUndo(item: undoState.item, previousAction: undoState.action) }
        }
    }

    func switchList(to target: String) async {
        guard target != activeList, let client = configuredClient else { return }
        activeList = target
        scrapeMessage = nil
        do {
            try await client.switchList(target)
            await refreshInBackground(force: true)
            autoScrapeIfEmpty()
        } catch {
            actionError = error.localizedDescription
        }
    }

    func prefetchUpcoming(using pool: VideoPlayerPool, settings: AppSettings) {
        let upcoming = Array(filteredItems.dropFirst().prefix(2))
        pool.preload(
            items: upcoming,
            baseURL: settings.normalizedBaseURL,
            apiToken: settings.apiToken,
            forceProxy: settings.forceProxy
        )
        let photoURLs = upcoming.flatMap { $0.type == .video ? [] : $0.albumURLs }
        if !photoURLs.isEmpty {
            Task {
                await ImagePipeline.shared.prefetch(
                    urls: photoURLs,
                    size: "large",
                    baseURL: settings.normalizedBaseURL,
                    apiToken: settings.apiToken,
                    forceProxy: settings.forceProxy
                )
            }
        }
    }
}
