import SwiftUI

/// 参考 Apple Music 播放页：上方封面（方形或唱片）+ 歌词铺满主区域 + 底部控制区。
struct NowPlayingView: View {
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var artworkMode: ArtworkMode = .cover
    @State private var showQueue = false
    @State private var page: MusicPage?
    /// 下滑收起时的跟手位移
    @State private var dismissDrag: CGFloat = 0
    /// 本次手势中出现过的最大下滑速度（pt/s），用于识别手指明显加速的甩动
    @State private var dismissPeakVelocity: CGFloat = 0
    /// 音质详情弹窗
    @State private var showingQuality = false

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
            // 小屏（SE2 起）按高度等比收缩控件与间距；大屏保持设计尺寸，不放大
            let s = Self.layoutScale(forHeight: geo.size.height)
            ZStack {
                backgroundView(geo)
                if let track {
                    VStack(spacing: 0) {
                        // 紫色区域：顶部横条固定在页面最上方
                        Capsule()
                            .fill(.white.opacity(0.35))
                            .frame(width: 38 * s, height: 5 * s)
                            .frame(height: 34 * s)
                            .contentShape(Rectangle())
                            .gesture(dismissGesture(pageHeight: geo.size.height))

                        // 蓝色区域：封面 / 歌词显示区（占满中间空间）
                        Group {
                            if artworkMode == .cover {
                                artworkArea(track: track, size: artworkSize(for: geo, scale: s))
                                    .contentShape(Rectangle())
                                    .gesture(dismissGesture(pageHeight: geo.size.height))
                            } else {
                                // 歌词页：标题栏在蓝框顶部，歌词在剩余空间靠左居中
                                VStack(spacing: 0) {
                                    compactHeader(track, pageHeight: geo.size.height)
                                    lyricsArea(track)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        // 红色区域：控件整体靠下
                        if artworkMode == .cover {
                            titleRow(track, scale: s)
                        }
                        if let message = player.interruptionMessage {
                            interruptionHint(message, scale: s)
                        }
                        progressSection(track, scale: s)
                        transportControls(scale: s)
                        volumeRow(scale: s)
                        bottomRow(scale: s)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 52 * s)   // 让横条落在状态栏下方的紫色区域
                    .padding(.bottom, 8 * s)
                    // 抽屉式整体跟手下移：横条/封面/控件一起联动
                    .offset(y: dismissDrag)
                    // 跟手阶段不走任何隐式动画，避免逐帧刷新被插值造成抽搐
                    .animation(nil, value: dismissDrag)
                } else {
                    emptyState
                }
                if showingQuality, let track {
                    QualityDetailOverlay(track: track) { showingQuality = false }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            #if DEBUG
            if let drag = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_DRAG"], let value = Double(drag) {
                dismissDrag = value
            }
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

    // MARK: - 下滑收起手势

    /// 布局缩放系数：以 iPhone X（812pt 高）为 1。
    /// 小屏（SE2 等）按高度等比收缩控件与间距，避免底部控件被挤出屏幕；
    /// 大屏（Pro Max 及以内）保持设计尺寸不放大，更大的屏幕同样按 1 处理。
    private static func layoutScale(forHeight height: CGFloat) -> CGFloat {
        min(1, max(0.80, height / 812))
    }

    /// 封面显示尺寸：接近满宽，高度自适应中间区域
    private func artworkSize(for geo: GeometryProxy, scale s: CGFloat) -> CGFloat {
        min(geo.size.width - 52 * s, geo.size.height * 0.5 * s)
    }

    /// 顶部横条 / 封面 / 歌词顶栏下滑：跟手移动，滑过一段距离或明显加速即收起。
    /// 手势期间不做任何隐式动画，保证逐帧跟手、不抽搐。
    private func dismissGesture(pageHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                // 记录本次手势出现过的最大下滑速度（系统给出的甩动速度，pt/s）
                dismissPeakVelocity = max(dismissPeakVelocity, value.velocity.height)
                // 完全跟手：手指移动多少，页面就下移多少（向上回拖时同样跟随回弹）
                dismissDrag = max(0, value.translation.height)
            }
            .onEnded { value in
                let decision = Self.dismissDecision(
                    distance: value.translation.height,
                    velocity: dismissPeakVelocity,
                    pageHeight: pageHeight
                )
                dismissPeakVelocity = 0
                switch decision {
                case .dismiss:
                    // 保留当前位移：页面从现在的位置直接滑出，
                    // 不先归零（否则会先弹回顶部再收起，出现明显抽搐）。
                    withAnimation(.easeInOut(duration: 0.26)) { player.expanded = false }
                case .cancel:
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { dismissDrag = 0 }
                }
            }
    }

    /// 下滑收起的判定结果
    enum DismissDecision {
        case dismiss
        case cancel
    }

    /// 判定规则：
    /// - 累计下滑距离超过阈值（匀速或减速滑一段距离）→ 收起；
    /// - 甩动速度明显（手指加速滑动）→ 收起；
    /// - 其余情况松手回弹。
    static func dismissDecision(distance: CGFloat, velocity: CGFloat, pageHeight: CGFloat) -> DismissDecision {
        let threshold = min(max(pageHeight * 0.14, 70), 140)
        if distance > threshold { return .dismiss }
        if velocity > 900, distance > 20 { return .dismiss }
        return .cancel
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

    private func titleRow(_ track: Track, scale s: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 12) {
            titleAndArtist(track, titleFont: .title3.weight(.semibold), artistFont: .subheadline, spacing: 4)
            Spacer(minLength: 8)
            moreMenu
        }
        .padding(.bottom, 10 * s)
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
    private func compactHeader(_ track: Track, pageHeight: CGFloat) -> some View {
        HStack(spacing: 12) {
            ArtworkView(data: track.artworkData, size: 48, radius: 6)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.19)) { artworkMode = .cover }
                }
            titleAndArtist(track, titleFont: .subheadline.weight(.semibold), artistFont: .caption, spacing: 2)
            Spacer(minLength: 8)
            moreMenu
        }
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        // 歌词页也能从顶栏下滑收起播放页
        .gesture(dismissGesture(pageHeight: pageHeight))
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
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.bottom, 4)
    }

