import AppKit

/// Dock 图标跟随系统明暗模式切换。
///
/// macOS app 图标支持暗黑模式的正确做法：图标文件本身只有一张（亮色稿进 bundle、
/// 供 Finder/启动台使用），运行时监听外观变化、切换 `NSApp.applicationIconImage`：
/// - 亮色模式 → Resources/AppIcon.icns（i 稿：冰白底玻璃蓝母题）
/// - 暗色模式 → Resources/AppIconDark.icns（k 稿：深 navy 底高对比母题，母题与亮色版一致）
///
/// 触发时机：启动时 + 系统明暗切换（AppleInterfaceThemeChangedNotification）
/// + 应用回到前台（didBecomeActive，覆盖后台期间外观变化）。
enum AppIconAppearanceSwitcher {
    static func install() {
        apply()
        let center = NotificationCenter.default
        center.addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { _ in apply() }
        center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { _ in apply() }
    }

    /// 按当前 effectiveAppearance 切换 Dock 图标
    static func apply() {
        guard let app = NSApp else { return }
        let match = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let resource = match == .darkAqua ? "AppIconDark" : "AppIcon"
        guard let url = Bundle.main.url(forResource: resource, withExtension: "icns"),
              let image = NSImage(contentsOf: url) else { return }
        app.applicationIconImage = image
    }
}
