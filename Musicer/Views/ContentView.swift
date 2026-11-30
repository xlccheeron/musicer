import SwiftUI
import AVFoundation

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: CrossfadePlayer
    @EnvironmentObject private var settings: SettingsStore
    @State private var tab = 0

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack { LibraryView() }
                    .tabItem { Label("资料库", systemImage: "music.note.list") }
                    .tag(0)
                NavigationStack { SearchView() }
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(1)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(2)
            }

            // 迷你播放器浮在标签栏之上
            if player.currentTrack != nil && !player.expanded {
                MiniPlayer()
                    .frame(height: 62)
                    .padding(.bottom, 49)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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
        .animation(.easeInOut(duration: 0.35), value: player.expanded)
        .tint(settings.accentColor(for: player.currentTrack))
        .preferredColorScheme(settings.appearance.colorScheme)
        .onAppear {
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
    }
}
