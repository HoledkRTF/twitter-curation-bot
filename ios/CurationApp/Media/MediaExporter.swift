import Foundation
import Photos
import SwiftUI
import UIKit
import CurationCore

enum MediaExportError: LocalizedError {
    case downloadFailed
    case photoAccessDenied
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .downloadFailed:
            return "Could not download this media."
        case .photoAccessDenied:
            return "Allow Photos access in iOS Settings to save media."
        case .saveFailed:
            return "Could not save to Photos."
        }
    }
}

enum MediaExporter {
    static func targetURL(for item: SavedItem, albumIndex: Int) -> String {
        if item.type == .video {
            return item.url
        }
        if item.type == .album, let urls = item.urls, urls.indices.contains(albumIndex) {
            return urls[albumIndex]
        }
        return item.url
    }

    static func download(
        urlString: String,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool
    ) async throws -> (data: Data, contentType: String?) {
        var candidates: [(URL, Bool)] = []
        if !forceProxy, let direct = URL(string: urlString) {
            candidates.append((direct, false))
        }
        if let baseURL, let proxied = MediaURLHelper.proxyURL(baseURL: baseURL, target: urlString) {
            candidates.append((proxied, true))
        }

        for (url, isProxy) in candidates {
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.setValue(MediaURLHelper.browserUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(MediaURLHelper.twitterReferer, forHTTPHeaderField: "Referer")
            if isProxy, let token = apiToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let (data, response) = try? await URLSession.shared.data(for: req),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               !data.isEmpty {
                return (data, http.value(forHTTPHeaderField: "Content-Type"))
            }
        }
        throw MediaExportError.downloadFailed
    }

    static func saveToPhotos(
        item: SavedItem,
        albumIndex: Int,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool
    ) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaExportError.photoAccessDenied
        }

        let urlString = targetURL(for: item, albumIndex: albumIndex)
        let (data, contentType) = try await download(
            urlString: urlString,
            baseURL: baseURL,
            apiToken: apiToken,
            forceProxy: forceProxy
        )

        do {
            if item.type == .video {
                let ext = contentType?.contains("quicktime") == true ? "mov" : "mp4"
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("curation-save-\(UUID().uuidString).\(ext)")
                try data.write(to: tmp, options: .atomic)
                defer { try? FileManager.default.removeItem(at: tmp) }
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .video, fileURL: tmp, options: nil)
                }
            } else {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                }
            }
        } catch {
            throw MediaExportError.saveFailed
        }
    }

    static func exportTempFile(
        item: SavedItem,
        albumIndex: Int,
        baseURL: URL?,
        apiToken: String?,
        forceProxy: Bool
    ) async throws -> URL {
        let urlString = targetURL(for: item, albumIndex: albumIndex)
        let (data, contentType) = try await download(
            urlString: urlString,
            baseURL: baseURL,
            apiToken: apiToken,
            forceProxy: forceProxy
        )
        let ext: String
        if item.type == .video {
            ext = contentType?.contains("quicktime") == true ? "mov" : "mp4"
        } else {
            ext = contentType?.contains("png") == true ? "png" : "jpg"
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("curation-share", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("media-\(UUID().uuidString).\(ext)")
        try data.write(to: file, options: .atomic)
        return file
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
