# iOS Queue UI & Video Scrubbing Redesign Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix video scrubbing and double-tap seeking, move/shrink the overlapping Undo toast so it never wraps or covers content, and redesign the Queue and Saved Detail screens into an uncluttered, iOS 26-native Reels/TikTok-style layout.

**Architecture:** Fix `VideoPlayerPool` seeking at the root by adding coalesced tolerance seeks, `isScrubbing` time-observer suppression, and an exact final seek on release. Extract a reusable `VideoScrubBar` view (`36pt` hit target, visible thumb, monospaced timestamps, `.highPriorityGesture` so card drag never steals scrubs). Rebuild `QueueView` with a single slim top bar, top-centered single-line Undo toast, right-edge `.ultraThinMaterial` vertical action rail, borderless gradient-backed caption, optional fit/fill toggle, and full-width bottom scrubber respecting iOS safe areas. Reuse `VideoScrubBar` and directional double-tap seek inside `SavedDetailViewer`.

**Tech Stack:** Swift 5.9+, SwiftUI (iOS 17.0+, native iOS 26 Liquid Glass compatible), AVFoundation, XcodeGen, GitHub Actions (`macos-latest`).

## Global Constraints

- Zero new third-party dependencies; keep Apple system frameworks only.
- Must compile cleanly with `swift test` and `xcodebuild` on `macos-latest` (`SWIFT_VERSION: "5.9"`, iOS `17.0` deployment target).
- No hardcoded magic safe-area offsets like `.padding(.top, 56)` or `.padding(.bottom, 104)` — rely on SwiftUI safe-area layout so it works cleanly on iOS 17/18 and iOS 26 floating tab bars.
- Never alter `web/` or `bot.py` in this redesign; this is strictly an iOS UI + playback fix.
- Update `.agents/AGENTS.md` (max 5 codenames) and tag the release commit after CI builds green.

---

## Root Causes Diagnosed from Real Device Screenshot & Code

1. **Can't skip ahead in video:**
   - `QueueView.swift:279-295` renders a `4pt` bar inside a `16pt` frame with no thumb, no timestamps, and a plain `.gesture` that competes with `activeCard`'s horizontal `swipeGesture`.
   - `VideoPlayerPool.swift:156,165` uses `toleranceBefore: .zero, toleranceAfter: .zero` on every drag frame without coalescing, stalling `AVPlayer` seeks while the `0.1s` periodic time observer overwrites `currentTime` mid-drag.
   - `QueueView.swift:298-303` only uses `< 30%` / `> 70%` double-tap zones (`-5s`/`+5s`), so double-tapping near the middle accidentally Likes and dismisses the video.
   - `SavedDetailViewer.swift` has no scrub bar or double-tap seek at all.
2. **Undo toast covers content and wraps "Und / o":**
   - `QueueView.swift:348-370` pins `undoToast` at `.padding(.bottom, 104)` directly over the caption box, and lacks `.lineLimit(1)` / `.fixedSize()`, causing the `Undo` button text to break onto two lines (`Und\no`).
3. **Half the screen is empty yet feels cluttered:**
   - Top area stacks 2 separate rows (`List 1 | List 2` + floating `1:34 • 480p` pill).
   - Bottom area stacks 5 horizontal layers (`Caption card` + `Undo toast` + `Scrub bar` + giant bright red/green `Skip`/`Love` candy pills + floating iOS 26 tab bar) over burned-in video subtitles.
   - Opaque rounded boxes over flat black letterboxing make the screen feel heavy and cramped instead of cinematic.

---

## File Structure

