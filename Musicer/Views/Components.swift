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

/// 悬浮迷你播放器只在有当前曲目时出现，
/// 因此列表底部的让位空间也应该「有播放条才留」——
/// 没有在播放时不留空位，最后一首歌可以完整显示并点击。
struct PlaybackBarInset: ViewModifier {
    /// 迷你播放器是否可见
    let isVisible: Bool

    func body(content: Content) -> some View {
        if isVisible {
            content
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 66) }
                .animation(.easeInOut(duration: 0.26), value: isVisible)
        } else {
            // 播放条消失时列表内容回落也要有动画
            content.animation(.easeInOut(duration: 0.26), value: isVisible)
        }
    }
}

extension View {
    /// 给悬浮迷你播放器预留底部空间（仅在播放条可见时生效）
    func playbackBarInset(isVisible: Bool) -> some View {
        modifier(PlaybackBarInset(isVisible: isVisible))
    }
}

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    /// `NSCache` 会在内存紧张时自行释放；不能为整个资料库无限保留解码后的大图。
    private let images = NSCache<NSString, UIImage>()

    private init() {
        images.countLimit = 80
        images.totalCostLimit = 80 * 1024 * 1024
    }

    /// 调用方应传入稳定的歌曲 / 专辑标识。
    /// 不能在 60/120Hz 渲染路径中用 `Data.hashValue` 作键——那会反复遍历封面二进制。
    func image(for data: Data?, key: String?) -> UIImage? {
        guard let data else { return nil }
        let cacheKey = key ?? "artwork-\(data.hashValue)"
        let nsKey = cacheKey as NSString
        if let cached = images.object(forKey: nsKey) { return cached }
        let image = UIImage(data: data)
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            images.setObject(image, forKey: nsKey, cost: max(1, cost))
        }
        return image
    }
}

struct ArtworkView: View {
    let data: Data?
    let size: CGFloat
    var radius: CGFloat = 7
    /// 传入曲目或专辑的稳定 ID，避免对原始封面数据反复哈希。
    var cacheKey: String? = nil

    var body: some View {
        ZStack {
            if let image = ArtworkCache.shared.image(for: data, key: cacheKey) {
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
            ArtworkView(data: track.artworkData, size: 46, cacheKey: track.id)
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

/// 点击先小幅膨胀，长按后按「手指移动的距离」相对调整的滑杆。
/// 与系统音量滑杆一致：不会一按就跳到手指所在位置。
struct SwellSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var tint: Color = .white
    /// 单次点击膨胀的量
    var tapStep: Double

    @State private var pressing = false
    @State private var pressStart = Date()
    @State private var startX: CGFloat = 0
    @State private var startValue: Double = 0

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    private func clamp(_ v: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, v))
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
                    .onChanged { g in
                        if !pressing {
                            pressing = true
                            pressStart = Date()
                            startX = g.startLocation.x
                            // 点击即小幅膨胀已走进度
                            value = clamp(value + tapStep)
                            startValue = value
                        }
                        // 长按约 0.25 秒后，才按手指移动的相对距离调整
                        guard Date().timeIntervalSince(pressStart) > 0.30 else { return }
                        let deltaX = g.location.x - startX
                        let span = range.upperBound - range.lowerBound
                        value = clamp(startValue + Double(deltaX / max(1, geo.size.width)) * span)
                    }
                    .onEnded { _ in pressing = false }
            )
            .animation(.easeOut(duration: 0.12), value: fraction)
        }
        .frame(height: 30)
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
                    ArtworkView(data: track.artworkData, size: 42, radius: 5, cacheKey: track.id)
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
