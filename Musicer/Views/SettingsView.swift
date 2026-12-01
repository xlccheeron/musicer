import SwiftUI
import AppIntents

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 22) {
                    SettingsCard(rows: [
                        SettingsRow(title: "外观", symbol: "paintpalette", value: settings.appearance.title, destination: "appearance"),
                        SettingsRow(title: "播放", symbol: "play.circle", value: nil, destination: "playback"),
                        SettingsRow(title: "媒体库", symbol: "music.note.list", value: nil, destination: "library"),
                        SettingsRow(title: "Siri与快捷指令", symbol: "wand.and.stars", value: nil, destination: "siri")
                    ])

                    SettingsCard(rows: [
                        SettingsRow(title: "关于", symbol: "info.circle", value: "1.0", destination: "about")
                    ])
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("设置")
            .navigationDestination(for: String.self) { value in
                switch value {
                case "appearance": AppearanceSettingsView()
                case "playback": PlaybackSettingsView()
                case "library": LibrarySettingsView()
                case "siri": SiriSettingsView()
                case "about": AboutSettingsView()
                case "eq": GraphicEQView()
                default: EmptyView()
                }
            }
        }
        .onAppear {
            #if DEBUG
            if let target = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_SETTINGS"] {
                path = target == "eq" ? ["playback", "eq"] : [target]
            }
            #endif
        }
    }
}

/// 设置卡片中的一行
private struct SettingsRow: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    let value: String?
    let destination: String
}

/// 圆角分组卡片，行间留足间距、卡片之间也留白
private struct SettingsCard: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    let rows: [SettingsRow]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider()
                        .padding(.leading, 54)
                        .padding(.vertical, 1)
                }
                NavigationLink(value: row.destination) {
                    HStack(spacing: 14) {
                        Image(systemName: row.symbol)
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(accentColor)
                            .frame(width: 22)
                        Text(row.title)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 10)
                        if let value = row.value {
                            Text(value)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 15)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }
}

// MARK: - 外观

struct AppearanceSettingsView: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section("外观模式") {
                Picker("外观", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                // 与下方「主题强调色」卡片左右对齐
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }

