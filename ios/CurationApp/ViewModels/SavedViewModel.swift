import Foundation
import Observation
import CurationCore

@Observable
@MainActor
final class SavedViewModel {
    var items: [SavedItem] = []
    var collections: [MediaCollection] = []
    var totalCount = 0
    var hasMore = false
    var filter: MediaFilter = .all
    var query: String = ""
    var activeCollectionId: String?
    var isLoading = false
    var errorMessage: String?

    private var client: APIClient?

    func configure(client: APIClient?) {
        self.client = client
    }

    func reload() async {
        guard let client else {
            items = []
            collections = []
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let res = try await client.fetchSaved(
                limit: 60,
                offset: 0,
                type: filter,
                query: query,
                collectionId: activeCollectionId
            )
            items = res.items
            collections = res.collections
            totalCount = res.totalCount
            hasMore = res.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func loadMoreIfNeeded(current item: SavedItem) async {
        guard hasMore, !isLoading, let client, items.last?.id == item.id else { return }
        do {
            let res = try await client.fetchSaved(
                limit: 60,
                offset: items.count,
                type: filter,
                query: query,
                collectionId: activeCollectionId
            )
            let existing = Set(items.map(\.tweetURL))
            items.append(contentsOf: res.items.filter { !existing.contains($0.tweetURL) })
            collections = res.collections
            totalCount = res.totalCount
            hasMore = res.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSaved(_ item: SavedItem) async {
        guard let client else { return }
        items.removeAll { $0.tweetURL == item.tweetURL }
        totalCount = max(0, totalCount - 1)
        do {
            try await client.deleteSaved(tweetURL: item.tweetURL)
            collections = try await client.fetchCollections()
        } catch {
            errorMessage = error.localizedDescription
            await reload()
        }
    }

    func deleteSaved(_ batch: [SavedItem]) async {
        guard let client, !batch.isEmpty else { return }
        let urls = batch.map(\.tweetURL)
        let urlSet = Set(urls)
        items.removeAll { urlSet.contains($0.tweetURL) }
        totalCount = max(0, totalCount - batch.count)
        do {
            try await client.deleteSaved(tweetURLs: urls)
            collections = try await client.fetchCollections()
        } catch {
            errorMessage = error.localizedDescription
            await reload()
        }
    }

    func addToCollection(collectionId: String, tweetURLs: [String]) async {
        guard let client, !tweetURLs.isEmpty else { return }
        do {
            collections = try await client.updateCollection(
                id: collectionId,
                tweetURLs: tweetURLs,
                included: true
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createCollection(name: String) async {
        guard let client, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            collections = try await client.createCollection(name: name).collections
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameCollection(id: String, name: String) async {
        guard let client, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            collections = try await client.updateCollection(id: id, name: name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteCollection(id: String) async {
        guard let client else { return }
        do {
            collections = try await client.deleteCollection(id: id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleMembership(collectionId: String, tweetURL: String) async {
        guard let client, let col = collections.first(where: { $0.id == collectionId }) else { return }
        let included = !col.tweetURLs.contains(tweetURL)
        do {
            collections = try await client.updateCollection(
                id: collectionId,
                tweetURL: tweetURL,
                included: included
            )
            if activeCollectionId == collectionId && !included {
                items.removeAll { $0.tweetURL == tweetURL }
                totalCount = max(0, totalCount - 1)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
