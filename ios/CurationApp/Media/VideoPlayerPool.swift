import AVFoundation
import CoreImage
import Foundation
import Observation
import UIKit
import CurationCore

enum PlaybackSpeed {
    static let supportedRates: [Double] = [0.5, 1.0, 1.5, 2.0]
    static let holdBoostRate: Double = 2.0

    static func label(_ rate: Double) -> String {
        let text = rate == rate.rounded() ? String(format: "%.0f", rate) : String(format: "%g", rate)
        return "\(text)×"
    }
}

@Observable
@MainActor
final class VideoPlayerPool {
    private final class Slot {
        let player = AVPlayer()
        let item: MediaItem
        var urlIndex: Int
        var usingProxy: Bool
        var statusObserver: NSKeyValueObservation?
        var endObserver: NSObjectProtocol?
        var asset: AVURLAsset?

        init(item: MediaItem, urlIndex: Int, usingProxy: Bool) {
            self.item = item
            self.urlIndex = urlIndex
            self.usingProxy = usingProxy
            self.player.automaticallyWaitsToMinimizeStalling = false
            self.player.actionAtItemEnd = .none
        }

        func teardown() {
            statusObserver?.invalidate()
            statusObserver = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    private var slots: [String: Slot] = [:]
    private var slotOrder: [String] = []
    private var activeID: String?
    private var timeObserver: Any?
    private weak var observedPlayer: AVPlayer?
    private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?
    private var isSeekInFlight = false
    private var pendingSeek: (time: Double, exact: Bool)?
    private var lastAmbientSampleTime: CFTimeInterval = 0
    private var ambientTask: Task<Void, Never>?
    private nonisolated static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    var currentTime: Double = 0
    var duration: Double = 0
    var isBuffering: Bool = true
    var hasFailed: Bool = false
    var isScrubbing: Bool = false
    var ambientFrame: UIImage?
    var playbackRate: Double = 1.0
    var isHoldingBoost: Bool = false
    private var isPlaybackRequested = true

    private let maxSlots = 3

    init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evictInactive()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func player(for item: MediaItem) -> AVPlayer? {
        slots[item.id]?.player
    }

    func preload(items: [MediaItem], baseURL: URL?, apiToken: String?, forceProxy: Bool) {
        for item in items where item.type == .video {
            if slots[item.id] != nil { continue }
            let slot = makeSlot(for: item, urlIndex: 0, usingProxy: forceProxy, baseURL: baseURL, apiToken: apiToken)
            slot.player.isMuted = true
            slot.player.pause()
        }
        trimSlots(keepID: activeID)
    }

    func activate(
        item: MediaItem,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool,
        muted: Bool,
        playing: Bool
    ) {
        guard item.type == .video else {
            pauseAll()
            activeID = nil
            isHoldingBoost = false
            return
        }

        if activeID != item.id {
            removeTimeObserver()
            currentTime = 0
            duration = Double(item.durationMillis ?? 0) / 1000.0
            hasFailed = false
            isBuffering = true
            isScrubbing = false
            isSeekInFlight = false
            pendingSeek = nil
            isHoldingBoost = false
            ambientTask?.cancel()
            ambientTask = nil
            ambientFrame = nil
            lastAmbientSampleTime = 0
        }

        activeID = item.id
        for (id, slot) in slots where id != item.id {
            slot.player.pause()
            slot.player.isMuted = true
        }

        let slot = slots[item.id] ?? makeSlot(
            for: item,
            urlIndex: 0,
            usingProxy: forceProxy,
            baseURL: baseURL,
            apiToken: apiToken
        )

        slot.player.isMuted = muted
        if slot.player.currentItem?.status == .readyToPlay {
            isBuffering = false
            if let seconds = slot.player.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 {
                duration = seconds
            }
        }
        attachTimeObserver(to: slot.player)
        if ambientFrame == nil {
            refreshAmbientFrame(for: item, at: CMTime(seconds: max(0.2, currentTime), preferredTimescale: 600), force: true)
        }

        isPlaybackRequested = playing
        applyPlaybackRate()
    }

    func updatePlayback(muted: Bool, playing: Bool) {
        guard let activeID, let slot = slots[activeID] else { return }
        slot.player.isMuted = muted
        isPlaybackRequested = playing
        applyPlaybackRate()
    }

    func setPlaybackRate(_ rate: Double, playing: Bool) {
        playbackRate = rate
        guard activeID != nil else { return }
        isPlaybackRequested = playing
        applyPlaybackRate()
    }

    func beginHoldBoost() {
        guard let activeID, slots[activeID] != nil else { return }
        isHoldingBoost = true
        applyPlaybackRate()
    }

    func endHoldBoost(playing: Bool) {
        guard isHoldingBoost else { return }
        isHoldingBoost = false
        isPlaybackRequested = playing
        applyPlaybackRate()
    }

    private func applyPlaybackRate() {
        guard let activeID, let slot = slots[activeID] else { return }
        if isPlaybackRequested || isHoldingBoost {
            let rate = isHoldingBoost ? PlaybackSpeed.holdBoostRate : playbackRate
            slot.player.rate = Float(rate)
        } else {
            slot.player.pause()
        }
    }

    func pauseAll() {
        for slot in slots.values {
            slot.player.pause()
        }
    }

    func beginScrubbing() {
        isScrubbing = true
    }

    func updateScrub(toFraction fraction: Double) {
        guard duration > 0 else { return }
        let clamped = max(0, min(1, fraction))
        let target = clamped * duration
        currentTime = target
        enqueueSeek(to: target, exact: false)
    }

    func endScrubbing(atFraction fraction: Double) {
        guard duration > 0 else {
            isScrubbing = false
            return
        }
        let clamped = max(0, min(1, fraction))
        let target = clamped * duration
        currentTime = target
        isScrubbing = false
        enqueueSeek(to: target, exact: true)
    }

    func seek(item: MediaItem, delta: Double) {
        guard activeID == item.id || slots[item.id] != nil else { return }
        let maxTime = duration > 0 ? duration : .greatestFiniteMagnitude
        let target = max(0, min(maxTime, currentTime + delta))
        currentTime = target
        enqueueSeek(to: target, exact: true)
    }

    func seek(item: MediaItem, toFraction fraction: Double) {
        guard slots[item.id] != nil, duration > 0 else { return }
        let target = max(0, min(1, fraction)) * duration
        currentTime = target
        enqueueSeek(to: target, exact: true)
    }

    private func enqueueSeek(to seconds: Double, exact: Bool) {
        guard let activeID, let slot = slots[activeID] else { return }
        if isSeekInFlight {
            pendingSeek = (seconds, exact)
            return
        }
        isSeekInFlight = true
        let cm = CMTime(seconds: seconds, preferredTimescale: 600)
        let tolerance = exact ? CMTime.zero : CMTime(seconds: 0.25, preferredTimescale: 600)
        slot.player.seek(to: cm, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeekInFlight = false
                if let next = self.pendingSeek {
                    self.pendingSeek = nil
                    self.enqueueSeek(to: next.time, exact: next.exact)
                } else {
                    self.refreshAmbientFrameForActive(at: cm, force: true)
                }
            }
        }
    }

