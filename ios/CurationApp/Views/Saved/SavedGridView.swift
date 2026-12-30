import SwiftUI
import UIKit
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
    @State private var isSelecting = false
    @State private var selectedURLs: Set<String> = []
    @State private var showBulkCollectionSheet = false
    @State private var confirmBulkDelete = false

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
                .disabled(isSelecting)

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
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    selectionBar
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $vm.query, prompt: "Search @author or caption")
            .toolbar {
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") { exitSelection() }
                    }
                } else if vm.activeCollectionId != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Collections") {
                            vm.activeCollectionId = nil
                            mode = .collections
                            Task { await vm.reload() }
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isSelecting {
                        Button(allItemsSelected ? "Deselect All" : "Select All") {
                            if allItemsSelected {
                                selectedURLs.removeAll()
                            } else {
                                selectedURLs = Set(vm.items.map(\.tweetURL))
                            }
                        }
                    } else {
                        if mode == .likes && !vm.items.isEmpty {
                            Button("Select") {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    isSelecting = true
                                }
                            }
                        }
                        Button(action: openSettings) {
                            Image(systemName: "gearshape.fill")
                        }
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
            .onChange(of: mode) { _, _ in
                if isSelecting { exitSelection() }
            }
            .onChange(of: vm.items) { _, newItems in
                let valid = Set(newItems.map(\.tweetURL))
                selectedURLs = selectedURLs.intersection(valid)
            }
            .fullScreenCover(item: $selectedItem) { item in
                SavedDetailViewer(item: item, vm: vm)
                    .environment(settings)
            }
            .sheet(isPresented: $showBulkCollectionSheet) {
                bulkCollectionPicker
            }
            .confirmationDialog(
                "Remove \(selectedURLs.count) from Saved?",
                isPresented: $confirmBulkDelete,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    let targets = vm.items.filter { selectedURLs.contains($0.tweetURL) }
                    Task {
                        await vm.deleteSaved(targets)
                        exitSelection()
                    }
                }
            }
        }
    }

    private var allItemsSelected: Bool {
        !vm.items.isEmpty && selectedURLs.count == vm.items.count
    }

    private var navigationTitle: String {
        if isSelecting {
            return "\(selectedURLs.count) Selected"
        }
        if let id = vm.activeCollectionId,
           let col = vm.collections.first(where: { $0.id == id }) {
            return col.name
        }
        return "Saved (\(vm.totalCount))"
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("\(selectedURLs.count) selected")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
            Spacer()
            Button {
                showBulkCollectionSheet = true
            } label: {
                Label("Add to Collection", systemImage: "folder.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .disabled(selectedURLs.isEmpty)

            Button(role: .destructive) {
                confirmBulkDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(selectedURLs.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var bulkCollectionPicker: some View {
        NavigationStack {
            List {
                if vm.collections.isEmpty {
                    Text("No collections yet. Create one in the Collections tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(vm.collections) { col in
                    Button {
                        let urls = Array(selectedURLs)
                        Task {
                            await vm.addToCollection(collectionId: col.id, tweetURLs: urls)
                            showBulkCollectionSheet = false
                            exitSelection()
                        }
                    } label: {
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.white.opacity(0.85))
                            Text(col.name)
                                .foregroundStyle(.white)
                            Spacer()
                            Text("\(col.tweetURLs.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Add \(selectedURLs.count) to Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showBulkCollectionSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func exitSelection() {
        withAnimation(.easeInOut(duration: 0.15)) {
            isSelecting = false
            selectedURLs.removeAll()
        }
    }

    private func toggleSelection(_ item: SavedItem) {
        if selectedURLs.contains(item.tweetURL) {
            selectedURLs.remove(item.tweetURL)
        } else {
            selectedURLs.insert(item.tweetURL)
        }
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
        .disabled(isSelecting)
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
        let isSelected = selectedURLs.contains(item.tweetURL)
        return Color.neutralTile
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if item.type == .video {
                    ZStack {
                        if let thumb = item.thumbnailURL, !thumb.isEmpty {
                            CachedAsyncImage(urlString: thumb, size: "medium", contentMode: .fill)
                            Color.black.opacity(0.15)
                        } else {
                            Color.black
                        }
                        Image(systemName: "play.circle.fill")
                            .font(.title)
                            .foregroundStyle(.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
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
            .overlay(alignment: .topTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.92))
                        .background(
                            Circle()
                                .fill(isSelected ? Color.blue : Color.black.opacity(0.35))
                                .padding(1)
                        )
                        .padding(6)
                }
            }
            .overlay {
                if isSelecting && isSelected {
                    Rectangle()
                        .stroke(Color.blue, lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if isSelecting {
                    toggleSelection(item)
                } else {
                    selectedItem = item
                }
            }
            .onLongPressGesture(minimumDuration: 0.35, perform: {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if isSelecting {
                    toggleSelection(item)
                } else {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isSelecting = true
                        selectedURLs.insert(item.tweetURL)
                    }
                }
            })
    }
}

private extension Color {
    static let neutralTile = Color(white: 0.12)
}
