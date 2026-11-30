import CarPlay
import UIKit

/// CarPlay 音频应用场景：提供资料库列表与搜索，并把播放请求交给主播放器。
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPSearchTemplateDelegate {
    private var interfaceController: CPInterfaceController?

    private var environment: AppEnvironment { AppEnvironment.shared }
    private var library: LibraryStore { environment.library }
    private var player: CrossfadePlayer { environment.player }

    // MARK: - 场景生命周期

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.prepareLibrary()
            try? await interfaceController.setRootTemplate(self.makeTabBarTemplate(), animated: false)
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = nil
    }

    @MainActor
    private func prepareLibrary() async {
        await library.loadIfNeeded()
        player.queue = library.tracks
    }

    // MARK: - 模板

    private func makeTabBarTemplate() -> CPTemplate {
        let tabBar = CPTabBarTemplate(templates: [makeLibraryTemplate(), makeSearchTemplate()])
        tabBar.tabTitle = "Musicer"
        return tabBar
    }

    /// 资料库：最近添加 + 全部歌曲
    private func makeLibraryTemplate() -> CPListTemplate {
        let tracks = library.tracks
        let recent = Array(tracks.prefix(10))
        let sections: [CPListSection] = [
            CPListSection(items: recent.map { makeItem(for: $0) }, header: "最近添加", sectionIndexTitle: nil),
            CPListSection(items: tracks.map { makeItem(for: $0) }, header: "歌曲", sectionIndexTitle: nil)
        ]
        let template = CPListTemplate(title: "资料库", sections: sections)
        template.tabTitle = "资料库"
        template.tabImage = UIImage(systemName: "music.note.list")
        return template
    }

    /// 搜索：按歌名 / 歌手匹配
    private func makeSearchTemplate() -> CPSearchTemplate {
        let template = CPSearchTemplate()
        template.delegate = self
        template.tabTitle = "搜索"
        template.tabImage = UIImage(systemName: "magnifyingglass")
        return template
    }

    private func makeItem(for track: Track) -> CPListItem {
        let item = CPListItem(text: track.title, detailText: track.artist)
        item.handler = { [weak self] _, completion in
            guard let self else {
                completion()
                return
            }
            Task { @MainActor in
                self.player.queue = self.library.tracks
                self.player.play(track)
                completion()
            }
        }
        return item
    }

    // MARK: - CPSearchTemplateDelegate

    func searchTemplate(
        _ searchTemplate: CPSearchTemplate,
        updatedSearchText searchText: String,
        completionHandler: @escaping ([CPListItem]) -> Void
    ) {
        let results = library.tracks
            .filter {
                searchText.isEmpty
                    || $0.title.localizedCaseInsensitiveContains(searchText)
                    || $0.artist.localizedCaseInsensitiveContains(searchText)
            }
            .map { makeItem(for: $0) }
        completionHandler(results)
    }

    func searchTemplate(
        _ searchTemplate: CPSearchTemplate,
        selectedResult item: CPListItem,
        completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}