- Modify `ios/CurationApp/Media/VideoPlayerPool.swift` — Add `isScrubbing`, `beginScrubbing()`, `updateScrub(toFraction:)`, `endScrubbing(atFraction:)`, coalesced tolerance seeking, and observer suppression during scrubbing.
- Modify `ios/CurationApp/Media/PlayerLayerView.swift` — Support switching `videoGravity` smoothly between `.resizeAspect` and `.resizeAspectFill` (default `.resizeAspect` so burned-in subtitles stay uncropped).
- Create `ios/CurationApp/Views/Shared/VideoScrubBar.swift` — Reusable `36pt` touch-target scrub bar with monospaced `elapsed / total` labels, expanding track & glowing thumb while dragging, and `.highPriorityGesture`.
- Modify `ios/CurationApp/Storage/AppSettings.swift` — Add persisted `videoFillMode: Bool` (false = Fit, true = Fill) so users can toggle edge-to-edge fill.
- Modify `ios/CurationApp/Views/Queue/MediaSlideView.swift` — Remove floating `.padding(.top, 56)` duplicate badge; accept `videoGravity` and add soft top/bottom vignette scrims for clean readability without opaque boxes.
- Modify `ios/CurationApp/Views/Queue/QueueView.swift` — Full visual de-clutter: single slim top bar, top-centered single-line `Undo` toast with countdown bar, right-edge `.ultraThinMaterial` vertical action rail (`Love`, `Skip`, `Mute`, `Open Tweet`, `Fit/Fill`), borderless bottom-left caption (`@handle · 49 left` + 1-line caption with tap-to-expand), bottom `VideoScrubBar`, and widened `-10s` / `+10s` directional double-tap seek zones.
- Modify `ios/CurationApp/Views/Saved/SavedDetailViewer.swift` — Add `VideoScrubBar`, directional `-10s` / `+10s` double-tap seek, and `Fit/Fill` toggle reusing the shared components.
- Modify `.agents/AGENTS.md` — Add new codename (`Swift-Glass` v1.25.0), evicting the oldest entry to stay at 5.

---

### Task 1: Smooth Coalesced Scrubbing in `VideoPlayerPool` & `AppSettings`

**Files:**
- Modify: `ios/CurationApp/Media/VideoPlayerPool.swift`
- Modify: `ios/CurationApp/Storage/AppSettings.swift`

**Interfaces:**
- Produces on `VideoPlayerPool`:
  - `var isScrubbing: Bool`
  - `func beginScrubbing()`
  - `func updateScrub(toFraction fraction: Double)`
  - `func endScrubbing(atFraction fraction: Double)`
  - `func seek(delta: Double)` (uses active item automatically)
- Produces on `AppSettings`:
  - `var videoFillMode: Bool` (persisted in `UserDefaults`, default `false`)

- [ ] **Step 1: Add `videoFillMode` to `ios/CurationApp/Storage/AppSettings.swift`**

Inside `AppSettings.Keys`:
```swift
static let videoFillMode = "curation.videoFillMode"
```

Add property on `AppSettings`:
```swift
var videoFillMode: Bool {
    didSet { UserDefaults.standard.set(videoFillMode, forKey: Keys.videoFillMode) }
}
```

In `init()`:
```swift
self.videoFillMode = UserDefaults.standard.bool(forKey: Keys.videoFillMode)
```

- [ ] **Step 2: Add coalesced scrubbing state and methods to `ios/CurationApp/Media/VideoPlayerPool.swift`**

Add private seek-coalescing state and public `isScrubbing` flag:
```swift
private var isSeekInFlight = false
private var pendingSeek: (time: Double, exact: Bool)?

var isScrubbing: Bool = false
```

Replace `seek(item:delta:)` and `seek(item:toFraction:)` with:
```swift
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
            }
        }
    }
}
```

In `activate(...)` when `activeID != item.id`, reset scrub state:
```swift
isScrubbing = false
isSeekInFlight = false
pendingSeek = nil
```

In `reset()`, also reset:
```swift
isScrubbing = false
isSeekInFlight = false
pendingSeek = nil
```

In `attachTimeObserver(to:)`, guard against overwriting `currentTime` while scrubbing or seeking:
```swift
guard let self, !self.isScrubbing, !self.isSeekInFlight else { return }
```

- [ ] **Step 3: Commit**

```bash
git add ios/CurationApp/Storage/AppSettings.swift ios/CurationApp/Media/VideoPlayerPool.swift
git commit -m "fix(ios): coalesce AVPlayer seeks and suppress time observer during scrub"
```

---

### Task 2: Reusable `VideoScrubBar` Component

**Files:**
- Create: `ios/CurationApp/Views/Shared/VideoScrubBar.swift`

**Interfaces:**
- Produces: `VideoScrubBar(pool: VideoPlayerPool)` — self-contained interactive scrubber with `36pt` vertical touch area, monospaced `0:04` / `1:34` labels, expanding track (`4pt` → `6pt`), white thumb dot that scales up on drag, and `.highPriorityGesture` so card drag never steals scrubbing.