    private func showLyrics() {
        withAnimation(.easeInOut(duration: 0.19)) { artworkMode = .lyrics }
    }

    private func interruptionHint(_ message: String, scale s: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "pause.circle.fill")
            Text(message)
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.white.opacity(0.14), in: Capsule())
        .padding(.bottom, 10 * s)
    }

    // MARK: - 进度与音质

    private func progressSection(_ track: Track, scale s: CGFloat) -> some View {
        VStack(spacing: 8 * s) {
            SwellSlider(
                value: Binding(get: { player.progress }, set: { player.seek(to: $0) }),
                range: 0...max(1, track.duration),
                tapStep: min(3, max(0.5, track.duration * 0.01))
            )
            HStack {
                Text(timeText(player.progress))
                Spacer(minLength: 6)
                // 音质档位徽标：扩大点击范围，点击弹出详情
                Button { showingQuality = true } label: {
                    QualityBadgeView(tier: track.qualityTier)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 6)
                Text("-" + timeText(max(0, track.duration - player.progress)))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.bottom, 14 * s)
    }

    // MARK: - 传输控制

    private func transportControls(scale s: CGFloat) -> some View {
        HStack(spacing: 54 * s) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30 * s))
                    .foregroundStyle(.white)
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 40 * s, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 72 * s, height: 72 * s)
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30 * s))
                    .foregroundStyle(.white)
            }
        }
        .padding(.bottom, 18 * s)
    }

    private func volumeRow(scale s: CGFloat) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.75))
            SwellSlider(
                value: Binding(get: { Double(player.volume) }, set: { player.volume = Float($0) }),
                range: 0...1,
                tapStep: 0.05
            )
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.bottom, 22 * s)
    }

    // MARK: - 底部图标

    private func bottomRow(scale s: CGFloat) -> some View {
        HStack {
            if settings.showLyricsButton {
                Button { toggleLyrics() } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(artworkMode == .lyrics ? 1 : 0.88))
                        .frame(width: 44 * s, height: 44 * s)
                        .contentShape(Rectangle())
                }
            }
            Spacer()
            // 系统音频输出 / 投屏设备选择器
            RoutePicker()
                .frame(width: 26 * s, height: 26 * s)
                .opacity(0.9)
            Spacer()
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 44 * s, height: 44 * s)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 28)
    }

    private func toggleLyrics() {
        withAnimation(.easeInOut(duration: 0.19)) {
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

    /// 手动上下翻时显示全部歌词；松开 5 秒后回到当前播放行
    @State private var showingAll = false
    @State private var wheelOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0
    @State private var dragStartY: CGFloat = 0
    @State private var returnTask: Task<Void, Never>?

    /// 每一行在"滚轮"上的高度
    private let rowHeight: CGFloat = 62

    private var lines: [LyricLine] { track.lyrics }
    private var currentIndex: Int? { LyricsParser.index(at: player.progress, in: lines) }

    /// 正常播放时只显示当前行与前后两行
    private var visibleRange: Range<Int> {
        if showingAll || lines.isEmpty { return 0..<lines.count }
        guard let current = currentIndex else { return 0..<lines.count }
        return max(0, current - 2)..<min(lines.count, current + 3)
    }

    var body: some View {
        Group {
            if lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.xmark").font(.title2).foregroundStyle(.white.opacity(0.45))
                    Text("这首歌还没有歌词").font(.subheadline).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let centerY = geo.size.height / 2
                    let current = currentIndex ?? 0

                    ZStack(alignment: .topLeading) {
                        // 高亮窗口固定在中央，歌词像贴在滚轮上一样从窗口中穿过
                        ForEach(Array(visibleRange), id: \.self) { index in
                            let y = centerY
                                + CGFloat(index - current) * rowHeight
                                - rowHeight / 2
                                - wheelOffset

                            lyricRow(lines[index], index: index)
                                .frame(width: geo.size.width - 8, height: rowHeight, alignment: .leading)
                                .offset(y: y)
                                // 窗口外的歌词灰度显示
                                .opacity(opacity(for: index, y: y, centerY: centerY))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if let time = lines[index].time { player.seek(to: time) }
                                }
                                .animation(.easeInOut(duration: 0.30), value: current)
                                .animation(.easeInOut(duration: 0.30), value: wheelOffset)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 18)
                            .onChanged { g in
                                if !showingAll {
                                    showingAll = true
                                    dragStartOffset = wheelOffset
                                    dragStartY = g.startLocation.y
                                }
                                returnTask?.cancel()
                                // 手指移动多少，歌词就跟着走多少（相对位移）
                                wheelOffset = dragStartOffset - (g.location.y - dragStartY)
                            }
                            .onEnded { _ in
                                scheduleReturn()
                            }
                    )
                    .onChange(of: current) { _, _ in
                        guard !showingAll else { return }
                        withAnimation(.easeInOut(duration: 0.30)) { wheelOffset = 0 }
                    }
                }
            }
        }
        .onDisappear { returnTask?.cancel() }
    }

    /// 窗口内高亮，窗口外灰度（手动翻看时更明显）
    private func opacity(for index: Int, y: CGFloat, centerY: CGFloat) -> Double {
        let distance = abs(y + rowHeight / 2 - centerY) / rowHeight
        if !showingAll { return 1 }
        if distance < 0.6 { return 1 }
        if distance < 1.6 { return 0.5 }
        return 0.28
    }

    private func scheduleReturn() {
        returnTask?.cancel()
        returnTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.30)) {
                showingAll = false
                wheelOffset = 0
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
            if let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(isCurrent ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(color(for: index).opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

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

/// 音质详情弹窗：点击弹窗外部任意位置关闭
private struct QualityDetailOverlay: View {
    let track: Track
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: track.qualityTier.symbol)
                        .font(.title3)
                    Text(track.qualityTier.title)
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                detailRow("编码格式", track.codec ?? "未知")
                detailRow("采样率", sampleRateText)
                detailRow("时长", track.durationText)
                detailRow("文件格式", (track.url.pathExtension as NSString).uppercased)

                Text(qualityNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(22)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 1)
            }
            .padding(.horizontal, 36)
            .onTapGesture {} // 吞掉弹窗内的点击，避免穿透到背景关闭
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
        .font(.subheadline)
    }

    private var sampleRateText: String {
        guard let rate = track.sampleRate, rate > 0 else { return "未知" }
        return String(format: "%.1f kHz", rate / 1000)
    }

    private var qualityNote: String {
        switch track.qualityTier {
        case .aac: return "标准压缩音频，兼容性与体积均衡。"
        case .lossless: return "无损压缩，保留完整音频细节。"
        case .hiResLossless: return "高解析度无损，采样率高于 48 kHz。"
        case .dolbyAtmos: return "杜比全景声，支持空间音频。"
        }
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
            withAnimation(.easeInOut(duration: 0.38)) {
                lift = playing ? 0 : 1
            }
        }
        .onChange(of: trackId) { _, _ in
            // 切歌：唱臂抬起再落回
            guard player.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.26)) { lift = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                // 期间若已暂停，则保持抬起，不要落回唱片
                guard player.isPlaying else { return }
                withAnimation(.easeInOut(duration: 0.30)) { lift = 0 }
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
