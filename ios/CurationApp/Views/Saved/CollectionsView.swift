import SwiftUI
import CurationCore

struct CollectionsView: View {
    @Bindable var vm: SavedViewModel
    let onSelectCollection: (MediaCollection) -> Void

    @State private var showCreate = false
    @State private var newName = ""
    @State private var renaming: MediaCollection?
    @State private var renameText = ""

    var body: some View {
        List {
            if vm.collections.isEmpty {
                ContentUnavailableView(
                    "No Collections",
                    systemImage: "folder",
                    description: Text("Group your liked videos and albums into collections.")
                )
            }
            ForEach(vm.collections) { col in
                Button {
                    onSelectCollection(col)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(.white.opacity(0.85))
                        VStack(alignment: .leading) {
                            Text(col.name)
                                .font(.headline)
                                .foregroundStyle(.white)
                            Text("\(col.tweetURLs.count) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        Task { await vm.deleteCollection(id: col.id) }
                    }
                    Button("Rename") {
                        renaming = col
                        renameText = col.name
                    }
                    .tint(.blue)
                }
            }
        }
        .listStyle(.plain)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    showCreate = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .alert("New Collection", isPresented: $showCreate) {
            TextField("Collection name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                Task { await vm.createCollection(name: newName) }
            }
        }
        .alert("Rename Collection", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("New name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let col = renaming {
                    Task { await vm.renameCollection(id: col.id, name: renameText) }
                }
            }
        }
    }
}
