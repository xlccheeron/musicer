import SwiftUI

@main
struct MusicerApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var settings: SettingsStore
    @StateObject private var player: CrossfadePlayer

    init() {
        // 与 CarPlay、快捷指令共用同一实例
        let environment = AppEnvironment.shared
        _settings = StateObject(wrappedValue: environment.settings)
        _library = StateObject(wrappedValue: environment.library)
        _player = StateObject(wrappedValue: environment.player)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(player)
        }
    }
}
