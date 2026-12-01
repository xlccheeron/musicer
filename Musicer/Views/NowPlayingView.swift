import SwiftUI

/// 参考 Apple Music 播放页：上方封面（方形或唱片）+ 歌词铺满主区域 + 底部控制区。
struct NowPlayingView: View {
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var artworkMode: ArtworkMode = .cover
    @State private var showQueue = false
    @State private var page: MusicPage?
    /// 拖动状态只驱动最外层 transform；它不进入播放器的全局状态，也不触发布局动画。
    @GestureState private var interactiveDismissOffset: CGFloat = 0
    /// 手指离开后使用这一偏移继续惯性滑动或弹簧回弹。
    @State private var settledDismissOffset: CGFloat?
    /// 收起流程进行中：用于区分「这次收起是否仍然有效」，
    /// 避免用浮点值比较来判断而误把收起拦下
    @State private var isDismissing = false
    @State private var settleTask: Task<Void, Never>?
    /// 音质详情弹窗
    @State private var showingQuality = false

    private enum ArtworkMode {
        case cover, lyrics
    }

    private var track: Track? { player.currentTrack }

    private var palette: ArtworkPalette.Palette? {
        ArtworkPalette.palette(from: track?.artworkData, cacheKey: track?.id)
    }

    private var tintColor: Color {
        if let palette { return Color(uiColor: palette.vivid) }
        return settings.accentColor(for: track)
    }