    func reset() {
        removeTimeObserver()
        for slot in slots.values { slot.teardown() }
        slots.removeAll()
        slotOrder.removeAll()
        activeID = nil
        currentTime = 0
        duration = 0
        isBuffering = true
        hasFailed = false
        isScrubbing = false
        isSeekInFlight = false
        pendingSeek = nil
        isHoldingBoost = false
        isPlaybackRequested = true
        ambientTask?.cancel()
        ambientTask = nil
        ambientFrame = nil
        lastAmbientSampleTime = 0
    }

    private func evictInactive() {
        let keep = activeID
        for id in Array(slots.keys) where id != keep {
            slots[id]?.teardown()
            slots.removeValue(forKey: id)
            slotOrder.removeAll { $0 == id }
        }
    }

    private func trimSlots(keepID: String?) {
        while slots.count > maxSlots {
            guard let evictID = slotOrder.first(where: { $0 != keepID }) else { break }
            slots[evictID]?.teardown()
            slots.removeValue(forKey: evictID)
            slotOrder.removeAll { $0 == evictID }
        }
    }

    private func makeSlot(
        for item: MediaItem,
        urlIndex: Int,
        usingProxy: Bool,
        baseURL: URL?,
        apiToken: String?
    ) -> Slot {
        let rawList = item.videoURLs
        let rawURL = rawList[min(urlIndex, rawList.count - 1)]
        let resolvedURL: URL? = {
            if usingProxy, let baseURL {
                return MediaURLHelper.proxyURL(baseURL: baseURL, target: rawURL)
            }
            return URL(string: rawURL)
        }()

        let slot = Slot(item: item, urlIndex: urlIndex, usingProxy: usingProxy)
        slots[item.id]?.teardown()
        slots[item.id] = slot
        slotOrder.removeAll { $0 == item.id }
        slotOrder.append(item.id)

        guard let resolvedURL else {
            if item.id == activeID {
                hasFailed = true
                isBuffering = false
            }
            return slot
        }

        var headers: [String: String] = [
            "User-Agent": MediaURLHelper.browserUserAgent,
            "Referer": MediaURLHelper.twitterReferer,
        ]
        if usingProxy, let token = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }

