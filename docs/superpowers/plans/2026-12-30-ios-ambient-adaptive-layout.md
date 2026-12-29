# iOS Ambient Blur, Adaptive Landscape Controls & Filter Pills Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminate dead black letterboxing on landscape clips with a soft ambient blurred backdrop, keep wide videos 100% unobstructed by switching controls to a clean horizontal bottom row for landscape media, and add instant in-app `All | Videos | Photos` filter pills.

**Architecture:** Extend `MediaSlideView` with a dimmed, heavily blurred background layer (a muted, non-interactive `PlayerLayerView` for videos or `CachedAsyncImage` for photos) only when the item is in Fit mode. Add an `isLandscape` helper on `MediaItem` (true when `width > height`). In `QueueView`, switch between the existing right-edge vertical rail (portrait/square) and a clean horizontal action row below the scrubber (landscape). Add a client-side `MediaFilter` property on `QueueViewModel` (`All | Videos | Photos`) tucked as a subtle slim pill row under the top bar — zero backend changes required.

**Tech Stack:** Swift 5.9+, SwiftUI (iOS 17.0+), AVFoundation, XcodeGen, GitHub Actions (`macos-latest`).

## Global Constraints

- Zero new dependencies; Apple system frameworks only.
- Zero changes to `web/` or `bot.py` (filtering runs client-side in `QueueViewModel` for instant 0ms switching).
- Ambient background must be non-interactive (`.allowsHitTesting(false)`), dimmed (`opacity(0.45)` + dark overlay), and heavily blurred (`.blur(radius: 42)`).
- Keep the existing `VideoScrubBar`, `VideoPlayerPool`, and `Swift-Glass` top undo pill intact.
- Update `.agents/AGENTS.md` with codename `Swift-Ambient` (v1.26.0), evicting oldest entry to stay at 5.

---

## File Structure

- Modify `ios/CurationApp/Views/Queue/MediaSlideView.swift` — Add soft ambient blurred background layer behind Fit-mode media (video uses the same `AVPlayer` instance in a second muted `.resizeAspectFill` `PlayerLayerView`; photos/albums use the current `CachedAsyncImage`).
- Modify `ios/CurationApp/ViewModels/QueueViewModel.swift` — Store `activeFilter: MediaFilter = .all`, expose `filteredItems`, `currentItem`, and `setFilter(_:)` so switching `All | Videos | Photos` is instantaneous.
- Modify `ios/CurationApp/Views/Queue/QueueView.swift` — Add slim `All | Videos | Photos` pill row under the top bar, detect `item.isLandscape`, and render either the vertical right-edge rail (portrait/square) or a clean horizontal action row below the caption & scrubber (landscape).
- Modify `.agents/AGENTS.md` — Add `Swift-Ambient` (v1.26.0) codename.

---

### Task 1: Ambient Blurred Backdrop in `MediaSlideView`

**Files:**
- Modify: `ios/CurationApp/Views/Queue/MediaSlideView.swift`

- [ ] **Step 1: Add the dimmed blurred background layer behind the main media in `MediaSlideView`**

Right after `Color(white: 0.04).ignoresSafeArea()` inside the root `ZStack`:

```swift
if !videoFillMode {
    ambientBackground
        .ignoresSafeArea()
        .allowsHitTesting(false)
}
```

Add the computed view:

```swift
@ViewBuilder
private var ambientBackground: some View {
    ZStack {
        if item.type == .video {
            PlayerLayerView(
                player: pool.player(for: item),
                videoGravity: .resizeAspectFill
            )
            .blur(radius: 42)
            .scaleEffect(1.18)
            .opacity(0.55)
        } else {
            let bgURL = item.isAlbum
                ? (item.albumURLs[safe: albumIndex] ?? item.url)
                : item.url
            CachedAsyncImage(urlString: bgURL, size: "medium", contentMode: .fill)
                .blur(radius: 42)
                .scaleEffect(1.18)
                .opacity(0.55)
        }
        Color.black.opacity(0.42)
    }
    .clipped()
}
```

Add the tiny safe-subscript helper at the bottom of `MediaSlideView.swift`:

