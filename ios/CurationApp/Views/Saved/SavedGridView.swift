import SwiftUI
import CurationCore

struct SavedGridView: View {
    @Environment(AppSettings.self) private var settings
    let openSettings: () -> Void

    enum SectionMode: String, CaseIterable, Identifiable {
        case likes = "All Likes"
        case collections = "Collections"
        var id: String { rawValue }
    }

    @State private var vm = SavedViewModel()
    @State private var mode: SectionMode = .likes
    @State private var selectedItem: SavedItem?
    @State private var searchTask: Task<Void, Never>?

    private let columns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    ForEach(SectionMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if mode == .collections && vm.activeCollectionId == nil {
                    CollectionsView(vm: vm) { col in
                        vm.activeCollectionId = col.id
                        mode = .likes
                        Task { await vm.reload() }
                    }
                } else {
                    filterBar
                    gridContent
                }
            }
            .background(Color.black)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $vm.query, prompt: "Search @author or caption")
            .toolbar {
                if vm.activeCollectionId != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Collections") {
                            vm.activeCollectionId = nil
                            mode = .collections
                            Task { await vm.reload() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openSettings) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
            .task(id: settings.configVersion) {
                vm.configure(client: settings.apiClient)
                await vm.reload()
            }
            .onChange(of: vm.filter) { _, _ in
                Task { await vm.reload() }
            }
            .onChange(of: vm.query) { _, _ in
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    if !Task.isCancelled { await vm.reload() }
                }
            }
            .fullScreenCover(item: $selectedItem) { item in
                SavedDetailViewer(item: item, vm: vm)
                    .environment(settings)
            }
        }
    }

    private var navigationTitle: String {
        if let id = vm.activeCollectionId,
           let col = vm.collections.first(where: { $0.id == id }) {
            return col.name
        }
        return "Saved (\(vm.totalCount))"
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(MediaFilter.allCases) { f in
                Button(f.title) {
                    vm.filter = f
                }
                .font(.caption.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(vm.filter == f ? Color.white : Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(vm.filter == f ? Color.black : Color.white)
            }
            Spacer()
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var gridContent: some View {
        if vm.isLoading && vm.items.isEmpty {
            Spacer()
            ProgressView().tint(.white)
            Spacer()
        } else if let error = vm.errorMessage, vm.items.isEmpty {
            ContentUnavailableView("Couldn't Load Saved", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if vm.items.isEmpty {
            ContentUnavailableView("No Saved Items", systemImage: "heart", description: Text("Swipe right or tap Love on items in the Queue."))
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(vm.items) { item in
                        gridCell(item)
                            .onAppear {
                                Task { await vm.loadMoreIfNeeded(current: item) }
                            }
                    }
                }
            }
            .refreshable {
                await vm.reload()
            }
        }
    }

    private func gridCell(_ item: SavedItem) -> some View {
        Button {
            selectedItem = item
        } label: {
            Color.neutralTile
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if item.type == .video {
                        ZStack {
                            Color.black
                            Image(systemName: "play.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    } else {
                        CachedAsyncImage(urlString: item.url, size: "medium", contentMode: .fill)
                    }
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if item.type == .video, let dur = item.asMediaItem.durationLabel {
                        Text(dur)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    } else if item.asMediaItem.isAlbum {
                        Image(systemName: "square.on.square.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                }
        }
        .contextMenu {
            Button(role: .destructive) {
                Task { await vm.deleteSaved(item) }
            } label: {
                Label("Remove from Saved", systemImage: "trash")
            }
        }
    }
}

private extension Color {
    static let neutralTile = Color(white: 0.12)
}
