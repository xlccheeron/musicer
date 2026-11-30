import AppIntents
import Foundation

// MARK: - 歌曲实体

/// 快捷指令里可选的歌曲
struct MusicEntity: AppEntity, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "歌曲"

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(artist)"
        )
    }

    static var defaultQuery = MusicEntityQuery()
}

struct MusicEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MusicEntity] {
        let library = await MainActor.run { AppEnvironment.shared.library }
        await library.loadIfNeeded()
        let tracks = await library.tracks
        return tracks.filter { identifiers.contains($0.id) }.map {
            MusicEntity(id: $0.id, title: $0.title, artist: $0.artist)
        }
    }

    func suggestedEntities() async throws -> [MusicEntity] {
        let library = await MainActor.run { AppEnvironment.shared.library }
        await library.loadIfNeeded()
        let tracks = await library.tracks
        return tracks.prefix(20).map { MusicEntity(id: $0.id, title: $0.title, artist: $0.artist) }
    }

    func entities(matching string: String) async throws -> [MusicEntity] {
        let library = await MainActor.run { AppEnvironment.shared.library }
        await library.loadIfNeeded()
        let keyword = string.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return [] }
        let tracks = await library.tracks
        return tracks
            .filter { $0.title.localizedCaseInsensitiveContains(keyword) || $0.artist.localizedCaseInsensitiveContains(keyword) }
            .prefix(20)
            .map { MusicEntity(id: $0.id, title: $0.title, artist: $0.artist) }
    }
}

// MARK: - 播放

/// 播放指定歌曲
struct PlayMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "播放歌曲"
    static var description = IntentDescription("用 Musicer 播放资料库中的歌曲。")
    static var openAppWhenRun = false

    /// 在快捷指令里可选的歌曲
    @Parameter(title: "歌曲")
    var song: MusicEntity?

    /// 语音调用时直接说出的歌名
    @Parameter(title: "歌曲名", requestValueDialog: "要播放哪首歌？")
    var songName: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        await environment.library.loadIfNeeded()
        let tracks = await environment.library.tracks

        let target: Track?
        if let keyword = songName?.trimmingCharacters(in: .whitespaces), !keyword.isEmpty {
            target = tracks.first {
                $0.title.localizedCaseInsensitiveContains(keyword)
                    || $0.artist.localizedCaseInsensitiveContains(keyword)
            }
        } else if let song {
            target = tracks.first { $0.id == song.id } ?? tracks.first { $0.title == song.title }
        } else {
            target = tracks.first
        }

        guard let target else {
            return .result(dialog: IntentDialog("资料库还没有歌曲，请先在 Musicer 中添加音乐。"))
        }

        await MainActor.run {
            environment.player.queue = tracks
            environment.player.play(target)
        }
        return .result(dialog: IntentDialog("正在播放《\(target.title)》"))
    }
}

/// 暂停 / 继续播放
struct TogglePlaybackIntent: AppIntent {
    static var title: LocalizedStringResource = "播放或暂停"
    static var description = IntentDescription("控制 Musicer 的播放状态。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        await MainActor.run {
            environment.player.toggle()
        }
        let playing = await MainActor.run { environment.player.isPlaying }
        return .result(dialog: IntentDialog(playing ? "继续播放" : "已暂停"))
    }
}

/// 下一首
struct NextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "下一首"
    static var description = IntentDescription("跳到下一首歌曲。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        await MainActor.run { environment.player.next() }
        let title = await MainActor.run { environment.player.currentTrack?.title ?? "" }
        return .result(dialog: IntentDialog(title.isEmpty ? "已切到下一首" : "正在播放《\(title)》"))
    }
}

/// 上一首
struct PreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "上一首"
    static var description = IntentDescription("回到上一首歌曲。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        await MainActor.run { environment.player.previous() }
        let title = await MainActor.run { environment.player.currentTrack?.title ?? "" }
        return .result(dialog: IntentDialog(title.isEmpty ? "已切到上一首" : "正在播放《\(title)》"))
    }
}

// MARK: - 播放设置

/// 随机播放开关
struct ShuffleIntent: AppIntent {
    static var title: LocalizedStringResource = "随机播放"
    static var description = IntentDescription("打开或关闭 Musicer 的随机播放。")
    static var openAppWhenRun = false

    @Parameter(title: "开启")
    var enabled: Bool?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        let result = await MainActor.run { () -> Bool in
            if let enabled {
                environment.player.shuffle = enabled
            } else {
                environment.player.shuffle.toggle()
            }
            return environment.player.shuffle
        }
        return .result(dialog: IntentDialog(result ? "已开启随机播放" : "已关闭随机播放"))
    }
}

