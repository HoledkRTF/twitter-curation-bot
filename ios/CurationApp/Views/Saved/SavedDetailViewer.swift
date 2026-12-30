import SwiftUI
import UIKit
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
    @State private var isExporting = false
    @State private var exportNotice: String?
    @State private var exportError: String?
    @State private var sharePayload: SharePayload?

    private struct SharePayload: Identifiable {
        let id = UUID()
        let fileURL: URL
    }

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
                    .onLongPressGesture(
                        minimumDuration: 0.35,
                        maximumDistance: 30,
                        perform: {
                            guard item.type == .video else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            pool.beginHoldBoost()
                        },
                        onPressingChanged: { pressing in
                            if !pressing {
                                pool.endHoldBoost(playing: isPlaying)
                            }
                        }
                    )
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

                if item.type == .video {
                    VStack {
                        Spacer()
                        VStack(spacing: 8) {
                            HStack {
                                Spacer()
                                detailSpeedMenu
                            }
                            if pool.duration > 0 {
                                VideoScrubBar(pool: pool)
                            }
                        }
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
                        Task { await saveToPhotos() }
                    } label: {
                        if isExporting {
                            ProgressView()
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                    .disabled(isExporting)
                    Button {
                        Task { await shareMedia() }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(isExporting)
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
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: [payload.fileURL])
            }
            .alert("Saved to Photos", isPresented: Binding(
                get: { exportNotice != nil },
                set: { if !$0 { exportNotice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportNotice ?? "")
            }
            .alert("Export Error", isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportError ?? "")
            }
        }
    }

    @MainActor
    private func saveToPhotos() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            try await MediaExporter.saveToPhotos(
                item: item,
                albumIndex: albumIndex,
                baseURL: settings.normalizedBaseURL,
                apiToken: settings.apiToken,
                forceProxy: settings.forceProxy
            )
            exportNotice = "Saved to Photos."
        } catch {
            exportError = error.localizedDescription
        }
    }

    @MainActor
    private func shareMedia() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let fileURL = try await MediaExporter.exportTempFile(
                item: item,
                albumIndex: albumIndex,
                baseURL: settings.normalizedBaseURL,
                apiToken: settings.apiToken,
                forceProxy: settings.forceProxy
            )
            sharePayload = SharePayload(fileURL: fileURL)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private var detailSpeedMenu: some View {
        Menu {
            ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                Button {
                    pool.setPlaybackRate(rate, playing: isPlaying)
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
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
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