            Section("标签栏") {
                Toggle("只显示图标", isOn: $settings.tabBarIconsOnly)
                Text("开启后底部标签栏隐藏文字，只保留图标；关闭则恢复「资料库 / 搜索 / 设置」文字。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("主题强调色") {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                    spacing: 18
                ) {
                    ForEach(AccentChoice.allCases) { choice in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { settings.accent = choice }
                        } label: {
                            VStack(spacing: 8) {
                                swatch(for: choice)
                                    .frame(width: 48, height: 48)
                                Text(choice.title)
                                    .font(.caption2)
                                    .foregroundStyle(settings.accent == choice ? accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 12)
                Text("「随机」会取当前歌曲封面的主色作为强调色，随歌曲自动变化。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("外观")
    }

    @ViewBuilder
    private func swatch(for choice: AccentChoice) -> some View {
        if let color = choice.color {
            Circle()
                .fill(color)
                .overlay {
                    Circle().strokeBorder(settings.accent == choice ? Color.primary : Color.clear, lineWidth: 2.5)
                }
        } else {
            Circle()
                .fill(
                    AngularGradient(
                        gradient: Gradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red]),
                        center: .center
                    )
                )
                .overlay {
                    Circle().strokeBorder(settings.accent == choice ? Color.primary : Color.clear, lineWidth: 2.5)
                }
        }
    }
}

// MARK: - 播放

struct PlaybackSettingsView: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var player: CrossfadePlayer

    private let presets: [Double] = [0, 2, 4, 6, 8]

    var body: some View {
        Form {
            Section("均衡器") {
                NavigationLink(value: "eq") {
                    LabeledContent("GraphicEQ 均衡器") {
                        Text(settings.eqEnabled ? settings.eqPresetName : "未启用")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("播放控制") {
                Toggle("显示歌词按钮", isOn: $settings.showLyricsButton)
                Picker("播放器样式", selection: $settings.playerStyle) {
                    ForEach(PlayerStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                if settings.playerStyle == .vinyl {
                    Toggle("播放时旋转唱片", isOn: $settings.vinylRotation)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("淡入淡出")
                        Spacer()
                        Text("\(settings.crossfadeSeconds, specifier: "%.1f") 秒")
                            .foregroundStyle(accentColor)
                            .monospacedDigit()
                    }
                    SlimSlider(
                        value: Binding(
                            get: { settings.crossfadeSeconds },
                            set: { settings.crossfadeSeconds = ($0 * 2).rounded() / 2 }
                        ),
                        range: 0...8,
                        tint: accentColor
                    )
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { value in
                            Button {
                                settings.crossfadeSeconds = value
                            } label: {
                                Text(value == 0 ? "直切" : "\(Int(value))s")
                                    .font(.caption.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        abs(settings.crossfadeSeconds - value) < 0.01
                                            ? accentColor.opacity(0.18)
                                            : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("两首歌按此时长交叉渐变；0 秒表示立即切换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("播放")
    }
}

// MARK: - 媒体库

struct LibrarySettingsView: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var settings: SettingsStore
    @State private var showingFiles = false
    @State private var showingFolder = false

    var body: some View {
        Form {
            Section("音乐来源") {
                Button {
                    Task { @MainActor in await library.rescanSources() }
                } label: {
                    Label(
                        library.isScanning ? "正在扫描文件夹…" : "重新扫描文件夹",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(library.isScanning)

                if library.sources.isEmpty {
                    Text("还没有添加音乐来源").foregroundStyle(.secondary)
                } else {
                    ForEach(library.sources) { source in
                        HStack(spacing: 12) {
                            Image(systemName: source.kind.symbol)
                                .foregroundStyle(accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name).lineLimit(1)
                                Text("\(library.trackCount(for: source)) 首歌曲 · \(source.kind.title)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                library.removeSource(source)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Button {
                    showingFiles = true
                } label: {
                    Label("添加音乐文件", systemImage: "music.note")
                }
                Button {
                    showingFolder = true
                } label: {
                    Label("添加文件夹", systemImage: "folder")
                }
            }

            Section("在资料库中显示") {
                Toggle("所有音乐", isOn: $settings.showAllSongs)
                Toggle("艺术家", isOn: $settings.showArtists)
                Toggle("专辑", isOn: $settings.showAlbums)
            }
        }
        .navigationTitle("媒体库")
        .sheet(isPresented: $showingFiles) {
            DocumentPicker(kind: .files) { urls in
                Task { @MainActor in await library.addFiles(urls) }
            }
        }
        .sheet(isPresented: $showingFolder) {
            DocumentPicker(kind: .folder) { urls in
                guard let folder = urls.first else { return }
                Task { @MainActor in await library.addFolder(folder) }
            }
        }
    }
}

// MARK: - Siri 与快捷指令

struct SiriSettingsView: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("用 Siri 控制 Musicer")
                            .font(.body.weight(.medium))
                        Text("播放、暂停、切歌、随机播放、调整音量与切换播放器样式都可以交给 Siri。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)

                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("可用的快捷指令动作") {
                ForEach(SiriAction.all) { action in
                    HStack(spacing: 12) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(accentColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(action.title)
                                .font(.body.weight(.medium))
                            Text(action.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("「用 Musicer \(action.phrase)」")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Section("播放时直接对 Siri 说") {
                ForEach(["嘿 Siri，暂停", "嘿 Siri，继续播放", "嘿 Siri，下一首", "嘿 Siri，上一首", "嘿 Siri，快进 15 秒", "嘿 Siri，快退 15 秒", "嘿 Siri，我在听什么？"], id: \.self) { phrase in
                    Text("「\(phrase)」")
                        .font(.subheadline)
                }
                Text("这些语音指令来自系统的媒体播控能力；其余动作可在「设置 → Siri 与搜索 → 快捷指令」中查看或添加到自定义快捷指令。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Siri与快捷指令")
    }
}

/// 快捷指令动作说明
private struct SiriAction: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let phrase: String
    let symbol: String

    static let all: [SiriAction] = [
        SiriAction(title: "播放歌曲",
                   detail: "播放资料库中的指定歌曲，可挑选歌手或专辑。",
                   phrase: "播放歌曲",
                   symbol: "play.fill"),
        SiriAction(title: "播放或暂停",
                   detail: "在播放与暂停之间切换。",
                   phrase: "播放或暂停",
                   symbol: "playpause.fill"),
        SiriAction(title: "继续播放",
                   detail: "从暂停处继续播放当前歌曲。",
                   phrase: "继续播放",
                   symbol: "forward.fill"),
        SiriAction(title: "下一首 / 上一首",
                   detail: "在播放队列中切换歌曲。",
                   phrase: "下一首",
                   symbol: "backward.end.fill"),
        SiriAction(title: "随机播放",
                   detail: "打开或关闭随机播放。",
                   phrase: "随机播放",
                   symbol: "shuffle"),
        SiriAction(title: "设置淡入淡出",
                   detail: "设置切歌时两首歌交叉渐变的时长（0–8 秒）。",
                   phrase: "设置淡入淡出",
                   symbol: "waveform"),
        SiriAction(title: "切换播放器样式",
                   detail: "在方形封面与旋转唱片之间切换。",
                   phrase: "切换播放器样式",
                   symbol: "opticaldisc"),
        SiriAction(title: "调整音量",
                   detail: "把播放音量调整到指定百分比。",
                   phrase: "调整音量",
                   symbol: "speaker.wave.2.fill")
    ]
}

// MARK: - 关于

struct AboutSettingsView: View {
    @Environment(\.musicerAccent) private var accentColor: Color

    var body: some View {
        Form { content }
            .navigationTitle("关于")
    }

    @ViewBuilder
    private var content: some View {
        Section {
                HStack(spacing: 14) {
                    // 与桌面图标保持一致：直接使用 App 图标资源
                    Image("AppLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Musicer（妙私卡）")
                            .font(.title2.weight(.bold))
                        Text("版本 1.0")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("作者：xlccheeron")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)

                Text("纯本地播放，专注听感与仪式感的 iOS 音乐播放器。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("软件特色") {
                FeatureRow(symbol: "waveform.path",
                           title: "交叉淡入淡出",
                           detail: "切歌时两首歌按 0–8 秒自定义时长交叉渐变，也能设为直接切换。")
                FeatureRow(symbol: "shuffle",
                           title: "随机、顺序与循环播放",
                           detail: "随机播放会把当前播放列表重新打乱，并让当前歌曲继续排在最前；支持关闭、列表循环与单曲循环三种模式，随机与顺序分别用交叉箭头和平行箭头图标区分。")
                FeatureRow(symbol: "slider.vertical.3",
                           title: "十段图形均衡器",
                           detail: "内置 GraphicEQ 十段均衡与七种预设，基于音频处理单元实时生效，可随时开关。")
                FeatureRow(symbol: "quote.bubble",
                           title: "逐行 / 逐字歌词",
                           detail: "读取内嵌 LRC 歌词，支持逐行与逐字时间轴、翻译对照显示，点击任意一句即可跳转到该时间播放。")
                FeatureRow(symbol: "paintpalette",
                           title: "封面取色主题",
                           detail: "播放器背景与强调色取自当前歌曲封面的主色，随歌曲自动变化。")
                FeatureRow(symbol: "opticaldisc",
                           title: "方形 / 唱片两种播放器",
                           detail: "封面可切换为黑胶唱片，配有唱臂与唱针，播放时缓缓转动（15 秒一圈），也可用方形封面展示。")
                FeatureRow(symbol: "arrow.down.to.line.compact",
                           title: "抽屉式播放页",
                           detail: "从顶部横条或封面下滑即可收起播放页，页面跟着手指移动；歌词页顶栏同样可以下滑收起，一键再展开。")
                FeatureRow(symbol: "speedometer",
                           title: "变速播放",
                           detail: "支持调整播放速度，可通过 Siri、锁屏控制中心或快捷指令直接改变，播放状态与进度同步显示。")
                FeatureRow(symbol: "hifispeaker",
                           title: "音质档位标识",
                           detail: "识别并显示 AAC、Lossless、Hi-Res Lossless 与 Dolby Atmos 四档音质。")
                FeatureRow(symbol: "airplayaudio",
                           title: "系统投屏与外放",
                           detail: "内置系统输出设备选择器，可在 iPhone、耳机与外放设备之间切换。")
                FeatureRow(symbol: "music.note.list",
                           title: "资料库与搜索",
                           detail: "按歌曲、歌手、专辑整理本地音乐，支持关键词与歌词搜索，展示内容可在媒体库设置中自定义。")
                FeatureRow(symbol: "list.bullet.rectangle",
                           title: "播放队列",
                           detail: "随时查看当前播放队列与正在播放的曲目。")
                FeatureRow(symbol: "lock.shield",
                           title: "锁屏与后台播放",
                           detail: "支持锁屏信息、后台播放与控制中心操作。")
                FeatureRow(symbol: "wand.and.stars",
                           title: "快捷指令与 Siri",
                           detail: "内置 App Intents，可在「快捷指令」中调用播放、暂停、切歌、随机播放、调整音量与切换播放器样式；播放时还能直接对 Siri 说暂停、下一首、快进或问「我在听什么」。")
                FeatureRow(symbol: "iphone",
                           title: "外观与屏幕适配",
                           detail: "强调色可选随机或七种固定色，支持浅色、深色与跟随系统；界面按屏幕尺寸自适应，从 iPhone SE 到 Pro Max 都能完整显示。")
            }

            Section("支持的音频格式") {
                FeatureRow(symbol: "checkmark.seal",
                           title: "系统原生解码 · 可直接播放",
                           detail: "MP3、M4A / AAC、ALAC、M4B、WAV、AIFF、FLAC。其中 ALAC 与 FLAC 为无损格式，M4B 常用于有声书。")
                FeatureRow(symbol: "folder.badge.questionmark",
                           title: "可导入资料库 · 取决于系统解码",
                           detail: "OGG、OGA、OPUS、MP2。iOS 本身不提供 Ogg Vorbis 与 Opus 解码器，这类文件可以导入并显示在资料库中，但能否播放取决于系统与设备的解码能力。")
                Text("导入方式：在「设置 - 媒体库 - 音乐来源」中添加文件或整个文件夹；文件夹来源可随时重新扫描，新增或恢复已移除的歌曲。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("隐私") {
                Label {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("只在原位置读取")
                            .font(.body.weight(.medium))
                        Text("Musicer 仅在你授权后读取本地音乐文件，不会把音频复制进 App 目录或缓存，也不会上传任何内容。应用只保存文件访问书签与显示所需的元信息。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "hand.raised.fingers.spread")
                        .foregroundStyle(accentColor)
                }
            }
    }
}

/// 关于页的一条特色说明
private struct FeatureRow: View {
    @Environment(\.musicerAccent) private var accentColor: Color
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}