```swift
private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Queue/MediaSlideView.swift
git commit -m "feat(ios): add ambient blurred background behind Fit-mode media"
```

---

### Task 2: Client-Side `All | Videos | Photos` Filter in `QueueViewModel`

**Files:**
- Modify: `ios/CurationApp/ViewModels/QueueViewModel.swift`

- [ ] **Step 1: Add `activeFilter`, `filteredItems`, and `currentItem` to `QueueViewModel`**

Add property:
```swift
var activeFilter: MediaFilter = .all

var filteredItems: [MediaItem] {
    switch activeFilter {
    case .all:
        return items
    case .video:
        return items.filter { $0.type == .video }
    case .photo:
        return items.filter { $0.type == .photo || $0.type == .album }
    }
}

var currentItem: MediaItem? {
    filteredItems.first
}

func setFilter(_ filter: MediaFilter) {
    activeFilter = filter
    isPlaying = true
}
```

Update `prefetchUpcoming(using:settings:)` to read from `filteredItems.dropFirst().prefix(2)` instead of `items.dropFirst().prefix(2)`.

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/ViewModels/QueueViewModel.swift
git commit -m "feat(ios): add instant client-side All/Videos/Photos filter to QueueViewModel"
```

---

### Task 3: Adaptive Landscape Action Row & Filter Pills in `QueueView`

**Files:**
- Modify: `ios/CurationApp/Views/Queue/QueueView.swift`

- [ ] **Step 1: Switch `QueueView` to read `vm.currentItem` and `vm.filteredItems`**

- Replace `vm.items.first` with `vm.currentItem` and `vm.items.count` in `captionArea` with `vm.filteredItems.count`.
- Add `isLandscape(item)` helper:
```swift
private func isLandscape(_ item: MediaItem) -> Bool {
    guard let w = item.width, let h = item.height, w > 0, h > 0 else { return false }
    return w > h
}
```
- Tuck a slim centered filter pill row (`All | Videos | Photos`) directly below the top bar inside `overlayChrome`:
```swift
HStack(spacing: 4) {
    ForEach(MediaFilter.allCases) { filter in
        Button(filter.title) {
            withAnimation(.easeInOut(duration: 0.16)) {
                vm.setFilter(filter)
            }
        }
        .font(.caption2.weight(.bold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(vm.activeFilter == filter ? Color.white.opacity(0.92) : Color.clear, in: Capsule())
        .foregroundStyle(vm.activeFilter == filter ? Color.black : Color.white.opacity(0.75))
    }
}
.padding(3)
.background(.ultraThinMaterial, in: Capsule())
.overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
.padding(.top, 8)
```
- In the bottom zone of `overlayChrome`, if `isLandscape(item)`:
  - Render `captionArea(item)` full-width (zero right-edge rail overlapping the video)
  - Render `VideoScrubBar(pool: pool)` (if video & `duration > 0`)
  - Render a clean centered horizontal action bar (`Love`, `Skip`, `Mute`, `Fit/Fill`, `Open Tweet`) with balanced spacing right below the scrubber.
- Otherwise (portrait/square): keep the existing `HStack` with `captionArea` on the left and the vertical right-edge rail on the right.

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Views/Queue/QueueView.swift
git commit -m "feat(ios): add adaptive landscape action row and media filter pills"
```

---

### Task 4: Tag `Swift-Ambient` (v1.26.0), Push & Build `.ipa`

**Files:**
- Modify: `.agents/AGENTS.md`

- [ ] **Step 1: Update `.agents/AGENTS.md`, commit, tag, and push**

Add `Swift-Ambient` (v1.26.0) at the top of `## Recent Codenames` and drop `Swift-Core` (keeping exactly 5 entries).

```bash
git add .agents/AGENTS.md
git commit -m "chore: tag Swift-Ambient v1.26.0"
git tag "Swift-Ambient"
git push origin main --tags
```

- [ ] **Step 2: Watch GitHub Actions run and download fresh `CurationApp.ipa`**

Run: `gh run list --limit 1 --workflow="Build iOS IPA"` then `gh run watch <run-id> --exit-status` and `gh run download <run-id> -n CurationApp-ipa -D .github-ipa-temp`.
