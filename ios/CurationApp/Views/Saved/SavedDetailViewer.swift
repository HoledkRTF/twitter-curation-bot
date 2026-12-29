import SwiftUI
import CurationCore

struct SavedDetailViewer: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let item: SavedItem
    @Bindable var vm: SavedViewModel

    @State private var pool = VideoPlayerPool()
    @State private var albumIndex = 0
    @State private var isPlaying = true
    @State private var showCollectionsSheet = false
    @State private var confirmDelete = false
    @State private var seekLabel: String?
    @State private var seekAlignment: Alignment = .center

    var body: some View {
        NavigationStack {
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
                        if let active = seekLabel {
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
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.black.opacity(0.6), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if item.type == .video {
                        Button {
                            settings.isMuted.toggle()
                        } label: {
                            Image(systemName: settings.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        }
                    }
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
                    Button {
                        showCollectionsSheet = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    if let url = URL(string: item.tweetURL) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            .onAppear {
                pool.activate(
                    item: item.asMediaItem,
                    baseURL: settings.normalizedBaseURL,
                    apiToken: settings.apiToken,
                    forceProxy: settings.forceProxy,
                    muted: settings.isMuted,
                    playing: true
                )
            }
            .onDisappear { pool.reset() }
            .onChange(of: isPlaying) { _, playing in
                pool.updatePlayback(muted: settings.isMuted, playing: playing)
            }
            .onChange(of: settings.isMuted) { _, muted in
                pool.updatePlayback(muted: muted, playing: isPlaying)
            }
            .confirmationDialog("Remove from Saved?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Task {
                        await vm.deleteSaved(item)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showCollectionsSheet) {
                collectionPickerSheet
            }
        }
    }

    private var collectionPickerSheet: some View {
        NavigationStack {
            List {
                if vm.collections.isEmpty {
                    Text("No collections yet. Create one in the Collections tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(vm.collections) { col in
                    let inCol = col.tweetURLs.contains(item.tweetURL)
                    Button {
                        Task { await vm.toggleMembership(collectionId: col.id, tweetURL: item.tweetURL) }
                    } label: {
                        HStack {
                            Text(col.name)
                            Spacer()
                            if inCol {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showCollectionsSheet = false }
                }
            }
        }
    }
}
