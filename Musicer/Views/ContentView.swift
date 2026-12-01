import SwiftUI
import AVFoundation
import UIKit

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var tab = 0
    /// 键盘是否遮挡底部（贴着屏幕底部的键盘）：迷你播放器需要吸附到键盘顶部
    @State private var keyboardVisible = false
    /// 键盘动画时长，让迷你播放器的位移与键盘同步
    @State private var keyboardDuration: Double = 0.25

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack { LibraryView() }
                    // 每个页面单独应用一次强调色，避免 Form / NavigationStack 内拿到系统默认色
                    .tint(settings.accentColor(for: player.currentTrack))
                    // 标签始终用 Label，隐藏文字由 TabBarTextStyle 处理，
                    // 保证冷启动与运行时切换的图标位置完全一致
                    .tabItem { Label("资料库", systemImage: "music.note.list") }
                    .tag(0)
                NavigationStack { SearchView() }
                    .tint(settings.accentColor(for: player.currentTrack))
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(1)
                SettingsView()
                    .tint(settings.accentColor(for: player.currentTrack))
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(2)
            }

            // 迷你播放器浮在标签栏之上；键盘弹出时改为吸附在键盘顶部，避免中间留出空隙
            if player.currentTrack != nil && !player.expanded {
                MiniPlayer()
                    .frame(height: 62)
                    .padding(.bottom, keyboardVisible ? 0 : 49)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .animation(.easeOut(duration: keyboardDuration), value: keyboardVisible)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 用同级覆盖层而不是 fullScreenCover，确保渐变背景完整铺满屏幕
            if player.expanded {
                NowPlayingView()
                    .ignoresSafeArea()
                    .zIndex(1)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.26), value: player.expanded)
        .animation(.easeInOut(duration: 0.26), value: tab)
        .tint(settings.accentColor(for: player.currentTrack))
        .environment(\.musicerAccent, settings.accentColor(for: player.currentTrack))
        .preferredColorScheme(settings.appearance.colorScheme)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            MainActor.assumeIsolated {
                keyboardVisible = Self.keyboardIsDocked(note)
            }
            keyboardDuration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onAppear {
            // 标签栏「只显示图标」：等系统标签栏创建完成后应用一次
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                TabBarTextStyle.apply(iconsOnly: settings.tabBarIconsOnly)
            }
            Task { @MainActor in
                #if DEBUG
                if let tabValue = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_TAB"], let value = Int(tabValue) {
                    tab = value
                }
                #endif
                await library.loadIfNeeded()
                player.queue = library.tracks
                #if DEBUG
                if let first = library.tracks.first {
                    if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_PLAY"] == "1" {
                        player.play(first)
                    }
                    if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_AUTO"] == "1" {
                        player.play(first)
                        withAnimation { player.expanded = true }
                    }
                }
                // 指定播放某首示例歌曲（按标题关键字匹配）
                if let keyword = ProcessInfo.processInfo.environment["MUSICER_SAMPLE_PICK"],
                   let picked = library.tracks.first(where: { $0.title.contains(keyword) }) {
                    player.play(picked)
                    withAnimation { player.expanded = true }
                }
                // 模拟一次系统音频打断，用于验证「被打断后显示暂停」
                if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_INTERRUPT"] == "1" {
                    NotificationCenter.default.post(
                        name: AVAudioSession.interruptionNotification,
                        object: nil,
                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
                    )
                }
                // 暂停后再恢复（验证唱片旋转不跳变）
                if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_RESUME"] == "1" {
                    Task { @MainActor in
                        for _ in 0..<150 {
                            if player.isPlaying { break }
                            try? await Task.sleep(nanoseconds: 100_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        player.pause()
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        player.resume()
                    }
                }
                // 以「暂停」状态启动（验证唱臂抬起）
                if ProcessInfo.processInfo.environment["MUSICER_SAMPLE_PAUSED"] == "1" {
                    Task { @MainActor in
                        // 等真正开始播放后再暂停，避免与起播流程竞争
                        for _ in 0..<150 {
                            if player.isPlaying { break }
                            try? await Task.sleep(nanoseconds: 100_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        player.pause()
                    }
                }
                #endif
            }
        }
        .onChange(of: library.tracks) { _, tracks in
            player.queue = tracks
        }
        .onChange(of: settings.tabBarIconsOnly) { _, iconsOnly in
            // 只刷新标签栏文字，当前页面与导航栈保持原样
            TabBarTextStyle.apply(iconsOnly: iconsOnly)
        }
        .onChange(of: tab) { _, _ in
            // 切换 tab 后系统可能重写标题，再应用一次
            TabBarTextStyle.apply(iconsOnly: settings.tabBarIconsOnly)
        }
    }

    /// 判断键盘是否贴在屏幕底部：只有底部键盘会遮挡标签栏，迷你播放器需要跟着吸附上去；
    /// iPad 浮动键盘不会改变安全区，此时维持原来的标签栏偏移。
    @MainActor
    private static func keyboardIsDocked(_ note: Notification) -> Bool {
        guard let value = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return true }
        let frame = value.cgRectValue
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return true }
        return frame.maxY >= scene.screen.bounds.maxY - 2
    }
}
