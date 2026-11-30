import SwiftUI

/// 参考 Apple Music 播放页：上方封面（方形或唱片）+ 歌词铺满主区域 + 底部控制区。
struct NowPlayingView: View {
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var artworkMode: ArtworkMode = .cover
    @State private var showQueue = false
    @State private var page: MusicPage?

    private enum ArtworkMode {
        case cover, lyrics
    }

    private var track: Track? { player.currentTrack }

    private var palette: ArtworkPalette.Palette? {
        ArtworkPalette.palette(from: track?.artworkData)
    }

    private var tintColor: Color {
        if let palette { return Color(uiColor: palette.vivid) }
        return settings.accentColor(for: track)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backgroundView(geo)
                if let track {
                    VStack(spacing: 0) {
                        grabber
                        if artworkMode == .cover {
                            Spacer(minLength: 6)
                            artworkArea(track: track, size: cardSize(for: geo))
                            Spacer(minLength: 12)
                            titleRow(track)
                        } else {
                            compactHeader(track)
                            lyricsArea(track)
                        }
                        if let message = player.interruptionMessage {
                            interruptionHint(message)
                        }
                        progressSection(track)
                        transportControls
                        volumeRow
                        bottomRow
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 48)
                    .padding(.bottom, 16)
                } else {
                    emptyState
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_LYRICS"] == "1" {
                artworkMode = .lyrics
            }
            if let target = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_PAGE"] {
                if let track {
                    page = target == "album" ? .album(track.album) : .artist(track.artist)
                }
            }
            #endif
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .presentationDetents([.medium, .large])
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(item: $page) { target in
            switch target {
            case .artist(let name):
                MusicCollectionPage(kind: .artist, name: name)
            case .album(let name):
                MusicCollectionPage(kind: .album, name: name)
            }
        }
    }

    private func cardSize(for geo: GeometryProxy) -> CGFloat {
        min(geo.size.width - 108, 300)
    }

    // MARK: - 背景

    private func backgroundView(_ geo: GeometryProxy) -> some View {
        ZStack {
            Color.black
            if let image = ArtworkCache.shared.image(for: track?.artworkData) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaledToFill()
                    .clipped()
                    .blur(radius: 42)
                    .opacity(0.55)
            }
            LinearGradient(
                colors: [tintColor.opacity(0.5), tintColor.opacity(0.16), .black.opacity(0.82)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
    }

    // MARK: - 顶部抓手

    private var grabber: some View {
        Capsule()
            .fill(.white.opacity(0.35))
            .frame(width: 38, height: 5)
            .padding(.top, 4)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onEnded { value in
                        if value.translation.height > 40 {
                            withAnimation { player.expanded = false }
                        }
                    }
            )
    }

    // MARK: - 封面区域（方形 / 唱片）

    @ViewBuilder
    private func artworkArea(track: Track, size: CGFloat) -> some View {
        switch settings.playerStyle {
        case .square:
            ArtworkView(data: track.artworkData, size: size, radius: 16)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
                .contentShape(Rectangle())
                .onTapGesture { showLyrics() }
        case .vinyl:
            vinylView(track: track, size: size)
                .onTapGesture { showLyrics() }
        }
    }

    /// 唱片样式：整张歌曲图片作为唱片盘面
    private func vinylView(track: Track, size: CGFloat) -> some View {
        ZStack {
            // 盘面 = 歌曲图片（播放时匀速旋转，暂停时停在当前角度）
            SpinningRecord(track: track, size: size, spinning: settings.vinylRotation)

            // 唱臂（在盘面之上，不随唱片旋转；与唱片同尺寸保证坐标系一致）
            TonearmView(trackId: track.id)
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
    }

    // MARK: - 标题与更多菜单

    private func titleRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            titleAndArtist(track, titleFont: .title3.weight(.semibold), artistFont: .subheadline, spacing: 4)
            Spacer(minLength: 8)
            moreMenu
        }
        .padding(.bottom, 10)
    }

    /// 歌名 + 歌手文本块
    private func titleAndArtist(_ track: Track, titleFont: Font, artistFont: Font, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(track.title)
                .font(titleFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(track.artist)
                .font(artistFont)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
        }
    }

    /// 歌词模式下的顶栏：小封面 + 歌名 + 更多
    private func compactHeader(_ track: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkView(data: track.artworkData, size: 48, radius: 6)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.25)) { artworkMode = .cover }
                }
            titleAndArtist(track, titleFont: .subheadline.weight(.semibold), artistFont: .caption, spacing: 2)
            Spacer(minLength: 8)
            moreMenu
        }
        .padding(.bottom, 6)
    }

    private var moreMenu: some View {
        Menu {
            Section("信息") {
                if let track {
                    Button { page = .artist(track.artist) } label: {
                        Label("查看艺术家主页", systemImage: "person.fill")
                    }
                    Button { page = .album(track.album) } label: {
                        Label("前往专辑", systemImage: "square.stack")
                    }
                }
            }
            Section("播放") {
                Button { player.shuffle.toggle() } label: {
                    // 用 Label 让图标排在右侧（与「循环模式」的图标一致）
                    Label("随机播放", systemImage: player.shuffle ? "checkmark" : "shuffle")
                }
                Button { player.cycleRepeat() } label: {
                    Label("循环模式：\(repeatTitle)", systemImage: "repeat")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    private var repeatTitle: String {
        switch player.repeatMode {
        case .off: return "关闭"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }

    // MARK: - 歌词区域（铺满主区域）

    private func lyricsArea(_ track: Track) -> some View {
        LyricsView(track: track)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 4)
    }

    private func showLyrics() {
        withAnimation(.easeInOut(duration: 0.25)) { artworkMode = .lyrics }
    }

    private func interruptionHint(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "pause.circle.fill")
            Text(message)
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.white.opacity(0.14), in: Capsule())
        .padding(.bottom, 10)
    }

    // MARK: - 进度与音质

    private func progressSection(_ track: Track) -> some View {
        VStack(spacing: 8) {
            SlimSlider(
                value: Binding(get: { player.progress }, set: { player.seek(to: $0) }),
                range: 0...max(1, track.duration)
            )
            HStack {
                Text(timeText(player.progress))
                Spacer(minLength: 6)
                // 音质档位徽标（AAC / Lossless / Hi-Res Lossless / Dolby Atmos）
                QualityBadgeView(tier: track.qualityTier)
                Spacer(minLength: 6)
                Text("-" + timeText(max(0, track.duration - player.progress)))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.bottom, 14)
    }

    // MARK: - 传输控制

    private var transportControls: some View {
        HStack(spacing: 54) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
            }
        }
        .padding(.bottom, 18)
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.75))
            SlimSlider(
                value: Binding(get: { Double(player.volume) }, set: { player.volume = Float($0) }),
                range: 0...1
            )
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.bottom, 22)
    }

    // MARK: - 底部图标

    private var bottomRow: some View {
        HStack {
            if settings.showLyricsButton {
                Button { toggleLyrics() } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(artworkMode == .lyrics ? 1 : 0.88))
                }
            }
            Spacer()
            // 系统音频输出 / 投屏设备选择器
            RoutePicker()
                .frame(width: 26, height: 26)
                .opacity(0.9)
            Spacer()
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
            }
        }
        .padding(.horizontal, 28)
    }

    private func toggleLyrics() {
        withAnimation(.easeInOut(duration: 0.25)) {
            artworkMode = artworkMode == .lyrics ? .cover : .lyrics
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note").font(.system(size: 56)).foregroundStyle(.white.opacity(0.8))
            Text("还没有播放歌曲").font(.title3.weight(.semibold)).foregroundStyle(.white)
            Button("关闭") { withAnimation { player.expanded = false } }
                .buttonStyle(.borderedProminent)
                .tint(settings.accentColor(for: nil))
        }
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 铺满主区域的歌词视图（参考 Apple Music）
private struct LyricsView: View {
    let track: Track
    @EnvironmentObject private var player: CrossfadePlayer

    private var lines: [LyricLine] { track.lyrics }
    private var currentIndex: Int? { LyricsParser.index(at: player.progress, in: lines) }

    var body: some View {
        Group {
            if lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.xmark").font(.title2).foregroundStyle(.white.opacity(0.45))
                    Text("这首歌还没有歌词").font(.subheadline).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                lyricRow(line, index: index)
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    // 点击歌词跳转到该句时间
                                    .onTapGesture {
                                        if let time = line.time { player.seek(to: time) }
                                    }
                                    .animation(.easeInOut(duration: 0.2), value: currentIndex)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .onChange(of: currentIndex) { _, new in
                        guard let new, new < lines.count else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(lines[new].id, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lyricRow(_ line: LyricLine, index: Int) -> some View {
        let isCurrent = currentIndex == index
        VStack(alignment: .leading, spacing: 4) {
            if line.isWordTimed {
                wordText(line, isCurrent: isCurrent)
            } else {
                Text(line.text)
                    .font(isCurrent ? .title2.weight(.bold) : .title3.weight(.semibold))
                    .foregroundStyle(color(for: index))
            }
            // 翻译：字体更小
            if let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(isCurrent ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(color(for: index).opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 逐字歌词：已唱词高亮、当前词最亮、未唱词淡出（用 AttributedString 保证每个词独立着色且能正常换行）
    private func wordText(_ line: LyricLine, isCurrent: Bool) -> some View {
        let activeIndex = isCurrent ? LyricsParser.activeWordIndex(at: player.progress, in: line) : nil
        var attributed = AttributedString()
        for (index, word) in line.words.enumerated() {
            var piece = AttributedString(word.text)
            if let active = activeIndex {
                piece.foregroundColor = index <= active ? .white : .white.opacity(0.42)
            } else {
                piece.foregroundColor = .white.opacity(0.42)
            }
            attributed.append(piece)
        }
        return Text(attributed)
            .font(isCurrent ? .title2.weight(.bold) : .title3.weight(.semibold))
    }

    private func color(for index: Int) -> Color {
        guard let current = currentIndex else { return .white.opacity(0.6) }
        if index == current { return .white }
        if index < current { return .white.opacity(0.28) }
        return .white.opacity(0.5)
    }
}

/// 旋转的唱片：播放时以 15 秒一圈匀速旋转，
/// 暂停时停在当前角度（不归位），恢复播放后从原角度继续，全程无加速、无卡顿。
private struct SpinningRecord: View {
    let track: Track
    let size: CGFloat
    /// 是否随播放旋转（对应设置里的「播放时旋转唱片」）
    let spinning: Bool
    @EnvironmentObject private var player: CrossfadePlayer

    /// 一圈的时长（秒）
    private let period: Double = 15

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !player.isPlaying || !spinning)) { timeline in
            let date = timeline.date
            let angle = (player.spinElapsed / period * 360).truncatingRemainder(dividingBy: 360)

            ZStack {
                // 盘面 = 歌曲图片
                ArtworkView(data: track.artworkData, size: size, radius: size / 2)
                    .rotationEffect(.degrees(angle))
                    .overlay {
                        // 唱片沟槽
                        ForEach(0..<7, id: \.self) { index in
                            Circle()
                                .stroke(.black.opacity(0.10), lineWidth: 1)
                                .padding(size * 0.055 * CGFloat(index + 1))
                        }
                    }
                    .shadow(color: .black.opacity(0.5), radius: 18, y: 10)

                // 边缘暗角
                Circle().stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [.clear, .clear, .black.opacity(0.25), .clear]),
                        center: .center
                    ),
                    lineWidth: size * 0.08
                )
                .blur(radius: 6)

                // 旋转高光，让转动可见
                Circle()
                    .fill(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: .white.opacity(0.22), location: 0.0),
                                .init(color: .clear, location: 0.16),
                                .init(color: .clear, location: 0.55),
                                .init(color: .white.opacity(0.12), location: 0.72),
                                .init(color: .clear, location: 0.86)
                            ]),
                            center: .center
                        )
                    )
                    .blendMode(.plusLighter)
                    .rotationEffect(.degrees(angle))
                    .allowsHitTesting(false)
            }
            .onChange(of: date) { _, new in
                // 由播放器推进累计角度：内部会校验时间戳单调递增，
                // 避免把暂停的这段时间一次性算进去导致唱片猛转一下。
                player.advanceSpin(at: new)
            }
        }
    }
}

