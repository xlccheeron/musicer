import Foundation
import AVFoundation
import MediaPlayer

/// 高频播放进度与播放器的结构状态分离。
///
/// 资料库、搜索、导航等页面只关心曲目与播放状态；若把进度直接发布在
/// `CrossfadePlayer` 上，每 0.2 秒都会让整棵界面树失效。这个独立对象只由
/// 进度条、歌词等局部视图观察。
@MainActor
final class PlaybackProgress: ObservableObject {
    @Published fileprivate(set) var seconds: Double = 0
}

@MainActor
final class CrossfadePlayer: ObservableObject {
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    /// 仅供进度相关子视图订阅，避免把 5Hz 更新扩散到整个 App。
    let progressState = PlaybackProgress()
    var progress: Double {
        get { progressState.seconds }
        set { progressState.seconds = newValue.isFinite ? max(0, newValue) : 0 }
    }
    @Published var volume: Float = 1 {
        didSet {
            guard fadeTimer == nil else { return }
            active.player.volume = volume
        }
    }
    /// 唱片旋转累计时长（秒），15 秒一圈；由播放页逐帧推进。
    /// 刻意不用 @Published：它每帧都在变，若发布出去会让所有观察播放器的视图
    /// 每帧重新求值，与下滑手势的每帧刷新叠加后出现掉帧。播放页用 TimelineView
    /// 自己按帧重绘角度，这里只作为数据来源。
    private(set) var spinElapsed: TimeInterval = 0

    /// 实时播放位置（秒）：供歌词滚轮在本地按帧刷新。
    /// 同样刻意不发布——`progress` 每 0.2 秒更新一次，直接用它会让歌词一跳一跳；
    /// 这里按需实时读取，只影响读取它的那个视图。
    var liveProgress: TimeInterval {
        let seconds = active.player.currentTime().seconds
        guard seconds.isFinite else { return progress }
        return max(0, seconds)
    }
    /// 旋转计时基准
    private var spinLastTick: Date?

    /// 推进唱片旋转（播放页每帧调用一次）
    func advanceSpin(at date: Date) {
        defer { spinLastTick = date }
        guard isPlaying, let last = spinLastTick, date >= last else { return }
        spinElapsed += date.timeIntervalSince(last)
    }

    @Published var shuffle = false
    @Published var repeatMode: RepeatMode = .all
    /// 播放倍速（Siri / 锁屏可调）
    @Published var playbackRate: Double = 1 {
        didSet {
            let rate = Float(playbackRate)
            decks.forEach { deck in
                deck.player.defaultRate = rate
                if deck.player.rate != 0 { deck.player.rate = rate }
            }
            updateNowPlaying()
        }
    }
    @Published var expanded = false
    /// 音频被系统打断或设备断开时的提示
    @Published private(set) var interruptionMessage: String?
    @Published var queue: [Track] = [] {
        didSet {
            updateNowPlaying()
            // 队列变化会影响「下一首」是否可用
            updateRemoteCommandAvailability()
        }
    }

    private final class Deck: @unchecked Sendable {
        let player = AVPlayer()
        var track: Track?
        private(set) var item: AVPlayerItem?
        func load(_ track: Track) {
            let newItem = AVPlayerItem(url: track.url)
            player.replaceCurrentItem(with: newItem)
            item = newItem
            self.track = track
        }
        func clear() {
            player.pause()
            player.replaceCurrentItem(with: nil)
            item = nil
            track = nil
        }
    }

    private let decks = [Deck(), Deck()]
    private var activeIndex = 0
    private var active: Deck { decks[activeIndex] }
    private let eqProcessor = EQTapProcessor(bands: EQBand.defaults)