- [ ] **Step 1: Create `ios/CurationApp/Views/Shared/VideoScrubBar.swift`**

```swift
import SwiftUI

struct VideoScrubBar: View {
    let pool: VideoPlayerPool
    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(formatTime(pool.currentTime))
                Spacer()
                Text(formatTime(pool.duration))
            }
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(isDragging ? 0.95 : 0.65))

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fraction = min(1, max(0, pool.currentTime / max(0.01, pool.duration)))
                let trackHeight: CGFloat = isDragging ? 6 : 3.5
                let thumbSize: CGFloat = isDragging ? 16 : 10

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.28))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(.white)
                        .frame(width: width * fraction, height: trackHeight)

                    Circle()
                        .fill(.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                        .offset(x: max(0, min(width - thumbSize, width * fraction - thumbSize / 2)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                pool.beginScrubbing()
                            }
                            let next = min(1, max(0, value.location.x / width))
                            pool.updateScrub(toFraction: next)
                        }
                        .onEnded { value in
                            let final = min(1, max(0, value.location.x / width))
                            isDragging = false
                            pool.endScrubbing(atFraction: final)
                        }
                )
                .animation(.easeOut(duration: 0.12), value: isDragging)
            }
            .frame(height: 24)
        }
        .padding(.vertical, 2)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Shared/VideoScrubBar.swift
git commit -m "feat(ios): add high-priority VideoScrubBar with thumb and timestamps"
```

---

### Task 3: Clean `MediaSlideView` Framing & Scrims

**Files:**
- Modify: `ios/CurationApp/Views/Queue/MediaSlideView.swift`

**Interfaces:**
- Updates `MediaSlideView(item:pool:isPlaying:albumIndex:videoFillMode:)` (default `videoFillMode: Bool = false`).
- Removes the duplicate floating `.padding(.top, 56)` badge (now rendered inline inside the single top bar of `QueueView` / `SavedDetailViewer`).
- Adds subtle top and bottom edge gradient scrims so controls remain crisp over bright video frames with zero chunky opaque cards.

- [ ] **Step 1: Rewrite `ios/CurationApp/Views/Queue/MediaSlideView.swift`**

```swift
import AVFoundation
import SwiftUI
import CurationCore

struct MediaSlideView: View {
    let item: MediaItem
    let pool: VideoPlayerPool
    let isPlaying: Bool
    @Binding var albumIndex: Int
    var videoFillMode: Bool = false

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()

            if item.type == .video {
                PlayerLayerView(
                    player: pool.player(for: item),
                    videoGravity: videoFillMode ? .resizeAspectFill : .resizeAspect
                )
                .ignoresSafeArea()

                if pool.isBuffering && !pool.hasFailed {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }

                if pool.hasFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.yellow)
                        Text("Video failed to load")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }

                if !isPlaying && !pool.isBuffering && !pool.hasFailed {
                    Image(systemName: "play.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .padding(20)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.75))
                }
            } else if item.isAlbum {
                TabView(selection: $albumIndex) {
                    ForEach(Array(item.albumURLs.enumerated()), id: \.offset) { idx, photoURL in
                        CachedAsyncImage(
                            urlString: photoURL,
                            size: "large",
                            contentMode: videoFillMode ? .fill : .fit
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))
            } else {
                CachedAsyncImage(
                    urlString: item.url,
                    size: "large",
                    contentMode: videoFillMode ? .fill : .fit
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // Subtle edge scrims so chrome floats cleanly without opaque black boxes.
            VStack {
                LinearGradient(
                    colors: [.black.opacity(0.6), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)

                Spacer()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.55), .black.opacity(0.88)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 220)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Queue/MediaSlideView.swift
git commit -m "feat(ios): add fit/fill gravity and gradient scrims to MediaSlideView"
```

---

### Task 4: De-Cluttered `QueueView` Redesign (Single Top Bar, Top Undo Toast, Right Action Rail)

**Files:**
- Modify: `ios/CurationApp/Views/Queue/QueueView.swift`

**Design details:**
- **Single slim top bar** (safe-area aligned, zero second row):
  - Left: compact `.ultraThinMaterial` segmented capsule (`L1 | L2`)
  - Right: subtle metadata pill (`480p` for video or `1/4` for album) + circular Settings gear button
