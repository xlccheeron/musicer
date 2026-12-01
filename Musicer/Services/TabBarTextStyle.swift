import UIKit

/// 让底部标签栏「只显示图标」。
///
/// 之所以走 UIKit：SwiftUI 的 `TabView` 不会在运行时重新求值 `tabItem` 的内容
/// （标签在初始化时就被缓存），而给 TabView 加 `.id(...)` 强制重建又会让每个 tab
/// 的导航栈被重置——用户只是切换一次标签栏样式，页面不该跟着跳回根页。
/// 因此这里直接操作 `UITabBar`：清空标题并把标题文字设为透明，
/// 只影响标签栏本身，当前页面与导航栈保持原样。
@MainActor
enum TabBarTextStyle {
    /// 与 ContentView 中三个 tab 的顺序一致，用于恢复文字
    private static let titles = ["资料库", "搜索", "设置"]

    static func apply(iconsOnly: Bool) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                for tabBar in tabBars(in: window) {
                    update(tabBar: tabBar, iconsOnly: iconsOnly)
                }
            }
        }
    }

    /// 找到窗口里的标签栏：SwiftUI 可能把 UITabBarController 放在根控制器里，
    /// 也可能直接以 UITabBar 作为子视图，两种情况都覆盖到。
    private static func tabBars(in window: UIWindow) -> [UITabBar] {
        var result: [UITabBar] = []
        if let controller = window.rootViewController as? UITabBarController {
            result.append(controller.tabBar)
        }
        result.append(contentsOf: findTabBars(in: window))
        // 去重
        var seen = Set<ObjectIdentifier>()
        return result.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    private static func findTabBars(in view: UIView) -> [UITabBar] {
        var result: [UITabBar] = []
        if let tabBar = view as? UITabBar {
            result.append(tabBar)
        }
        for subview in view.subviews {
            result.append(contentsOf: findTabBars(in: subview))
        }
        return result
    }

    private static func update(tabBar: UITabBar, iconsOnly: Bool) {
        // 标题置空：文字彻底不参与布局
        if let items = tabBar.items {
            for (index, item) in items.enumerated() {
                item.title = iconsOnly ? nil : (titles.indices.contains(index) ? titles[index] : nil)
            }
        }

        // 双保险：即使系统把标题写回来，文字也是透明的
        let appearance = tabBar.standardAppearance
        let clear: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor.clear]
        let normal = iconsOnly ? clear : [:]
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = normal
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = normal
        appearance.inlineLayoutAppearance.normal.titleTextAttributes = normal
        appearance.inlineLayoutAppearance.selected.titleTextAttributes = normal
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        tabBar.setNeedsLayout()
    }
}
