import SwiftUI
import UIKit
import AVKit

enum MusicTheme {
    static let gradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.42, blue: 0.46), Color(red: 0.90, green: 0.08, blue: 0.30)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    private var images: [Int: UIImage] = [:]

    func image(for data: Data?) -> UIImage? {
        guard let data else { return nil }
        let key = data.hashValue
        if let cached = images[key] { return cached }
        let image = UIImage(data: data)
        images[key] = image
        return image
    }
}

struct ArtworkView: View {
    let data: Data?
    let size: CGFloat
    var radius: CGFloat = 7

    var body: some View {
        ZStack {
            if let image = ArtworkCache.shared.image(for: data) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: size, height: size)
                    .scaledToFill()
                    .clipped()
            } else {
                MusicTheme.gradient
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

struct TrackRow: View {
    let track: Track
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(data: track.artworkData, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body)
                    .lineLimit(1)
                    .foregroundStyle(player.currentTrack?.id == track.id ? settings.accentColor(for: player.currentTrack) : .primary)
                Text("\(track.artist) · \(track.album)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if player.currentTrack?.id == track.id && player.isPlaying {
                Image(systemName: "waveform")
                    .foregroundStyle(settings.accentColor(for: player.currentTrack))
                    .font(.caption)
            }
            Text(track.durationText)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .onTapGesture { player.play(track) }
    }
}

/// 细线进度条（对齐 Apple Music 播放页的极简滑杆样式）
struct SlimSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var tint: Color = .white

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22)).frame(height: 4)
                Capsule().fill(tint.opacity(0.95))
                    .frame(width: max(0, geo.size.width * fraction), height: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let f = min(1, max(0, gesture.location.x / max(1, geo.size.width)))
                        value = range.lowerBound + f * (range.upperBound - range.lowerBound)
                    }
            )
            .animation(.easeOut(duration: 0.12), value: fraction)
        }
        .frame(height: 22)
    }
}

/// 系统音频输出 / 投屏设备选择器（AVRoutePickerView）
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = .white
        picker.activeTintColor = .white
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .white
        uiView.activeTintColor = .white
    }
}

/// 音质徽标：AAC / Lossless / Hi-Res Lossless / Dolby Atmos
struct QualityBadgeView: View {
    let tier: QualityTier

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: tier.symbol)
                .font(.system(size: 8, weight: .bold))
            Text(tier.title)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.white.opacity(0.18), in: Capsule())
    }
}

struct MiniPlayer: View {
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Group {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkView(data: track.artworkData, size: 42, radius: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(.primary)
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5)
                }
                .contentShape(Rectangle())
                .onTapGesture { player.expanded = true }
            }
        }
    }
}