- **Compact top-center Undo toast** (positioned right below the top bar, never overlapping the video center, subtitles, or caption):
  - Single line (`Loved` / `Skipped` + crisp `Undo` pill button with `.lineLimit(1)` and `.fixedSize(horizontal: true, vertical: false)`) so `"Undo"` can NEVER wrap to `"Und\no"`.
  - Thin shrinking white progress bar along the bottom edge of the capsule (`3.0s` auto-dismiss).
- **Right-edge vertical action rail** (ergonomic thumb reach, `.ultraThinMaterial` circles with subtle hairline border — replaces the loud solid red/green candy pills):
  - `Love` (heart icon; rose tint when pressed + heart burst animation)
  - `Skip` (xmark icon)
  - `Mute / Unmute` (`speaker.slash.fill` / `speaker.wave.2.fill`)
  - `Fit / Fill` (`arrow.up.left.and.arrow.down.right` / `arrow.down.right.and.arrow.up.left`)
  - `Open Tweet` (`arrow.up.right`)
- **Minimal bottom-left metadata** (no opaque rounded box!):
  - `@handle` + subtle `49 left` count
  - 1-line caption (tap to expand smoothly up to 6 lines with subtle blur backdrop only while expanded)
- **Bottom full-width `VideoScrubBar`** above the floating tab bar safe area.
- **Double-tap seek**:
  - Left `35%`: `-10s` with directional `« 10s` pill on the left edge
  - Right `35%`: `+10s` with directional `10s »` pill on the right edge
  - Center `30%`: Love + heart burst

- [ ] **Step 1: Replace `ios/CurationApp/Views/Queue/QueueView.swift`**

