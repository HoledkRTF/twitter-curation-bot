import Foundation

public actor ActionQueue {
    private enum Operation: Sendable {
        case swipe(SwipeAction, String)
        case undo(MediaItem, SwipeAction)
    }

    private let client: APIClient
    private let onFailure: (@Sendable (String) -> Void)?
    private var pending: [Operation] = []
    private var isDraining = false

    public init(client: APIClient, onFailure: (@Sendable (String) -> Void)? = nil) {
        self.client = client
        self.onFailure = onFailure
    }

    public var pendingCount: Int {
        pending.count + (isDraining ? 1 : 0)
    }

    public func enqueue(action: SwipeAction, tweetURL: String) {
        pending.append(.swipe(action, tweetURL))
        startDrainingIfNeeded()
    }

    public func enqueueUndo(item: MediaItem, previousAction: SwipeAction) {
        pending.append(.undo(item, previousAction))
        startDrainingIfNeeded()
    }

    public func waitUntilIdle() async {
        while isDraining || !pending.isEmpty {
            await Task.yield()
        }
    }

    private func startDrainingIfNeeded() {
        guard !isDraining else { return }
        isDraining = true
        Task {
            await drain()
        }
    }

    private func drain() async {
        while !pending.isEmpty {
            let op = pending.removeFirst()
            do {
                switch op {
                case let .swipe(action, tweetURL):
                    try await client.sendAction(action, tweetURL: tweetURL)
                case let .undo(item, previousAction):
                    try await client.sendUndo(item: item, previousAction: previousAction)
                }
            } catch {
                onFailure?(error.localizedDescription)
            }
        }
        isDraining = false
    }
}