/// 唱片机唱臂：支点固定在唱片左上角，唱臂分两段直线；
/// 用 `rotationEffect` + 自定义 anchor 绕支点转动，`withAnimation` 负责抬起/落针的过渡。
private struct TonearmView: View {
    /// 当前歌曲 id（切歌时唱臂抬起再落回）
    let trackId: String?
    @EnvironmentObject private var player: CrossfadePlayer

    /// 0 = 落针，1 = 抬起停放
    @State private var lift: Double = 0

    var body: some View {
        GeometryReader { geo in
            let disc = geo.size.width
            // 支点在唱片左上角外侧
            let pivot = CGPoint(x: disc * 0.10, y: disc * -0.05)
            // 两段直线：支点 → 折角 → 唱头（唱针落在 2 点钟方向、外圈第二圈）
            let elbow = CGPoint(x: disc * 0.46, y: disc * 0.04)
            let head = CGPoint(x: disc * 0.838, y: disc * 0.305)
            // 抬起时绕支点逆时针转到水平
            let parkAngle = -Foundation.atan2(head.y - pivot.y, head.x - pivot.x) * 180.0 / Double.pi
            // 唱头朝向 = 最后一段方向
            let headDx = head.x - elbow.x
            let headDy = head.y - elbow.y
            let headAngle = Foundation.atan2(headDy, headDx) * 180.0 / Double.pi
            let headLength = max(1, (headDx * headDx + headDy * headDy).squareRoot())
            // 唱头中心沿最后一段后退，让唱针正好落在 head 上
            let headCenter = CGPoint(
                x: head.x - headDx / headLength * disc * 0.040,
                y: head.y - headDy / headLength * disc * 0.040
            )

            ZStack {
                // 转轴
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.95), Color.white.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: disc * 0.07, height: disc * 0.07)
                    .overlay { Circle().stroke(.white.opacity(0.4), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .position(pivot)

                // 唱臂：两段直线，转折分明
                Path { path in
                    path.move(to: pivot)
                    path.addLine(to: elbow)
                    path.addLine(to: head)
                }
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.95), Color.white.opacity(0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: max(3, disc * 0.015), lineCap: .round, lineJoin: .round)
                )
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)