```swift
import SwiftUI
import UIKit
import CurationCore

struct QueueView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase

    let isTabActive: Bool
    let openSettings: () -> Void

    @State private var vm = QueueViewModel()
    @State private var pool = VideoPlayerPool()
    @State private var dragOffset: CGSize = .zero
    @State private var albumIndex = 0
    @State private var captionExpanded = false
    @State private var heartBurstID: UUID?
    @State private var seekIndicator: SeekIndicator?

    private struct SeekIndicator: Equatable {
        let label: String
        let alignment: Alignment
    }

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()

            if settings.normalizedBaseURL == nil {
                missingServerView
            } else if vm.isLoading && vm.items.isEmpty {
                ProgressView("Loading queue…")
                    .tint(.white)
                    .foregroundStyle(.white.opacity(0.8))
            } else if let error = vm.errorMessage, vm.items.isEmpty {
                errorView(error)
            } else if let current = vm.items.first {
                activeCard(current)
            } else {
                emptyQueueView
            }
        }
        .task(id: settings.configVersion) {
            pool.reset()
            vm.configure(client: settings.apiClient)
            await vm.loadInitial()
            syncCurrentVideo()
        }
        .onChange(of: vm.items.first?.id) { _, _ in
            albumIndex = 0
            captionExpanded = false
            syncCurrentVideo()
        }
        .onChange(of: isTabActive) { _, active in
            if active {
                syncCurrentVideo()
            } else {
                pool.pauseAll()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && isTabActive {
                pool.updatePlayback(muted: settings.isMuted, playing: vm.isPlaying)
            } else {
                pool.pauseAll()
            }
        }
        .onChange(of: settings.isMuted) { _, muted in
            pool.updatePlayback(muted: muted, playing: vm.isPlaying)
        }
        .onChange(of: vm.isPlaying) { _, playing in
            pool.updatePlayback(muted: settings.isMuted, playing: playing)
        }
        .alert("Action Error", isPresented: Binding(
            get: { vm.actionError != nil },
            set: { if !$0 { vm.actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.actionError ?? "")
        }
    }

    @ViewBuilder
    private func activeCard(_ item: MediaItem) -> some View {
        ZStack {
            GeometryReader { geo in
                MediaSlideView(
                    item: item,
                    pool: pool,
                    isPlaying: vm.isPlaying,
                    albumIndex: $albumIndex,
                    videoFillMode: settings.videoFillMode
                )
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { location in
                    handleDoubleTap(location: location, width: geo.size.width, item: item)
                }
                .onTapGesture(count: 1) {
                    guard item.type == .video else { return }
                    vm.isPlaying.toggle()
                }
            }
            .offset(x: dragOffset.width, y: dragOffset.height * 0.15)
            .rotationEffect(.degrees(Double(dragOffset.width) * 0.035))
            // Keep horizontal swipe free for album paging; drag-to-rate applies to single photo/video.
            .gesture(swipeGesture(for: item), including: item.isAlbum ? .none : .all)

            stampOverlays

            if let seekIndicator {
                Text(seekIndicator.label)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: seekIndicator.alignment)
                    .padding(.horizontal, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }

            if heartBurstID != nil {
                Image(systemName: "heart.fill")
                    .font(.system(size: 84))
                    .foregroundStyle(.pink)
                    .shadow(color: .pink.opacity(0.75), radius: 22)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            overlayChrome(item)
        }
    }

    private func swipeGesture(for item: MediaItem) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard !pool.isScrubbing else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !pool.isScrubbing else {
                    dragOffset = .zero
                    return
                }
                if value.translation.width > 105 {
                    commitAction(.like, on: item)
                } else if value.translation.width < -105 {
                    commitAction(.skip, on: item)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private var stampOverlays: some View {
        let loveOpacity = min(1, max(0, (dragOffset.width - 28) / 90))
        let skipOpacity = min(1, max(0, (-dragOffset.width - 28) / 90))
        return ZStack {
            if loveOpacity > 0 {
                Text("LOVE")
                    .font(.title2.weight(.black))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.green, lineWidth: 3.5))
                    .rotationEffect(.degrees(12))
                    .opacity(loveOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 90)
                    .padding(.trailing, 28)
            }
            if skipOpacity > 0 {
                Text("SKIP")
                    .font(.title2.weight(.black))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.red, lineWidth: 3.5))
                    .rotationEffect(.degrees(-12))
                    .opacity(skipOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 90)
                    .padding(.leading, 28)
            }
        }
        .allowsHitTesting(false)
    }

    private func overlayChrome(_ item: MediaItem) -> some View {
        VStack(spacing: 0) {
            // Single clean top bar
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    listChip("1")
                    listChip("2")
                }
                .padding(3)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.6))

                Spacer()

                if let chip = topMetaChip(for: item) {
                    Text(chip)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }

                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            if let undo = vm.undoState {
                topUndoToast(undo)
                    .padding(.top, 8)
            }

            Spacer()

            // Bottom zone: minimal left caption + right vertical action rail, then full-width scrubber
            VStack(spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    captionArea(item)

                    VStack(spacing: 12) {
                        railButton(
                            systemImage: "heart.fill",
                            tint: .pink,
                            size: 48
                        ) {
                            commitAction(.like, on: item)
                        }

                        railButton(
                            systemImage: "xmark",
                            tint: .white.opacity(0.92),
                            size: 44
                        ) {
                            commitAction(.skip, on: item)
                        }

                        if item.type == .video {
                            railButton(
                                systemImage: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                tint: settings.isMuted ? .white.opacity(0.6) : .white,
                                size: 40
                            ) {
                                settings.isMuted.toggle()
                            }
                        }

                        railButton(
                            systemImage: settings.videoFillMode
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right",
                            tint: .white.opacity(0.85),
                            size: 40
                        ) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.videoFillMode.toggle()
                            }
                        }

                        if let tweetURL = URL(string: item.tweetURL) {
                            Link(destination: tweetURL) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 40, height: 40)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                            }
                        }
                    }
                }

                if item.type == .video && pool.duration > 0 {
                    VideoScrubBar(pool: pool)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private func captionArea(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.authorHandle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("• \(vm.items.count) left")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }

            if !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(item.text)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(captionExpanded ? 6 : 1)
                    .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            captionExpanded.toggle()
                        }
                    }
            }
        }
        .padding(.vertical, captionExpanded ? 8 : 2)
        .padding(.horizontal, captionExpanded ? 10 : 0)
        .background(
            captionExpanded
                ? AnyShapeStyle(.ultraThinMaterial)
                : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func railButton(
        systemImage: String,
        tint: Color,
        size: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func listChip(_ num: String) -> some View {
        Button("L\(num)") {
            Task { await vm.switchList(to: num) }
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(vm.activeList == num ? Color.white : Color.clear, in: Capsule())
        .foregroundStyle(vm.activeList == num ? Color.black : Color.white.opacity(0.78))
    }

    private func topMetaChip(for item: MediaItem) -> String? {
        if item.type == .video {
            return item.resolutionLabel
        }
        if item.isAlbum {
            return "\(albumIndex + 1)/\(item.albumURLs.count)"
        }
        return nil
    }

    private func topUndoToast(_ undo: QueueViewModel.UndoState) -> some View {
        HStack(spacing: 10) {
            Image(systemName: undo.action == .like ? "heart.fill" : "xmark")
                .font(.caption.bold())
                .foregroundStyle(undo.action == .like ? .pink : .white.opacity(0.8))

            Text(undo.action == .like ? "Loved" : "Skipped")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                vm.undoLast()
            } label: {
                Text("Undo")
                    .font(.caption.bold())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.black)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.7))
        .fixedSize(horizontal: true, vertical: false)
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: undo.id)
    }

    private func handleDoubleTap(location: CGPoint, width: CGFloat, item: MediaItem) {
        if item.type == .video && location.x < width * 0.35 {
            pool.seek(item: item, delta: -10)
            flashSeek(label: "« 10s", alignment: .leading)
        } else if item.type == .video && location.x > width * 0.65 {
            pool.seek(item: item, delta: 10)
            flashSeek(label: "10s »", alignment: .trailing)
        } else {
            commitAction(.like, on: item)
        }
    }

    private func commitAction(_ action: SwipeAction, on item: MediaItem) {
        UIImpactFeedbackGenerator(style: action == .like ? .medium : .light).impactOccurred()
        if action == .like {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.62)) {
                heartBurstID = UUID()
            }
            Task {
                try? await Task.sleep(for: .milliseconds(420))
                withAnimation { heartBurstID = nil }
            }
        }
        dragOffset = .zero
        vm.perform(action, on: item)
    }

    private func flashSeek(label: String, alignment: Alignment) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        withAnimation(.easeOut(duration: 0.14)) {
            seekIndicator = SeekIndicator(label: label, alignment: alignment)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation(.easeIn(duration: 0.18)) {
                if seekIndicator?.label == label { seekIndicator = nil }
            }
        }
    }

    private func syncCurrentVideo() {
        guard isTabActive, let current = vm.items.first else {
            pool.pauseAll()
            return
        }
        pool.activate(
            item: current,
            baseURL: settings.normalizedBaseURL,
            apiToken: settings.apiToken,
            forceProxy: settings.forceProxy,
            muted: settings.isMuted,
            playing: vm.isPlaying
        )
        vm.prefetchUpcoming(using: pool, settings: settings)
    }

    private var emptyQueueView: some View {
        VStack(spacing: 14) {
            if let undo = vm.undoState {
                topUndoToast(undo)
            }
            Text("Queue All Cleared")
                .font(.title2.bold())
            Text("Run /scrape on Telegram or refresh later.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Refresh") {
                Task { await vm.loadInitial() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .padding()
    }

    private var missingServerView: some View {
        VStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Connect Your Backend")
                .font(.title3.bold())
            Text("Enter your deployed Next.js web URL in Settings to start curating.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Settings", action: openSettings)
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
        }
        .padding(32)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Text(message)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await vm.loadInitial() }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .padding(32)
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Queue/QueueView.swift
git commit -m "feat(ios): redesign QueueView with action rail, clean top bar, and top undo pill"
```

