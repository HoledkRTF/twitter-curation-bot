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
    @State private var seekLabel: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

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

            if let undo = vm.undoState {
                undoToast(undo)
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
                MediaSlideView(item: item, pool: pool, isPlaying: vm.isPlaying, albumIndex: $albumIndex)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        handleDoubleTap(location: location, width: geo.size.width, item: item)
                    }
                    .onTapGesture(count: 1) {
                        guard item.type == .video else { return }
                        vm.isPlaying.toggle()
                    }
            }
            .offset(x: dragOffset.width, y: dragOffset.height * 0.2)
            .rotationEffect(.degrees(Double(dragOffset.width) * 0.04))
            // Keep horizontal swipe free for album paging; drag-to-rate applies to single photo/video.
            .gesture(swipeGesture(for: item), including: item.isAlbum ? .none : .all)

            stampOverlays

            if let seekLabel {
                Text(seekLabel)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: Capsule())
                    .transition(.opacity)
            }

            if heartBurstID != nil {
                Image(systemName: "heart.fill")
                    .font(.system(size: 88))
                    .foregroundStyle(.pink)
                    .shadow(color: .pink.opacity(0.8), radius: 20)
                    .transition(.scale.combined(with: .opacity))
            }

            overlayControls(item)
        }
    }

    private func swipeGesture(for item: MediaItem) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                dragOffset = value.translation
            }
            .onEnded { value in
                if value.translation.width > 100 {
                    commitAction(.like, on: item)
                } else if value.translation.width < -100 {
                    commitAction(.skip, on: item)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private var stampOverlays: some View {
        let loveOpacity = min(1, max(0, (dragOffset.width - 24) / 90))
        let skipOpacity = min(1, max(0, (-dragOffset.width - 24) / 90))
        return ZStack {
            if loveOpacity > 0 {
                Text("LOVE")
                    .font(.title.weight(.black))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.green, lineWidth: 4))
                    .rotationEffect(.degrees(12))
                    .opacity(loveOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 96)
                    .padding(.trailing, 28)
            }
            if skipOpacity > 0 {
                Text("SKIP")
                    .font(.title.weight(.black))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.red, lineWidth: 4))
                    .rotationEffect(.degrees(-12))
                    .opacity(skipOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 96)
                    .padding(.leading, 28)
            }
        }
        .allowsHitTesting(false)
    }

    private func overlayControls(_ item: MediaItem) -> some View {
        VStack {
            HStack {
                HStack(spacing: 4) {
                    listChip("1")
                    listChip("2")
                }
                .padding(4)
                .background(.black.opacity(0.6), in: Capsule())

                Spacer()

                Button {
                    settings.isMuted.toggle()
                } label: {
                    Image(systemName: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(settings.isMuted ? .red : .green)
                        .padding(11)
                        .background(.black.opacity(0.6), in: Circle())
                }

                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(11)
                        .background(.black.opacity(0.6), in: Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if let tweetURL = URL(string: item.tweetURL) {
                            Link(destination: tweetURL) {
                                Label(item.authorHandle, systemImage: "arrow.up.right.square")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.cyan)
                            }
                        }
                        Text("• \(vm.items.count) left")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text(item.text.isEmpty ? "No caption" : item.text)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(captionExpanded ? nil : 2)
                        .onTapGesture { captionExpanded.toggle() }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))

                if item.type == .video && pool.duration > 0 {
                    videoScrubBar(item)
                }

                HStack(spacing: 18) {
                    Button {
                        commitAction(.skip, on: item)
                    } label: {
                        Label("Skip", systemImage: "xmark")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(.red.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Button {
                        commitAction(.like, on: item)
                    } label: {
                        Label("Love", systemImage: "heart.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(.green.opacity(0.88), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func listChip(_ num: String) -> some View {
        Button("List \(num)") {
            Task { await vm.switchList(to: num) }
        }
        .font(.caption.bold())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(vm.activeList == num ? Color.white : Color.clear, in: Capsule())
        .foregroundStyle(vm.activeList == num ? Color.black : Color.white.opacity(0.75))
    }

    private func videoScrubBar(_ item: MediaItem) -> some View {
        GeometryReader { geo in
            let progress = min(1, max(0, pool.currentTime / max(0.01, pool.duration)))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                Capsule().fill(.green).frame(width: geo.size.width * progress, height: 4)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        pool.seek(item: item, toFraction: val.location.x / max(1, geo.size.width))
                    }
            )
        }
        .frame(height: 16)
    }

    private func handleDoubleTap(location: CGPoint, width: CGFloat, item: MediaItem) {
        if item.type == .video && location.x < width * 0.3 {
            pool.seek(item: item, delta: -5)
            flashSeek("-5s")
        } else if item.type == .video && location.x > width * 0.7 {
            pool.seek(item: item, delta: 5)
            flashSeek("+5s")
        } else {
            commitAction(.like, on: item)
        }
    }

    private func commitAction(_ action: SwipeAction, on item: MediaItem) {
        UIImpactFeedbackGenerator(style: action == .like ? .medium : .light).impactOccurred()
        if action == .like {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) {
                heartBurstID = UUID()
            }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation { heartBurstID = nil }
            }
        }
        dragOffset = .zero
        vm.perform(action, on: item)
    }

    private func flashSeek(_ label: String) {
        withAnimation { seekLabel = label }
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation { seekLabel = nil }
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

    private func undoToast(_ undo: QueueViewModel.UndoState) -> some View {
        HStack(spacing: 12) {
            Text(undo.action == .like ? "Loved clip" : "Skipped clip")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                vm.undoLast()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.black)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 104)
    }

    private var emptyQueueView: some View {
        VStack(spacing: 14) {
            Text("Queue All Cleared")
                .font(.title2.bold())
            Text("Run /scrape on Telegram or pull to refresh later.")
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
