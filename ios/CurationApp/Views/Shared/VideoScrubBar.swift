import SwiftUI

struct VideoScrubBar: View {
    let pool: VideoPlayerPool
    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(formatTime(pool.currentTime))
                Spacer()
                Text(formatTime(pool.duration))
            }
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(isDragging ? 0.95 : 0.65))

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fraction = min(1, max(0, pool.currentTime / max(0.01, pool.duration)))
                let trackHeight: CGFloat = isDragging ? 6 : 3.5
                let thumbSize: CGFloat = isDragging ? 16 : 10

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.28))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(.white)
                        .frame(width: width * fraction, height: trackHeight)

                    Circle()
                        .fill(.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                        .offset(x: max(0, min(width - thumbSize, width * fraction - thumbSize / 2)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                pool.beginScrubbing()
                            }
                            let next = min(1, max(0, value.location.x / width))
                            pool.updateScrub(toFraction: next)
                        }
                        .onEnded { value in
                            let final = min(1, max(0, value.location.x / width))
                            isDragging = false
                            pool.endScrubbing(atFraction: final)
                        }
                )
                .animation(.easeOut(duration: 0.12), value: isDragging)
            }
            .frame(height: 24)
        }
        .padding(.vertical, 2)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
