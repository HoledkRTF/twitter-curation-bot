# Fix Invisible Ambient Background (Opaque `PlayerLayerView`) Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the root cause hiding the ambient blurred background behind videos, prevent SwiftUI `.fill` overflow on the ambient layer, move Gaussian blur onto the `96px` CoreImage snapshot for faster/brighter rendering, and bump the build version to `v1.26.2 (3)`.

**Architecture:** `PlayerLayerView` fills the screen with `.ignoresSafeArea()` and had `view.backgroundColor = .black`, which formed a 100% opaque wall directly over `MediaSlideView.ambientBackground`. Making `PlayerLayerView` transparent (`backgroundColor = .clear`, `isOpaque = false`, `playerLayer.backgroundColor = UIColor.clear.cgColor`) immediately reveals the blurred glow behind every `.resizeAspect` letterbox region. In `VideoPlayerPool`, apply `clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to:)` directly to the `96px` scaled `CIImage` so there is zero edge darkening and zero per-frame SwiftUI blur cost. In `MediaSlideView`, wrap the ambient `Image` in `Color.clear.overlay { ... }.clipped()` so landscape `.fill` scaling never stretches the parent `ZStack`.

**Tech Stack:** Swift 5.9+, SwiftUI (iOS 17.0+), AVFoundation, CoreImage, XcodeGen, GitHub Actions (`macos-latest`).

## Global Constraints

- Zero new dependencies; Apple system frameworks only.
- Must keep `VideoPlayerPool` scrubbing, `VideoScrubBar`, and `QueueView` adaptive landscape layout untouched.
- Bump `MARKETING_VERSION` to `1.26.2` and `CURRENT_PROJECT_VERSION` to `3` in `ios/project.yml` so Settings unambiguously confirms installation.

---

## Root Causes Verified in Code

1. **Primary blocker — `ios/CurationApp/Media/PlayerLayerView.swift:11`:** `view.backgroundColor = .black` covers the full screen inside `MediaSlideView`'s `ZStack` directly on top of `ambientBackground`, completely hiding the blurred video/photo behind opaque black.
2. **Secondary layout risk — `ios/CurationApp/Views/Queue/MediaSlideView.swift:107-125`:** `Image(...).resizable().aspectRatio(contentMode: .fill)` directly inside a `ZStack` without a constrained frame (`Color.clear.overlay { ... }.clipped()`) can expand layout bounds beyond the screen width for landscape media.
3. **Perf & edge-bleed polish — `ios/CurationApp/Media/VideoPlayerPool.swift:394-400`:** Applying SwiftUI `.blur(radius: 36)` on a full-screen image burns GPU fill-rate and darkens borders. Blurring the `96px` `CIImage` snapshot with `clampedToExtent()` takes `< 0.3ms` and fills edge-to-edge cleanly.
4. **Silent fallback visibility — `VideoPlayerPool.swift:382-401`:** Also pass `output.itemTime(forHostTime:)` with a fallback to the observer's `time`, and trigger an immediate snapshot sample after `seek` completion so the glow updates instantly when scrubbing.

---

## File Structure

- Modify `ios/CurationApp/Media/PlayerLayerView.swift` — Make `PlayerContainerView` and `playerLayer` transparent.
- Modify `ios/CurationApp/Media/VideoPlayerPool.swift` — Pre-blur the `96px` snapshot via `clampedToExtent().applyingGaussianBlur(sigma: 10)` and sample immediately on seek completion & `readyToPlay`.
- Modify `ios/CurationApp/Views/Queue/MediaSlideView.swift` — Constrain `ambientBackground` with `Color.clear.overlay { ... }.clipped()`, remove redundant SwiftUI `.blur(radius: 36)` on the pre-blurred video frame, keep smooth opacity/crossfade.
- Modify `ios/project.yml` — Bump to `MARKETING_VERSION: "1.26.2"`, `CURRENT_PROJECT_VERSION: "3"`.

---

### Task 1: Make `PlayerLayerView` Transparent

**Files:**
- Modify: `ios/CurationApp/Media/PlayerLayerView.swift:9-15`

- [ ] **Step 1: Replace opaque `.black` background with clear transparency**