                // 唱头（唱针座）
                ZStack {
                    RoundedRectangle(cornerRadius: disc * 0.010, style: .continuous)
                        .fill(Color.white.opacity(0.92))
                        .frame(width: disc * 0.082, height: disc * 0.040)
                        .overlay {
                            RoundedRectangle(cornerRadius: disc * 0.010, style: .continuous)
                                .stroke(.white.opacity(0.55), lineWidth: 1)
                        }
                        .rotationEffect(.degrees(headAngle))
                    // 唱针
                    Capsule()
                        .fill(Color.white.opacity(0.95))
                        .frame(width: max(1, disc * 0.005), height: disc * 0.018)
                        .offset(y: disc * 0.017)
                        .rotationEffect(.degrees(headAngle - 90))
                }
                .position(headCenter)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            }
            // 围绕支点转动：抬起时逆时针转到水平停放
            .rotationEffect(.degrees(parkAngle * lift), anchor: UnitPoint(x: pivot.x / disc, y: pivot.y / disc))
        }
        .onAppear { lift = player.isPlaying ? 0 : 1 }
        .onChange(of: player.isPlaying) { _, playing in
            // 播放 → 落针；暂停 → 抬起
            withAnimation(.easeInOut(duration: 0.5)) {
                lift = playing ? 0 : 1
            }
        }
        .onChange(of: trackId) { _, _ in
            // 切歌：唱臂抬起再落回
            guard player.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.35)) { lift = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                // 期间若已暂停，则保持抬起，不要落回唱片
                guard player.isPlaying else { return }
                withAnimation(.easeInOut(duration: 0.4)) { lift = 0 }
            }
        }
    }
}

