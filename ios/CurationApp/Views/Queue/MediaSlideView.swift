import AVFoundation
import SwiftUI
import CurationCore

struct MediaSlideView: View {
    let item: MediaItem
    let pool: VideoPlayerPool
    let isPlaying: Bool
    @Binding var albumIndex: Int
    var videoFillMode: Bool = false

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()

            if !videoFillMode {
                ambientBackground
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if item.type == .video {
                PlayerLayerView(
                    player: pool.player(for: item),
                    videoGravity: videoFillMode ? .resizeAspectFill : .resizeAspect
                )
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
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .padding(20)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 0.75))
                }
            } else if item.isAlbum {
                TabView(selection: $albumIndex) {
                    ForEach(Array(item.albumURLs.enumerated()), id: \.offset) { idx, photoURL in
                        CachedAsyncImage(
                            urlString: photoURL,
                            size: "large",
                            contentMode: videoFillMode ? .fill : .fit
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .indexViewStyle(.page(backgroundDisplayMode: .interactive))
            } else {
                CachedAsyncImage(
                    urlString: item.url,
                    size: "large",
                    contentMode: videoFillMode ? .fill : .fit
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // Subtle edge scrims so chrome floats cleanly without crushing ambient glow.
            VStack {
                LinearGradient(
                    colors: [.black.opacity(0.35), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)

                Spacer()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.35), .black.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 220)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var ambientBackground: some View {
        Color.clear
            .overlay {
                ZStack {
                    if item.type == .video {
                        if let frame = pool.ambientFrame {
                            Image(uiImage: frame)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .saturation(1.45)
                                .opacity(0.95)
                                .animation(.easeInOut(duration: 0.45), value: frame)
                        }
                    } else {
                        let bgURL = item.isAlbum
                            ? (item.albumURLs[safe: albumIndex] ?? item.url)
                            : item.url
                        CachedAsyncImage(urlString: bgURL, size: "medium", contentMode: .fill)
                            .saturation(1.3)
                            .blur(radius: 32)
                            .scaleEffect(1.2)
                            .opacity(0.8)
                    }
                    Color.black.opacity(0.16)
                }
            }
            .clipped()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