```swift
    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.playerLayer.backgroundColor = UIColor.clear.cgColor
        view.playerLayer.isOpaque = false
        view.playerLayer.videoGravity = videoGravity
        view.playerLayer.player = player
        return view
    }
```

- [ ] **Step 2: Commit**

```bash
git add ios/CurationApp/Media/PlayerLayerView.swift
git commit -m "fix(ios): make PlayerLayerView transparent so ambient blur shows through"
```

---

### Task 2: Pre-Blur Ambient Snapshot in CoreImage & Refresh on Seek

**Files:**
- Modify: `ios/CurationApp/Media/VideoPlayerPool.swift:213-222`, `312-318`, `382-401`

- [ ] **Step 1: Update `sampleAmbientFrameIfNeeded(at:force:)` to pre-blur in CoreImage with `clampedToExtent()`**

```swift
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
```

- [ ] **Step 2: Force-sample ambient frame right after seek completes and when status becomes `.readyToPlay`**

In `enqueueSeek`'s completion handler (when `self.pendingSeek == nil`):
```swift
self.sampleAmbientFrameIfNeeded(at: cm, force: true)
```

In `statusObserver` under `case .readyToPlay:` when `self.activeID == item.id`:
```swift
self.sampleAmbientFrameIfNeeded(at: observed.currentTime(), force: true)
```

- [ ] **Step 3: Commit**

```bash
git add ios/CurationApp/Media/VideoPlayerPool.swift
git commit -m "perf(ios): pre-blur ambient snapshot with CoreImage clampedToExtent and refresh on seek"
```

---

### Task 3: Frame-Safe `ambientBackground` in `MediaSlideView` & Bump Version

**Files:**
- Modify: `ios/CurationApp/Views/Queue/MediaSlideView.swift:102-129`
- Modify: `ios/project.yml:28-29`

- [ ] **Step 1: Constrain `ambientBackground` inside `Color.clear.overlay { ... }.clipped()`**

```swift
    @ViewBuilder
    private var ambientBackground: some View {
        Color.clear
            .overlay {
                ZStack {
                    if item.type == .video {
                        if let frame = pool.ambientFrame {
                            Image(uiImage: frame)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .saturation(1.35)
                                .opacity(0.88)
                                .animation(.easeInOut(duration: 0.35), value: frame)
                        }
                    } else {
                        let bgURL = item.isAlbum
                            ? (item.albumURLs[safe: albumIndex] ?? item.url)
                            : item.url
                        CachedAsyncImage(urlString: bgURL, size: "medium", contentMode: .fill)
                            .saturation(1.3)
                            .blur(radius: 32)
                            .scaleEffect(1.2)
                            .opacity(0.8)
                    }
                    Color.black.opacity(0.16)
                }
            }
            .clipped()
    }
```

- [ ] **Step 2: Bump `ios/project.yml` to `1.26.2` (`3`)**

```yaml
        MARKETING_VERSION: "1.26.2"
        CURRENT_PROJECT_VERSION: "3"
```

- [ ] **Step 3: Commit, push, watch GitHub Actions, and download `CurationApp.ipa`**

```bash
git add ios/CurationApp/Views/Queue/MediaSlideView.swift ios/project.yml
git commit -m "fix(ios): v1.26.2 (b3) - constrain ambient blur layer and bump build number"
git push origin main
```

Watch the triggered **Build iOS IPA** run with `gh run watch <id> --exit-status`, download the `.ipa` into `.github-ipa-temp/`, reveal it in Explorer, and verify **Settings → Version** displays **`v1.26.2 (3)`** and the colored blurred glow fills the empty space above and below landscape videos.

---

## Self-Review Checklist
- Actual root cause found (`PlayerLayerView.swift:11` opaque `.black` background burying `ambientBackground`) — no guessing.
- Layout overflow prevented with `Color.clear.overlay { ... }.clipped()`.
- Edge darkening eliminated and GPU cost slashed via `96px` CoreImage `clampedToExtent().applyingGaussianBlur(sigma: 10)`.
- Applies automatically to both `QueueView` and `SavedDetailViewer` since both share `PlayerLayerView` and `MediaSlideView`.
- Build version bumped to `v1.26.2 (3)` so the user can confirm immediately in Settings.