        let asset = AVURLAsset(url: resolvedURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        slot.asset = asset
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 4.0
        slot.player.replaceCurrentItem(with: playerItem)

        slot.statusObserver = playerItem.observe(\.status, options: [.new]) { [weak self, weak slot] observed, _ in
            Task { @MainActor in
                guard let self, let slot, self.slots[item.id] === slot else { return }
                switch observed.status {
                case .readyToPlay:
                    if self.activeID == item.id {
                        self.isBuffering = false
                        self.hasFailed = false
                        let sec = observed.duration.seconds
                        if sec.isFinite && sec > 0 { self.duration = sec }
                        self.refreshAmbientFrame(for: item, at: observed.currentTime(), force: self.ambientFrame == nil)
                        self.applyPlaybackRate()
                    }
                case .failed:
                    self.handleFailure(item: item, slot: slot, baseURL: baseURL, apiToken: apiToken)
                default:
                    break
                }
            }
        }

        slot.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self, weak slot] _ in
            Task { @MainActor in
                guard let slot else { return }
                slot.player.seek(to: .zero)
                guard let self else { return }
                self.applyPlaybackRate()
            }
        }

        trimSlots(keepID: activeID)
        return slot
    }

    private func handleFailure(item: MediaItem, slot: Slot, baseURL: URL?, apiToken: String?) {
        let wasMuted = slot.player.isMuted
        let isActive = activeID == item.id

        if !slot.usingProxy, baseURL != nil {
            let next = makeSlot(for: item, urlIndex: slot.urlIndex, usingProxy: true, baseURL: baseURL, apiToken: apiToken)
            next.player.isMuted = wasMuted
            if isActive {
                attachTimeObserver(to: next.player)
                applyPlaybackRate()
            }
        } else if slot.urlIndex + 1 < item.videoURLs.count {
            let next = makeSlot(for: item, urlIndex: slot.urlIndex + 1, usingProxy: false, baseURL: baseURL, apiToken: apiToken)
            next.player.isMuted = wasMuted
            if isActive {
                attachTimeObserver(to: next.player)
                applyPlaybackRate()
            }
        } else if isActive {
            hasFailed = true
            isBuffering = false
        }
    }

    private func attachTimeObserver(to player: AVPlayer) {
        if observedPlayer === player { return }
        removeTimeObserver()
        observedPlayer = player
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak player] time in
            Task { @MainActor in
                guard let self, !self.isScrubbing, !self.isSeekInFlight else { return }
                let sec = time.seconds
                if sec.isFinite { self.currentTime = sec }
                if let total = player?.currentItem?.duration.seconds, total.isFinite, total > 0 {
                    self.duration = total
                }
                self.refreshAmbientFrameForActive(at: time, force: false)
            }
        }
    }

    private func refreshAmbientFrameForActive(at time: CMTime, force: Bool) {
        guard let activeID, let item = slots[activeID]?.item else { return }
        refreshAmbientFrame(for: item, at: time, force: force)
    }

    private func refreshAmbientFrame(for item: MediaItem, at time: CMTime, force: Bool) {
        let now = CACurrentMediaTime()
        if !force && ambientFrame != nil && (now - lastAmbientSampleTime) < 3.0 { return }
        if !force && ambientTask != nil { return }
        guard let asset = slots[item.id]?.asset else { return }
        lastAmbientSampleTime = now
        let targetSeconds = time.seconds.isFinite && time.seconds >= 0 ? time.seconds : 0.2
        let targetTime = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        ambientTask?.cancel()
        ambientTask = Task.detached(priority: .utility) { [weak self] in
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 120, height: 120)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 2.0, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 2.0, preferredTimescale: 600)
            guard let (cgImage, _) = try? await generator.image(at: targetTime),
                  !Task.isCancelled
            else {
                await MainActor.run { self?.ambientTask = nil }
                return
            }
            let ciImage = CIImage(cgImage: cgImage)
            let blurred = ciImage
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 10)
                .cropped(to: ciImage.extent)
            let rendered = Self.sharedCIContext.createCGImage(blurred, from: ciImage.extent).map(UIImage.init(cgImage:))
            await MainActor.run {
                guard let self else { return }
                self.ambientTask = nil
                guard self.activeID == item.id, let rendered else { return }
                self.ambientFrame = rendered
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver, let observedPlayer {
            observedPlayer.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observedPlayer = nil
    }
}
