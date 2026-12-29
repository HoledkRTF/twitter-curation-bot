import SwiftUI
import CurationCore

struct MediaSlideView: View {
    let item: MediaItem
    let pool: VideoPlayerPool
    let isPlaying: Bool
    @Binding var albumIndex: Int

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if item.type == .video {
                PlayerLayerView(player: pool.player(for: item))
                    .ignoresSafeArea()

                if pool.isBuffering && !pool.hasFailed {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                }

                if pool.hasFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(.yellow)
                        Text("Video failed to load")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }

                if !isPlaying && !pool.isBuffering && !pool.hasFailed {
                    Image(systemName: "play.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.white)
                        .padding(20)
                        .background(.black.opacity(0.55), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                }
            } else if item.isAlbum {
                TabView(selection: $albumIndex) {
                    ForEach(Array(item.albumURLs.enumerated()), id: \.offset) { idx, photoURL in
                        CachedAsyncImage(urlString: photoURL, size: "large", contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))
            } else {
                CachedAsyncImage(urlString: item.url, size: "large", contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .topLeading) {
            if let badge = metadataBadge {
                Text(badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                    .padding(.top, 56)
                    .padding(.leading, 16)
            }
        }
    }

    private var metadataBadge: String? {
        if item.type == .video {
            let parts = [item.durationLabel, item.resolutionLabel].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " • ")
        }
        if item.isAlbum {
            return "\(albumIndex + 1)/\(item.albumURLs.count)"
        }
        return nil
    }
}
