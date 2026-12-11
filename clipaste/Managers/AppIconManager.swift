import AppKit

final class AppIconManager {
    static let shared = AppIconManager()

    private let cache = NSCache<NSString, NSImage>()
    // ⚡️ 主色计算结果按 bundleID 缓存：同一 App 反复复制时不再重复解码图标 + 像素分析
    private let dominantColorCache = NSCache<NSString, NSString>()

    private init() {}

    func getIcon(for bundleIdentifier: String) -> NSImage? {
        guard !bundleIdentifier.isEmpty else { return nil }

        if let cachedImage = cache.object(forKey: bundleIdentifier as NSString) {
            return cachedImage
        }

        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: bundleIdentifier as NSString)
        return icon
    }

    /// 线程安全（NSCache），可在后台采集任务中调用。
    func dominantColorHex(for bundleIdentifier: String) -> String? {
        guard !bundleIdentifier.isEmpty else { return nil }

        let key = bundleIdentifier as NSString
        if let cached = dominantColorCache.object(forKey: key) {
            return cached as String
        }

        guard let icon = getIcon(for: bundleIdentifier),
              let hex = icon.dominantColorHex() else {
            return nil
        }

        dominantColorCache.setObject(hex as NSString, forKey: key)
        return hex
    }
}

/// ⚡️ 文件图标缓存：NSWorkspace.icon(forFile:) 走 LaunchServices，
/// 此前在列表行 body 内每次渲染同步调用；按路径缓存后渲染期零开销。
enum FileIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(forFile path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}