    private var dismissOffset: CGFloat {
        settledDismissOffset ?? interactiveDismissOffset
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
                        PlaybackProgressSection(
                            track: track,
                            scale: s,
                            progress: player.progressState,
                            showingQuality: $showingQuality
                        )
                        transportControls(scale: s)
                        volumeRow(scale: s)
                        bottomRow(scale: s)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 52 * s)   // 让横条落在状态栏下方的紫色区域
                    .padding(.bottom, 8 * s)
                } else {
                    emptyState
                }
            }
            // 抽屉式整体跟手下移：位移作用在最外层，只做变换，
            // 避免每一帧都让整棵子树重新布局（这是滑动掉帧的主要来源）。
            .offset(y: dismissOffset)

            // 音质详情弹窗不受页面位移影响
            if showingQuality, let track {
                QualityDetailOverlay(track: track) { showingQuality = false }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            #if DEBUG
            if let drag = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_DRAG"], let value = Double(drag) {
                settledDismissOffset = value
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
        .onDisappear { settleTask?.cancel() }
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
            if let image = ArtworkCache.shared.image(for: track?.artworkData, key: track?.id) {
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

    /// 顶部横条 / 封面 / 歌词顶栏下滑。
    /// `.updating` 直接将 UIKit 手势采样的位移写入 `@GestureState`，拖动阶段仅发生
    /// GPU transform：手指移动多少，页面就移动多少。
    private func dismissGesture(pageHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .updating($interactiveDismissOffset) { value, state, transaction in
                transaction.animation = nil
                state = max(0, value.translation.height)
            }
            .onChanged { _ in
                // 新手势可以随时打断回弹，立即重新贴住手指。
                guard settledDismissOffset != nil else { return }
                settleTask?.cancel()
                // 打断进行中的收起：这一次的收尾不再生效
                isDismissing = false
                var transaction = Transaction()
                transaction.animation = nil
                withTransaction(transaction) { settledDismissOffset = nil }
            }
            .onEnded { value in
                let distance = max(0, value.translation.height)
                let projectedDistance = max(distance, value.predictedEndTranslation.height)
                switch Self.dismissDecision(
                    distance: distance,
                    projectedDistance: projectedDistance,
                    velocity: value.velocity.height,
                    pageHeight: pageHeight
                ) {
                case .dismiss:
                    continueDismissal(
                        from: distance,
                        velocity: max(0, value.velocity.height),
                        pageHeight: pageHeight
                    )
                case .cancel:
                    returnToRest(from: distance, velocity: min(0, value.velocity.height))
                }
            }
    }

    /// 下滑收起的判定结果
    enum DismissDecision {
        case dismiss
        case cancel
    }

    /// 判定使用系统预测的减速终点：短而快的下甩能自然完成，慢短拖则弹回。
    static func dismissDecision(
        distance: CGFloat,
        projectedDistance: CGFloat,
        velocity: CGFloat,
        pageHeight: CGFloat
    ) -> DismissDecision {
        let threshold = min(max(pageHeight * 0.14, 70), 140)
        if projectedDistance > threshold { return .dismiss }
        if velocity > 900, distance > 16 { return .dismiss }
        return .cancel
    }

    /// 手势结束时先无动画地接住最终位置；下一帧才开始惯性动画，避免
    /// `@GestureState` 自动归零产生一帧回跳。
    private func beginSettling(from offset: CGFloat) {
        settleTask?.cancel()
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) { settledDismissOffset = offset }
    }

    private func continueDismissal(from offset: CGFloat, velocity: CGFloat, pageHeight: CGFloat) {
        beginSettling(from: offset)
        let destination = pageHeight + 96
        let remaining = max(1, destination - offset)
        let duration = min(0.34, max(0.16, remaining / max(900, velocity)))
        isDismissing = true
        settleTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            // 用动画完成回调，而不是「sleep 猜时长」：动画自然播完再收起播放页，
            // 否则视图会在动画播到一半时被移除，动画被打断，
            // SwiftUI 的动画采样器会抛出「Invalid sample」告警。
            withAnimation(.easeOut(duration: duration), completionCriteria: .logicallyComplete) {
                settledDismissOffset = destination
            } completion: {
                finishDismissal()
            }
            // 兜底：动画回调在被打断时可能不触发，超时后同样收起，
            // 否则播放页会停在屏幕外、迷你播放器也不会出现。
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.25) * 1_000_000_000))
            finishDismissal()
        }
    }

    /// 收起流程收尾：收起播放页、恢复迷你播放器。
    /// 用状态标记判断「是否仍是这一次收起」——不能拿浮点值和目标值比较，
    /// 动画插值的最终结果不保证与目标严格相等，否则会误判并把收起拦下，
    /// 结果就是播放页停在屏幕外、迷你播放器也不出现。
    private func finishDismissal() {
        guard isDismissing else { return }
        isDismissing = false
        player.expanded = false
    }

    private func returnToRest(from offset: CGFloat, velocity: CGFloat) {
        beginSettling(from: offset)
        let initialVelocity = min(8, max(-8, velocity / max(1, offset)))
        settleTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            // 同样等动画自己结束再把偏移归零，避免中途打断弹簧动画
            withAnimation(
                .interpolatingSpring(
                    mass: 0.82,
                    stiffness: 330,
                    damping: 34,
                    initialVelocity: initialVelocity
                ),
                completionCriteria: .logicallyComplete
            ) {
                settledDismissOffset = 0
            } completion: {
                guard !Task.isCancelled else { return }
                settledDismissOffset = nil
            }
        }
    }

    // MARK: - 封面区域（方形 / 唱片）

    @ViewBuilder
    private func artworkArea(track: Track, size: CGFloat) -> some View {
        switch settings.playerStyle {
        case .square:
            ArtworkView(data: track.artworkData, size: size, radius: 16, cacheKey: track.id)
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
            ArtworkView(data: track.artworkData, size: 48, radius: 6, cacheKey: track.id)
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
        LyricsView(track: track, lines: LyricsCache.shared.lines(for: track))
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

}

/// 只有这个小子树监听播放进度；资料库、搜索、背景和导航不再每 0.2 秒重建。
private struct PlaybackProgressSection: View {
    let track: Track
    let scale: CGFloat
    @ObservedObject var progress: PlaybackProgress
    @Binding var showingQuality: Bool
    @EnvironmentObject private var player: CrossfadePlayer

    var body: some View {
        let seconds = min(max(0, progress.seconds), max(0, track.duration))
        VStack(spacing: 8 * scale) {
            SwellSlider(
                value: Binding(get: { progress.seconds }, set: { player.seek(to: $0) }),
                range: 0...max(1, track.duration),
                tapStep: min(3, max(0.5, track.duration * 0.01))
            )
            HStack {
                Text(timeText(seconds))
                Spacer(minLength: 6)
                Button { showingQuality = true } label: {
                    QualityBadgeView(tier: track.qualityTier)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 6)
                Text("-" + timeText(max(0, track.duration - seconds)))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.bottom, 14 * scale)
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}


/// 铺满主区域的歌词视图（参考 Apple Music）
@MainActor
private final class LyricsCache {
    static let shared = LyricsCache()
    private var values: [String: [LyricLine]] = [:]

    func lines(for track: Track) -> [LyricLine] {
        if let cached = values[track.id] { return cached }
        let parsed = LyricsParser.parse(track.lyricsText)
        values[track.id] = parsed
        return parsed
    }
}

private struct LyricsView: View {
    let track: Track
    let lines: [LyricLine]
    @EnvironmentObject private var player: CrossfadePlayer

    /// 手动上下翻时显示全部歌词；松开 5 秒后回到当前播放行
    @State private var showingAll = false
    @State private var wheelOffset: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0
    @State private var dragStartY: CGFloat = 0
    @State private var returnTask: Task<Void, Never>?

    /// 每一行在"滚轮"上的高度
    private let rowHeight: CGFloat = 62

    var body: some View {
        Group {
            if lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.xmark").font(.title2).foregroundStyle(.white.opacity(0.45))
                    Text("这首歌还没有歌词").font(.subheadline).foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 只在实际播放时按屏幕刷新率更新；暂停后不保留空转的 120Hz 时间线。
                TimelineView(.animation(minimumInterval: nil, paused: !player.isPlaying)) { _ in
                    let progress = player.liveProgress
                    let current = LyricsParser.index(at: progress, in: lines) ?? 0
                    let range = visibleRange(around: current)
                    // 在下一句到来前平滑推进行高；跨过下一句时偏移恰好归零，避免跳变。
                    let automaticOffset = showingAll ? 0 : automaticOffset(at: progress, current: current)
                    GeometryReader { geo in
                        let centerY = geo.size.height / 2

                        ZStack(alignment: .topLeading) {
                            // 高亮窗口固定在中央，歌词像贴在滚轮上一样从窗口中穿过。
                            ForEach(Array(range), id: \.self) { index in
                                let y = centerY
                                    + CGFloat(index - current) * rowHeight
                                    - rowHeight / 2
                                    - automaticOffset
                                    - wheelOffset

                                lyricRow(lines[index], index: index, current: current, progress: progress)
                                    .frame(width: geo.size.width - 8, height: rowHeight, alignment: .leading)
                                    .offset(y: y)
                                    .opacity(opacity(for: index, y: y, centerY: centerY))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if let time = lines[index].time { player.seek(to: time) }
                                    }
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
                                    // 手指移动多少，歌词就跟着走多少（相对位移）。
                                    wheelOffset = dragStartOffset - (g.location.y - dragStartY)
                                }
                                .onEnded { _ in
                                    scheduleReturn()
                                }
                        )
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

    private func visibleRange(around current: Int) -> Range<Int> {
        if showingAll || lines.isEmpty { return 0..<lines.count }
        return max(0, current - 2)..<min(lines.count, current + 3)
    }

    /// 只在本行将结束前的一小段时间移动到下一行，避免整行歌词突然换位。
    private func automaticOffset(at progress: TimeInterval, current: Int) -> CGFloat {
        guard current >= 0,
              current + 1 < lines.count,
              let nextTime = lines[current + 1].time else { return 0 }
        let previousTime = lines[current].time ?? progress
        let lineDuration = max(0.35, nextTime - previousTime)
        let transitionDuration = min(0.55, max(0.22, lineDuration * 0.22))
        let transitionStart = nextTime - transitionDuration
        let fraction = min(1, max(0, (progress - transitionStart) / transitionDuration))
        // smoothstep: 开头与结尾速度为零，视觉上比线性位移更接近原生歌词滚动。
        let eased = fraction * fraction * (3 - 2 * fraction)
        return rowHeight * eased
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
    private func lyricRow(_ line: LyricLine, index: Int, current: Int, progress: TimeInterval) -> some View {
        let isCurrent = current == index
        VStack(alignment: .leading, spacing: 4) {
            if line.isWordTimed {
                wordText(line, isCurrent: isCurrent, progress: progress)
            } else {
                Text(line.text)
                    .font(isCurrent ? .title2.weight(.bold) : .title3.weight(.semibold))
                    .foregroundStyle(color(for: index, current: current))
            }
            if let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(isCurrent ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(color(for: index, current: current).opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wordText(_ line: LyricLine, isCurrent: Bool, progress: TimeInterval) -> some View {
        let activeIndex = isCurrent ? LyricsParser.activeWordIndex(at: progress, in: line) : nil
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

    private func color(for index: Int, current: Int) -> Color {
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
        // minimumInterval 传 nil：跟随屏幕刷新率自动适配——
        // 60Hz 设备按 60 帧更新，ProMotion 设备（iPhone 13 Pro 及以后 / iPad Pro）按 120 帧更新；
        // 暂停时 paused 让时间线完全停摆，系统得以把刷新率降到低频（ProMotion 最低 1Hz）。
        ZStack {
            TimelineView(.animation(minimumInterval: nil, paused: !player.isPlaying || !spinning)) { timeline in
                let date = timeline.date
                let angle = (player.spinElapsed / period * 360).truncatingRemainder(dividingBy: 360)

                ZStack {
                    // 只有真实需要更新的两层放在高刷时间线中。
                    ArtworkView(data: track.artworkData, size: size, radius: size / 2, cacheKey: track.id)
                        .rotationEffect(.degrees(angle))
                        // 角度由 TimelineView 逐帧给出，不需要隐式插值
                        .animation(nil, value: angle)
                    rotatingHighlight(angle: angle)
                }
                .onChange(of: date) { _, new in
                    player.advanceSpin(at: new)
                }
            }
            staticDecorations
        }
        .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
    }

    private var staticDecorations: some View {
        ZStack {
            ForEach(0..<7, id: \.self) { index in
                Circle()
                    .stroke(.black.opacity(0.10), lineWidth: 1)
                    .padding(size * 0.055 * CGFloat(index + 1))
            }
            Circle().stroke(
                AngularGradient(
                    gradient: Gradient(colors: [.clear, .clear, .black.opacity(0.25), .clear]),
                    center: .center
                ),
                lineWidth: size * 0.08
            )
            .blur(radius: 6)
        }
        .allowsHitTesting(false)
    }

    private func rotatingHighlight(angle: Double) -> some View {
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
            .animation(nil, value: angle)
            .allowsHitTesting(false)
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
    /// 切歌时「抬起 → 落回」的两段动画任务：切歌会取消上一个任务，
    /// 避免两个延迟回调交错执行、反复重启同一段旋转动画
    /// （那会让 SwiftUI 的动画采样时间倒退，抛出 Invalid sample 告警）。
    @State private var liftTask: Task<Void, Never>?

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
            // 注意：这里不能加 `.animation(nil, value: lift)`——
            // 该修饰符的优先级高于 withAnimation，会把唱臂的显式动画一起禁掉，
            // 表现为「切歌时唱臂硬切」。lift 的变化本来就总是由 withAnimation 驱动。
            .rotationEffect(.degrees(parkAngle * lift), anchor: UnitPoint(x: pivot.x / disc, y: pivot.y / disc))
        }
        .onAppear { lift = player.isPlaying ? 0 : 1 }
        .onChange(of: player.isPlaying) { _, playing in
            // 播放 → 落针；暂停 → 抬起
            liftTask?.cancel()
            withAnimation(.easeInOut(duration: 0.38)) {
                lift = playing ? 0 : 1
            }
        }
        // 切歌：唱臂抬起再落回。
        // 直接订阅播放器的 @Published 曲目变化（比视图参数更可靠），并手动取消上一个任务，
        // 避免连续切歌时两个延迟回调交错、把同一段旋转动画反复重启。
        .onChange(of: player.currentTrack?.id) { _, newId in
            liftTask?.cancel()
            // 抬起必须同步写在 onChange 闭包内：只有处在 SwiftUI 的更新事务中，
            // withAnimation 才会产生插值；放进 Task 异步执行会脱离事务，
            // 动画退化成瞬间跳变（表现为「唱臂硬切」）。
            withAnimation(.easeInOut(duration: 0.26)) { lift = 1 }
            liftTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled else { return }
                // 期间若已暂停，则保持抬起，不要落回唱片
                guard player.isPlaying else { return }
                withAnimation(.easeInOut(duration: 0.30)) { lift = 0 }
            }
        }
        .onDisappear { liftTask?.cancel() }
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
                            radius: kind.usesRoundArtwork ? 70 : 12,
                            cacheKey: tracks.first?.id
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
                                // TrackRow 已负责播放；这里只关闭详情页，避免一次点按触发两次播放切换。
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
                        ArtworkView(data: track.artworkData, size: 36, radius: 5, cacheKey: track.id)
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
