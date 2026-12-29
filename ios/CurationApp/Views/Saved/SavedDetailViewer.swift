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

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                MediaSlideView(
                    item: item.asMediaItem,
                    pool: pool,
                    isPlaying: isPlaying,
                    albumIndex: $albumIndex
                )
                .onTapGesture {
                    guard item.type == .video else { return }
                    isPlaying.toggle()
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