---

### Task 5: Reuse `VideoScrubBar`, Directional Seek & `Fit/Fill` in `SavedDetailViewer`

**Files:**
- Modify: `ios/CurationApp/Views/Saved/SavedDetailViewer.swift`

- [ ] **Step 1: Add `VideoScrubBar`, `-10s`/`+10s` double-tap seek, and `Fit/Fill` toggle to `SavedDetailViewer.swift`**

In `SavedDetailViewer`, add `@State private var seekLabel: String?` and `@State private var seekAlignment: Alignment = .center`, pass `videoFillMode: settings.videoFillMode` into `MediaSlideView`, wrap `MediaSlideView` in `GeometryReader` with double-tap `-10s`/`+10s` seek (left 35% / right 35%) + single-tap pause/play, overlay `VideoScrubBar(pool: pool)` at the bottom safe area when `item.type == .video && pool.duration > 0`, and add a `Fit/Fill` toolbar button.

```swift
            ZStack {
                Color(white: 0.04).ignoresSafeArea()

                GeometryReader { geo in
                    MediaSlideView(
                        item: item.asMediaItem,
                        pool: pool,
                        isPlaying: isPlaying,
                        albumIndex: $albumIndex,
                        videoFillMode: settings.videoFillMode
                    )
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        guard item.type == .video else { return }
                        if location.x < geo.size.width * 0.35 {
                            pool.seek(item: item.asMediaItem, delta: -10)
                            seekAlignment = .leading
                            seekLabel = "« 10s"
                        } else if location.x > geo.size.width * 0.65 {
                            pool.seek(item: item.asMediaItem, delta: 10)
                            seekAlignment = .trailing
                            seekLabel = "10s »"
                        } else {
                            isPlaying.toggle()
                        }
                        if seekLabel != nil {
                            let active = seekLabel
                            Task {
                                try? await Task.sleep(for: .milliseconds(550))
                                if seekLabel == active { seekLabel = nil }
                            }
                        }
                    }
                    .onTapGesture(count: 1) {
                        guard item.type == .video else { return }
                        isPlaying.toggle()
                    }
                }

                if let seekLabel {
                    Text(seekLabel)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: seekAlignment)
                        .padding(.horizontal, 28)
                        .allowsHitTesting(false)
                }

                if item.type == .video && pool.duration > 0 {
                    VStack {
                        Spacer()
                        VideoScrubBar(pool: pool)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }
                }
            }
```