/// 播放页可跳转的页面
enum MusicPage: Identifiable {
    case artist(String)
    case album(String)

    var id: String {
        switch self {
        case .artist(let name): return "artist-\(name)"
        case .album(let name): return "album-\(name)"
        }
    }
}

/// 艺术家 / 专辑页面（结构一致，用 kind 区分头部样式）
struct MusicCollectionPage: View {
    enum Kind {
        case artist
        case album

        /// 专辑页用方形封面，艺术家页用圆形头像
        var usesRoundArtwork: Bool { self == .artist }
    }

    let kind: Kind
    let name: String
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @Environment(\.dismiss) private var dismiss

    private var tracks: [Track] {
        switch kind {
        case .artist: return library.tracks.filter { $0.artist == name }
        case .album: return library.tracks.filter { $0.album == name }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        ArtworkView(
                            data: tracks.first?.artworkData,
                            size: kind.usesRoundArtwork ? 140 : 170,
                            radius: kind.usesRoundArtwork ? 70 : 12
                        )
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 6)

                        VStack(spacing: 4) {
                            Text(name)
                                .font(kind.usesRoundArtwork ? .title2.weight(.bold) : .title3.weight(.bold))
                            if kind == .album {
                                Text(tracks.first?.artist ?? "")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(tracks.count) 首歌曲")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .listRowBackground(Color.clear)
                }

                Section("歌曲") {
                    ForEach(tracks) { track in
                        TrackRow(track: track)
                            .onTapGesture {
                                player.play(track)
                                dismiss()
                            }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// 播放队列（半屏弹出）
private struct QueueSheet: View {
    @EnvironmentObject private var player: CrossfadePlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, track in
                    HStack(spacing: 10) {
                        ArtworkView(data: track.artworkData, size: 36, radius: 5)
                        VStack(alignment: .leading) {
                            Text(track.title).font(.subheadline).lineLimit(1)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if track.id == player.currentTrack?.id {
                            Image(systemName: "waveform").foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { player.playTrack(at: index) }
                }
            }
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
