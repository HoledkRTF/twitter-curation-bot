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
    @State private var isDismissing = false
    @State private var showDashboard = false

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
            } else if let current = vm.currentItem {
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
        .onChange(of: vm.currentItem?.id) { _, _ in
            albumIndex = 0
            captionExpanded = false
            syncCurrentVideo()
        }
        .onChange(of: isTabActive) { _, active in
            if active {
                syncCurrentVideo()
                Task { await vm.refreshInBackground() }
            } else {
                pool.pauseAll()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && isTabActive {
                pool.updatePlayback(muted: settings.isMuted, playing: vm.isPlaying)
                Task { await vm.refreshInBackground() }
            } else {
                pool.pauseAll()
            }
        }
        .task(id: "\(isTabActive)|\(scenePhase == .active)") {
            guard isTabActive && scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                await vm.refreshInBackground()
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
        .sheet(isPresented: $showDashboard) {
            StatsDashboardView(vm: vm)
                .environment(settings)
        }
    }

    @ViewBuilder
    private func activeCard(_ item: MediaItem) -> some View {
        ZStack {
            if let next = vm.filteredItems.dropFirst().first {
                peekCard(next)
            }

            GeometryReader { geo in
                ZStack {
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
                    .onLongPressGesture(
                        minimumDuration: 0.35,
                        maximumDistance: 30,
                        perform: {
                            guard item.type == .video, !isDismissing else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            pool.beginHoldBoost()
                        },
                        onPressingChanged: { pressing in
                            if !pressing {
                                pool.endHoldBoost(playing: vm.isPlaying)
                            }
                        }
                    )

                    stampOverlays

                    if pool.isHoldingBoost {
                        HStack(spacing: 6) {
                            Image(systemName: "forward.fill")
                            Text("2×")
                        }
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    if heartBurstID != nil {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 84))
                            .foregroundStyle(.pink)
                            .shadow(color: .pink.opacity(0.75), radius: 22)
                            .transition(.scale.combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .offset(x: dragOffset.width, y: dragOffset.height * 0.15)
            .rotationEffect(.degrees(Double(dragOffset.width) * 0.035))
            // Keep horizontal swipe free for album paging; drag-to-rate applies to single photo/video.
            .gesture(swipeGesture(for: item), including: item.isAlbum ? .none : .all)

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

            overlayChrome(item)

            if let undo = vm.undoState {
                topUndoToast(undo)
                    .padding(.top, 86)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(4)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: vm.undoState?.id)
    }

    private var peekProgress: CGFloat {
        min(1, max(0, abs(dragOffset.width) / 260))
    }

    @ViewBuilder
    private func peekCard(_ next: MediaItem) -> some View {
        GeometryReader { geo in
            ZStack {
                Color(white: 0.06)
                if next.type == .video {
                    if let thumb = next.thumbnailURL, !thumb.isEmpty {
                        CachedAsyncImage(urlString: thumb, size: "medium", contentMode: .fill)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.white.opacity(0.3))
                    }
                } else {
                    CachedAsyncImage(
                        urlString: next.isAlbum ? (next.albumURLs.first ?? next.url) : next.url,
                        size: "medium",
                        contentMode: .fill
                    )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .scaleEffect(0.93 + 0.07 * peekProgress)
        .offset(y: 22 * (1 - peekProgress))
        .opacity(0.72 + 0.28 * peekProgress)
        .allowsHitTesting(false)
    }

    private func swipeGesture(for item: MediaItem) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard !pool.isScrubbing, !isDismissing else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !pool.isScrubbing else {
                    if !isDismissing {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            dragOffset = .zero
                        }
                    }
                    return
                }
                guard !isDismissing else { return }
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

                topBarButton("chart.bar.fill") { showDashboard = true }
                topBarButton("gearshape.fill") { openSettings() }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            filterPillRow
                .padding(.top, 8)

            Spacer()

            // Bottom zone: adaptive horizontal row for landscape clips, vertical rail for portrait/square
            if isLandscape(item) {
                VStack(spacing: 12) {
                    captionArea(item)

                    if item.type == .video && pool.duration > 0 {
                        VideoScrubBar(pool: pool)
                    }

                    horizontalActionRow(item)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            } else {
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
                                speedMenu(size: 40)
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
    }

    private var filterPillRow: some View {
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
    }

    private func isLandscape(_ item: MediaItem) -> Bool {
        guard let w = item.width, let h = item.height, w > 0, h > 0 else { return false }
        return w > h
    }

    private func horizontalActionRow(_ item: MediaItem) -> some View {
        HStack(spacing: 14) {
            railButton(
                systemImage: "xmark",
                tint: .white.opacity(0.92),
                size: 46
            ) {
                commitAction(.skip, on: item)
            }

            railButton(
                systemImage: "heart.fill",
                tint: .pink,
                size: 52
            ) {
                commitAction(.like, on: item)
            }

            if item.type == .video {
                speedMenu(size: 42)
                railButton(
                    systemImage: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    tint: settings.isMuted ? .white.opacity(0.6) : .white,
                    size: 42
                ) {
                    settings.isMuted.toggle()
                }
            }

            railButton(
                systemImage: settings.videoFillMode
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                tint: .white.opacity(0.85),
                size: 42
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
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func captionArea(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.authorHandle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("• \(vm.filteredItems.count) left")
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

    private func topBarButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.6))
        }
    }

    private func speedMenu(size: CGFloat) -> some View {
        Menu {
            ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                Button {
                    pool.setPlaybackRate(rate, playing: vm.isPlaying)
                } label: {
                    if pool.playbackRate == rate {
                        Label(PlaybackSpeed.label(rate), systemImage: "checkmark")
                    } else {
                        Text(PlaybackSpeed.label(rate))
                    }
                }
            }
        } label: {
            Text(PlaybackSpeed.label(pool.playbackRate))
                .font(.system(size: size * 0.32, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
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
        guard !isDismissing else { return }
        isDismissing = true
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
        let direction: CGFloat = action == .like ? 1 : -1
        let flyDistance = UIScreen.main.bounds.width * 1.35 + abs(dragOffset.width)
        let target = CGSize(
            width: direction * flyDistance,
            height: dragOffset.height + direction * 40
        )
        withAnimation(.easeOut(duration: 0.28)) {
            dragOffset = target
        }
        Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                dragOffset = .zero
                vm.perform(action, on: item)
                isDismissing = false
            }
        }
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
        guard isTabActive, let current = vm.currentItem else {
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
        let otherList = vm.activeList == "1" ? "2" : "1"
        let otherListCount = vm.items.filter { ($0.sourceListNum ?? "1") == otherList }.count

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    listChip("1")
                    listChip("2")
                }
                .padding(3)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 0.6))

                Spacer()

                topBarButton("chart.bar.fill") { showDashboard = true }
                topBarButton("gearshape.fill") { openSettings() }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            if !vm.listItems.isEmpty {
                filterPillRow
                    .padding(.top, 8)
            }

            Spacer()

            VStack(spacing: 14) {
                if let undo = vm.undoState {
                    topUndoToast(undo)
                }

                if vm.listItems.isEmpty && !vm.items.isEmpty {
                    if vm.isScraping {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                    }
                    Text(vm.isScraping ? "Syncing List \(vm.activeList)…" : "No Items in List \(vm.activeList)")
                        .font(.title2.bold())
                    Text(
                        vm.scrapeMessage
                            ?? "Tap Scrape to pull fresh posts from List \(vm.activeList), or switch to List \(otherList) (\(otherListCount) waiting)."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button(vm.isScraping ? "Syncing…" : "Scrape L\(vm.activeList)") {
                            Task { await vm.triggerScrape(forList: vm.activeList) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                        .disabled(vm.isScraping)

                        Button("Switch to L\(otherList)") {
                            Task { await vm.switchList(to: otherList) }
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                    Button("Refresh") {
                        Task { await vm.loadInitial() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.top, 2)
                } else if vm.activeFilter != .all && !vm.listItems.isEmpty {
                    Text("No \(vm.activeFilter.title) in List \(vm.activeList)")
                        .font(.title2.bold())
                    Text("\(vm.listItems.count) other items are waiting under All.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Show All") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            vm.setFilter(.all)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                } else {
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
            }
            .padding()

            Spacer()
        }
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