    private var fadeTimer: Timer?
    private var fadeToken = UUID()
    private var timeTokens: [Any] = []
    private var endToken: NSObjectProtocol?
    private var interruptionToken: NSObjectProtocol?
    private var routeToken: NSObjectProtocol?
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
        configureAudioSession()
        installObservers()
        installRemoteCommands()
    }

    // MARK: - 播放控制

    func play(_ track: Track) {
        if track.id == currentTrack?.id {
            // 再次点按同一首歌时保持系统播放器语义：播放中才暂停，暂停则原位继续。
            if isPlaying { pause() } else { resume() }
            return
        }
        switchTo(track)
    }

    func playTrack(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if queue[index].id == currentTrack?.id {
            if isPlaying { pause() } else { resume() }
        } else {
            switchTo(queue[index])
        }
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        fadeToken = UUID()
        decks.forEach { $0.player.pause() }
        isPlaying = false
        spinLastTick = nil
        updateNowPlaying()
    }

    func resume() {
        guard let currentTrack else {
            if let first = queue.first { switchTo(first) }
            return
        }
        if active.track?.id != currentTrack.id {
            active.load(currentTrack)
            if let item = active.item { configureEqualizer(for: item) }
        }
        active.player.volume = volume
        active.player.play()
        isPlaying = true
        spinLastTick = Date()
        updateNowPlaying()
    }

    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        guard let index = queue.firstIndex(where: { $0.id == currentTrack?.id }) else {
            switchTo(queue[0])
            return
        }
        if auto && repeatMode == .one {
            seek(to: 0)
            active.player.play()
            isPlaying = true
            return
        }
        var nextIndex = index + 1
        if nextIndex >= queue.count {
            if repeatMode == .off && auto {
                pause()
                seek(to: 0)
                return
            }
            nextIndex = 0
        }
        let target = shuffle ? queue.randomElement() ?? queue[nextIndex] : queue[nextIndex]
        switchTo(target)
    }

    func previous() {
        if progress > 3 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        let index = queue.firstIndex(where: { $0.id == currentTrack?.id }) ?? 0
        let target = index > 0 ? queue[index - 1] : queue[queue.count - 1]
        switchTo(target)
    }

    func seek(to seconds: Double) {
        let duration = currentTrack?.duration ?? 0
        let clamped = min(max(0, seconds), duration)
        active.player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        progress = clamped
        updateNowPlaying()
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    // MARK: - 均衡器

    /// 均衡器参数变化后重新挂载到当前播放项
    func refreshEqualizer() {
        eqProcessor.update(bands: settings.eqBands)
        for deck in decks {
            guard let item = deck.item else { continue }
            configureEqualizer(for: item)
        }
    }

    private func configureEqualizer(for item: AVPlayerItem) {
        guard settings.eqEnabled else {
            item.audioMix = nil
            return
        }
        Task { @MainActor [weak self] in
            guard let self, self.settings.eqEnabled else { return }
            let tracks = (try? await item.asset.loadTracks(withMediaType: .audio)) ?? []
            guard let audioTrack = tracks.first,
                  let tap = self.eqProcessor.makeTap() else { return }
            let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
        }
    }

    // MARK: - 无缝切歌：两路播放器按设定秒数交叉淡入淡出

    private func switchTo(_ track: Track) {
        fadeTimer?.invalidate()
        fadeTimer = nil
        let token = UUID()
        fadeToken = token

        let outgoing = active
        let outgoingIndex = activeIndex
        let incoming = decks[1 - outgoingIndex]

        incoming.load(track)
        if let item = incoming.item { configureEqualizer(for: item) }
        currentTrack = track
        progress = 0
        activeIndex = 1 - outgoingIndex
        updateNowPlaying()
        // 切歌后同步「上一首 / 下一首」按钮的可用性
        updateRemoteCommandAvailability()

        let seconds = settings.crossfadeSeconds
        guard seconds > 0 else {
            outgoing.clear()
            incoming.player.volume = volume
            incoming.player.play()
            isPlaying = true
            updateNowPlaying()
            return
        }

        let fromVolume = outgoing.player.volume
        incoming.player.volume = 0
        incoming.player.play()
        isPlaying = true

        let started = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, self.fadeToken == token else {
                    timer.invalidate()
                    return
                }
                let ratio = min(1, Date().timeIntervalSince(started) / seconds)
                outgoing.player.volume = fromVolume * Float(1 - ratio)
                incoming.player.volume = self.volume * Float(ratio)
                if ratio >= 1 {
                    timer.invalidate()
                    self.fadeTimer = nil
                    outgoing.clear()
                    incoming.player.volume = self.volume
                    self.updateNowPlaying()
                }
            }
        }
        // 默认模式会在滚动、拖动时暂停，导致听感上的淡变停顿；common mode 保证音量曲线连续。
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    deinit {
        fadeTimer?.invalidate()
        for (deck, token) in zip(decks, timeTokens) {
            deck.player.removeTimeObserver(token)
        }
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        if let interruptionToken { NotificationCenter.default.removeObserver(interruptionToken) }
        if let routeToken { NotificationCenter.default.removeObserver(routeToken) }
    }

    // MARK: - 系统音频会话与锁屏控制

    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func installObservers() {
        for deck in decks {
            let token = deck.player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                Task { @MainActor in
                    guard let self, deck === self.active else { return }
                    self.progress = time.seconds
                    self.crossfadeBeforeEndIfNeeded(at: time.seconds)
                }
            }
            timeTokens.append(token)
        }
        endToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.active.player.currentItem else { return }
                self.next(auto: true)
            }
        }
        interruptionToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                switch type {
                case .began:
                    // 被电话、闹钟等系统音频打断：立即暂停并提示
                    self.pause()
                    self.interruptionMessage = "音频被其他应用打断，已暂停"
                case .ended:
                    self.interruptionMessage = nil
                @unknown default:
                    break
                }
            }
        }
        routeToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
                self.pause()
                self.interruptionMessage = "音频设备已断开，已暂停"
            }
        }
    }

    /// 真正的交叉淡化需要在当前曲结束前启动下一 Deck，而不是等到结束通知后才淡入。
    private func crossfadeBeforeEndIfNeeded(at time: TimeInterval) {
        guard isPlaying,
              settings.crossfadeSeconds > 0,
              repeatMode != .one,
              let currentTrack,
              currentTrack.duration.isFinite,
              currentTrack.duration > settings.crossfadeSeconds,
              hasAutomaticNextTrack else { return }
        let trigger = currentTrack.duration - settings.crossfadeSeconds
        guard time >= trigger else { return }
        next(auto: true)
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.hasNextTrack else { return }
                self.next()
            }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        // 必须显式启用：MPRemoteCommand 的 isEnabled 默认是 false，
        // 不启用的话锁屏与控制中心只显示 15 秒快进快退，⏮ / ⏭ 切歌按钮不会出现。
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }

        // 锁屏 / 控制中心的「快进 / 快退」按钮适配为系统切歌。
        // MPRemoteCommand 的 skipForward / skipBackward 默认语义是「快进 / 快退 N 秒」：
        // 只要 preferredIntervals 非空，系统就会把它们渲染成带数字的快进按钮，
        // 按下去也只是 seek ±15 秒，切歌按钮反而不出现。
        // 这里清空 preferredIntervals（系统不再渲染 15 秒快进），
        // 并把两个命令的处理器改成切歌，保证图标与行为一致。
        // 注意：iOS 没有公开的 skipForwardPreference 属性，无法直接声明「按切歌处理」，
        // 只能靠「清空间隔 + 处理器切歌」来对齐。
        center.skipForwardCommand.preferredIntervals = []
        center.skipBackwardCommand.preferredIntervals = []
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.hasNextTrack else { return }
                self.next()
            }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }

        // 倍速播放
        let rates: [NSNumber] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map { NSNumber(value: $0) }
        center.changePlaybackRateCommand.supportedPlaybackRates = rates
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.playbackRate = Double(event.playbackRate) }
            return .success
        }
    }

    /// 是否还有下一首（远程指令用）
    private var hasNextTrack: Bool {
        guard let currentTrack, !queue.isEmpty else { return false }
        // 手动「下一首」在列表末尾会回到第一首（循环），因此只要队列里不止一首就还有下一首；
        // 单曲循环时下一首就是当前这首。
        if queue.count > 1 { return true }
        return repeatMode == .one
    }

    /// 同步远端命令的可用性：没有下一首时把「下一首」按钮置灰
    private func updateRemoteCommandAvailability() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNextTrack
        center.previousTrackCommand.isEnabled = currentTrack != nil
        // skip 命令在系统里就是 ⏭ / ⏮ 的呈现载体，启用状态必须与上面保持一致，
        // 否则会出现「切歌按钮存在但按下无反应」的情况。
        center.skipForwardCommand.isEnabled = hasNextTrack
        center.skipBackwardCommand.isEnabled = currentTrack != nil
    }

    private var hasAutomaticNextTrack: Bool {
        guard let currentTrack, !queue.isEmpty else { return false }
        guard let index = queue.firstIndex(where: { $0.id == currentTrack.id }) else { return false }
        // 随机模式只决定候选曲，不能绕过「关闭循环时最后一首结束」的语义。
        return index < queue.count - 1 || repeatMode == .all
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyExternalContentIdentifier: track.id
        ]
        if let artwork = track.artwork {
            let image = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
            info[MPMediaItemPropertyArtwork] = image
        }
        // 告知系统当前曲目在队列中的位置：锁屏与控制中心据此呈现「正在播放」列表，
        // 也是 ⏮ / ⏭ 切歌按钮正常工作的前提之一。
        if let index = queue.firstIndex(where: { $0.id == track.id }) {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