And in `ToolbarItemGroup(placement: .topBarTrailing)` add:
```swift
Button {
    withAnimation(.easeInOut(duration: 0.18)) {
        settings.videoFillMode.toggle()
    }
} label: {
    Image(
        systemName: settings.videoFillMode
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
    )
}
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Saved/SavedDetailViewer.swift
git commit -m "feat(ios): add VideoScrubBar, double-tap seek, and fit/fill to SavedDetailViewer"
```

---

### Task 6: Shorten Undo Timeout, Tag `Swift-Glass` & Build New `.ipa`

**Files:**
- Modify: `ios/CurationApp/ViewModels/QueueViewModel.swift` (shorten undo toast timeout from `4.5s` → `3.0s`)
- Modify: `.agents/AGENTS.md` (add `Swift-Glass` v1.25.0, evict `Swift-Flow` to stay at 5)

- [ ] **Step 1: Shorten undo timeout in `QueueViewModel.swift`**

Change `try? await Task.sleep(for: .seconds(4.5))` to `try? await Task.sleep(for: .seconds(3.0))`.

- [ ] **Step 2: Update `.agents/AGENTS.md`, commit, tag, and push to trigger GitHub Actions**

```bash
git add ios/CurationApp/ViewModels/QueueViewModel.swift .agents/AGENTS.md
git commit -m "feat(ios): shorten undo pill duration and tag Swift-Glass (v1.25.0)"
git tag "Swift-Glass"
git push origin main --tags
```

- [ ] **Step 3: Watch GitHub Actions run, download new `CurationApp.ipa`, and verify layout on device**

Run: `gh run list --limit 1 --workflow="Build iOS IPA"` then `gh run watch <run-id> --exit-status` and `gh run download <run-id> -n CurationApp-ipa -D .github-ipa-temp`.
Verify on iPhone:
1. Scrub bar drags smoothly without triggering Skip/Love and seeks cleanly on release.
2. Double-tap left/right edges jumps `-10s` / `+10s` with crisp side capsule feedback.
3. Undo toast sits single-line at top-center (`Loved · Undo`) with no wrapping and no overlap.
4. Caption sits borderless at bottom-left, action rail floats neatly on the right, and the Fit/Fill toggle expands portrait/wide clips cleanly.

---

## Self-Review Checklist
- Scrubbing root cause fixed: coalesced tolerance seeks + `isScrubbing` observer guard + `.highPriorityGesture` + `36pt` thumb hit target + `0:04 / 1:34` timestamps.
- Undo toast root cause fixed: single-line `.fixedSize(horizontal: true, vertical: false)`, moved to top-center below single top bar, shortened to `3.0s`.
- Visual clutter root cause fixed: 2 top rows → 1 bar, 5 bottom layers → borderless caption + scrubber + right-edge `.ultraThinMaterial` rail, Fit/Fill toggle for edge-to-edge viewing.
- Zero new dependencies; `SavedDetailViewer` reuses `VideoScrubBar` and `videoFillMode`.
