import Foundation
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case random, blue, purple, pink, red, orange, yellow, green

    var id: String { rawValue }

    var title: String {
        switch self {
        case .random: return "随机"
        case .blue: return "蓝色"
        case .purple: return "紫色"
        case .pink: return "粉色"
        case .red: return "红色"
        case .orange: return "橙色"
        case .yellow: return "黄色"
        case .green: return "绿色"
        }
    }

    var color: Color? {
        switch self {
        case .random: return nil
        case .blue: return Color(red: 0.20, green: 0.47, blue: 0.96)
        case .purple: return Color(red: 0.56, green: 0.36, blue: 0.95)
        case .pink: return Color(red: 0.94, green: 0.36, blue: 0.62)
        case .red: return Color(red: 0.95, green: 0.26, blue: 0.31)
        case .orange: return Color(red: 0.98, green: 0.58, blue: 0.16)
        case .yellow: return Color(red: 0.95, green: 0.78, blue: 0.18)
        case .green: return Color(red: 0.16, green: 0.72, blue: 0.45)
        }
    }
}

enum PlayerStyle: String, CaseIterable, Identifiable {
    case square, vinyl

    var id: String { rawValue }

    var title: String {
        switch self {
        case .square: return "方形"
        case .vinyl: return "唱片"
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    // MARK: - 播放

    /// 淡入淡出时长（秒）。0 表示直接切换，最大 8 秒。
    @Published var crossfadeSeconds: Double {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: Keys.crossfade) }
    }

    /// 播放页底部是否显示歌词按钮。
    @Published var showLyricsButton: Bool {
        didSet { UserDefaults.standard.set(showLyricsButton, forKey: Keys.showLyricsButton) }
    }

    /// 播放器样式：方形封面 / 唱片。
    @Published var playerStyle: PlayerStyle {
        didSet { UserDefaults.standard.set(playerStyle.rawValue, forKey: Keys.playerStyle) }
    }

    /// 唱片样式下是否随播放旋转（15 秒一圈）。
    @Published var vinylRotation: Bool {
        didSet { UserDefaults.standard.set(vinylRotation, forKey: Keys.vinylRotation) }
    }

    // MARK: - 外观

    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    @Published var accent: AccentChoice {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: Keys.accent) }
    }

    /// 底部标签栏只显示图标（隐藏文字）
    @Published var tabBarIconsOnly: Bool {
        didSet { UserDefaults.standard.set(tabBarIconsOnly, forKey: Keys.tabBarIconsOnly) }
    }

    // MARK: - 媒体库

    @Published var showAllSongs: Bool {
        didSet { UserDefaults.standard.set(showAllSongs, forKey: Keys.showAllSongs) }
    }

    @Published var showArtists: Bool {
        didSet { UserDefaults.standard.set(showArtists, forKey: Keys.showArtists) }
    }

    @Published var showAlbums: Bool {
        didSet { UserDefaults.standard.set(showAlbums, forKey: Keys.showAlbums) }
    }

    // MARK: - 均衡器

    @Published var eqEnabled: Bool {
        didSet { UserDefaults.standard.set(eqEnabled, forKey: Keys.eqEnabled) }
    }

    @Published var eqBands: [EQBand] {
        didSet { saveBands() }
    }

    @Published var eqPresetName: String {
        didSet { UserDefaults.standard.set(eqPresetName, forKey: Keys.eqPreset) }
    }

    private enum Keys {
        static let crossfade = "musicer.crossfade.seconds"
        static let showLyricsButton = "musicer.showLyricsButton"
        static let appearance = "musicer.appearance"
        static let accent = "musicer.accent"
        static let tabBarIconsOnly = "musicer.tabBar.iconsOnly"
        static let showAllSongs = "musicer.showAllSongs"
        static let showArtists = "musicer.showArtists"
        static let showAlbums = "musicer.showAlbums"
        static let eqEnabled = "musicer.eq.enabled"
        static let eqBands = "musicer.eq.bands"
        static let eqPreset = "musicer.eq.preset"
        static let playerStyle = "musicer.playerStyle"
        static let vinylRotation = "musicer.vinyl.rotation"
    }

    init() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: Keys.crossfade) as? Double
        crossfadeSeconds = min(8, max(0, stored ?? 3.0))
        showLyricsButton = defaults.object(forKey: Keys.showLyricsButton) as? Bool ?? true
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        accent = AccentChoice(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .random
        tabBarIconsOnly = defaults.object(forKey: Keys.tabBarIconsOnly) as? Bool ?? false
        showAllSongs = defaults.object(forKey: Keys.showAllSongs) as? Bool ?? true
        showArtists = defaults.object(forKey: Keys.showArtists) as? Bool ?? true
        showAlbums = defaults.object(forKey: Keys.showAlbums) as? Bool ?? true
        eqEnabled = defaults.object(forKey: Keys.eqEnabled) as? Bool ?? false
        eqPresetName = defaults.string(forKey: Keys.eqPreset) ?? EQPreset.flat.rawValue
        playerStyle = PlayerStyle(rawValue: defaults.string(forKey: Keys.playerStyle) ?? "") ?? .square
        vinylRotation = defaults.object(forKey: Keys.vinylRotation) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.eqBands),
           let decoded = try? JSONDecoder().decode([EQBand].self, from: data),
           decoded.count == EQBand.defaults.count {
            eqBands = decoded
        } else {
            eqBands = EQBand.defaults
        }
        #if DEBUG
        // 调试用：SIMCTL_CHILD_MUSICER_SAMPLE_EQ=1 可强制开启均衡器并套用「流行」预设
        if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_EQ"] == "1" {
            eqEnabled = true
            eqPresetName = EQPreset.pop.rawValue
            eqBands = EQBand.defaults.enumerated().map { index, band in
                var band = band
                band.gain = EQPreset.pop.gains[index]
                return band
            }
        }
        // 调试用：SIMCTL_CHILD_MUSICER_SAMPLE_STYLE=vinyl 可强制切换播放器样式
        if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_STYLE"] == "vinyl" {
            playerStyle = .vinyl
        }
        #endif
    }

    /// 当前生效的强调色；「随机」时取自当前歌曲封面的主色。
    func accentColor(for track: Track?) -> Color {
        switch accent {
        case .random:
            return ArtworkPalette.accent(from: track?.artworkData, cacheKey: track?.id)
                ?? Color(red: 0.95, green: 0.16, blue: 0.30)
        case .blue, .purple, .pink, .red, .orange, .yellow, .green:
            return accent.color ?? .accentColor
        }
    }

    func applyPreset(_ preset: EQPreset) {
        eqPresetName = preset.rawValue
        let gains = preset.gains
        eqBands = EQBand.defaults.enumerated().map { index, band in
            var band = band
            band.gain = gains.indices.contains(index) ? gains[index] : 0
            return band
        }
    }

    private func saveBands() {
        if let data = try? JSONEncoder().encode(eqBands) {
            UserDefaults.standard.set(data, forKey: Keys.eqBands)
        }
    }
}

// MARK: - 显式强调色环境值

/// `.tint()` 在某些容器（Form / NavigationStack / List）内不会反映到 `Color.accentColor`，
/// 因此单独提供一个显式的环境色，保证所有页面取到同一份强调色。
private struct MusicerAccentKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    var musicerAccent: Color {
        get { self[MusicerAccentKey.self] }
        set { self[MusicerAccentKey.self] = newValue }
    }
}
