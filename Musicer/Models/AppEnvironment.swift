/// 全局共享的应用环境：让界面与快捷指令共用同一份
/// 资料库 / 设置 / 播放器实例（App Intents 在 App 界面之外运行）。
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let settings: SettingsStore
    let library: LibraryStore
    let player: CrossfadePlayer

    private init() {
        let settings = SettingsStore()
        self.settings = settings
        let library = LibraryStore()
        self.library = library
        self.player = CrossfadePlayer(settings: settings)
    }
}
