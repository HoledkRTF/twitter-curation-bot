import AVFoundation
import CoreImage
import Foundation
import Observation
import UIKit
import CurationCore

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
        var videoOutput: AVPlayerItemVideoOutput?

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
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    var currentTime: Double = 0
    var duration: Double = 0
    var isBuffering: Bool = true
    var hasFailed: Bool = false
    var isScrubbing: Bool = false
    var ambientFrame: UIImage?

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

        if playing {
            slot.player.play()
        } else {
            slot.player.pause()
        }
    }

    func updatePlayback(muted: Bool, playing: Bool) {
        guard let activeID, let slot = slots[activeID] else { return }
        slot.player.isMuted = muted
        if playing {
            slot.player.play()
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
                    self.sampleAmbientFrameIfNeeded(at: cm, force: true)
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
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 4.0
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        playerItem.add(output)
        slot.videoOutput = output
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
                        self.sampleAmbientFrameIfNeeded(at: observed.currentTime(), force: true)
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
        ) { [weak slot] _ in
            slot?.player.seek(to: .zero)
            slot?.player.play()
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
                next.player.play()
            }
        } else if slot.urlIndex + 1 < item.videoURLs.count {
            let next = makeSlot(for: item, urlIndex: slot.urlIndex + 1, usingProxy: false, baseURL: baseURL, apiToken: apiToken)
            next.player.isMuted = wasMuted
            if isActive {
                attachTimeObserver(to: next.player)
                next.player.play()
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
                self.sampleAmbientFrameIfNeeded(at: time)
            }
        }
    }

    private func sampleAmbientFrameIfNeeded(at time: CMTime, force: Bool = false) {
        let now = CACurrentMediaTime()
        if !force && ambientFrame != nil && (now - lastAmbientSampleTime) < 0.5 { return }
        guard let activeID,
              let output = slots[activeID]?.videoOutput
        else { return }
        let hostTime = output.itemTime(forHostTime: now)
        let targetTime = (force || !hostTime.isValid) ? time : hostTime
        guard let buffer = output.copyPixelBuffer(forItemTime: targetTime, itemTimeForDisplay: nil) else {
            return
        }
        lastAmbientSampleTime = now
        let ciImage = CIImage(cvPixelBuffer: buffer)
        let extent = ciImage.extent
        let scale = min(1.0, 96.0 / max(1.0, max(extent.width, extent.height)))
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = scaled
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 10)
            .cropped(to: scaled.extent)
        if let cgImage = ciContext.createCGImage(blurred, from: scaled.extent) {
            ambientFrame = UIImage(cgImage: cgImage)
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