/// 设置交叉淡入淡出时长
struct SetCrossfadeIntent: AppIntent {
    static var title: LocalizedStringResource = "设置淡入淡出"
    static var description = IntentDescription("设置切歌时两首歌交叉渐变的时长（0–8 秒）。")
    static var openAppWhenRun = false

    @Parameter(title: "秒数", requestValueDialog: "淡入淡出要几秒？")
    var seconds: Double?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        let value = await MainActor.run { () -> Double in
            let clamped = min(8, max(0, seconds ?? environment.settings.crossfadeSeconds))
            environment.settings.crossfadeSeconds = clamped
            return clamped
        }
        return .result(dialog: IntentDialog(value <= 0 ? "已设为直接切换" : "淡入淡出已设为 \(value.formatted(.number.precision(.fractionLength(1)))) 秒"))
    }
}

/// 切换播放器样式（方形 / 唱片）
struct SetPlayerStyleIntent: AppIntent {
    static var title: LocalizedStringResource = "切换播放器样式"
    static var description = IntentDescription("在方形封面与唱片之间切换。")
    static var openAppWhenRun = false

    @Parameter(title: "样式")
    var style: PlayerStyleIntentValue

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        let applied = await MainActor.run { () -> PlayerStyle in
            let value: PlayerStyle = style == .vinyl ? .vinyl : .square
            environment.settings.playerStyle = value
            return value
        }
        return .result(dialog: IntentDialog(applied == .vinyl ? "已切换为唱片样式" : "已切换为方形样式"))
    }
}

/// 继续播放
struct ResumePlaybackIntent: AppIntent {
    static var title: LocalizedStringResource = "继续播放"
    static var description = IntentDescription("继续播放 Musicer 中的音乐。")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        await MainActor.run { environment.player.resume() }
        let title = await MainActor.run { environment.player.currentTrack?.title ?? "" }
        return .result(dialog: IntentDialog(title.isEmpty ? "已继续播放" : "正在播放《\(title)》"))
    }
}

/// 设置音量
struct SetVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "设置音量"
    static var description = IntentDescription("把 Musicer 的播放音量调整到指定百分比。")
    static var openAppWhenRun = false

    @Parameter(title: "百分比", requestValueDialog: "音量调到多少？")
    var percent: Double?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let environment = await MainActor.run { AppEnvironment.shared }
        let value = await MainActor.run { () -> Double in
            let clamped = min(1, max(0, (percent ?? 50) / 100))
            environment.player.volume = Float(clamped)
            return clamped
        }
        return .result(dialog: IntentDialog("音量已设为 \(Int(value * 100))%"))
    }
}

/// 播放器样式枚举（供快捷指令选择）
enum PlayerStyleIntentValue: String, AppEnum {
    case square
    case vinyl

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "播放器样式"

    static var caseDisplayRepresentations: [PlayerStyleIntentValue: DisplayRepresentation] = [
        .square: DisplayRepresentation(title: "方形"),
        .vinyl: DisplayRepresentation(title: "唱片")
    ]
}

// MARK: - 快捷指令入口

public struct MusicerShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayMusicIntent(),
            phrases: [
                "用 \(.applicationName) 播放歌曲",
                "用 \(.applicationName) 播放音乐"
            ],
            shortTitle: "播放歌曲",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: TogglePlaybackIntent(),
            phrases: [
                "用 \(.applicationName) 播放或暂停",
                "暂停 \(.applicationName)"
            ],
            shortTitle: "播放或暂停",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: ["用 \(.applicationName) 下一首"],
            shortTitle: "下一首",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: PreviousTrackIntent(),
            phrases: ["用 \(.applicationName) 上一首"],
            shortTitle: "上一首",
            systemImageName: "backward.fill"
        )
        AppShortcut(
            intent: ShuffleIntent(),
            phrases: ["用 \(.applicationName) 随机播放"],
            shortTitle: "随机播放",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: SetCrossfadeIntent(),
            phrases: ["用 \(.applicationName) 设置淡入淡出"],
            shortTitle: "设置淡入淡出",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: SetPlayerStyleIntent(),
            phrases: ["用 \(.applicationName) 切换播放器样式"],
            shortTitle: "切换播放器样式",
            systemImageName: "opticaldisc"
        )
        AppShortcut(
            intent: ResumePlaybackIntent(),
            phrases: [
                "用 \(.applicationName) 继续播放",
                "用 \(.applicationName) 接着播放"
            ],
            shortTitle: "继续播放",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: SetVolumeIntent(),
            phrases: ["用 \(.applicationName) 调整音量"],
            shortTitle: "调整音量",
            systemImageName: "speaker.wave.2.fill"
        )
    }
}
