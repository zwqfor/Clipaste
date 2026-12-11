import Combine
import Foundation
import SwiftData

@MainActor
final class ClipboardRuntimeStore: ObservableObject {
    static let shared = ClipboardRuntimeStore()

    @Published private(set) var container: ModelContainer

    private let defaults: UserDefaults
    private let containerFactory: ClipboardModelContainerFactory
    private let bootstrapper: ClipboardStoreBootstrapper
    private let currentRuntime: ClipboardRuntime
    private let runtimeGeneration: UUID
    private var maintenanceTask: Task<Void, Never>?

    private init(defaults: UserDefaults = .standard) {
        // 用局部变量取工厂：Swift 要求所有存储属性初始化完成前不得通过 self 访问成员。
        let factory = ClipboardModelContainerFactory.shared
        let runtime: ClipboardRuntime
        do {
            runtime = try factory.makeRuntime()
        } catch {
            fatalError("Failed to initialize clipboard runtime: \(error)")
        }

        self.defaults = defaults
        self.containerFactory = factory
        self.bootstrapper = ClipboardStoreBootstrapper()
        self.runtimeGeneration = UUID()
        self.currentRuntime = runtime
        self.container = runtime.container

        ClipboardStorageRegistry.update(storage: runtime.storage)
        removeLegacySyncPreferences()

        scheduleWarmCacheRefresh(using: runtime.storage, routeKey: rootIdentity)

        ClipboardMonitor.shared.startMonitoring()

        Task {
            await performInitialBootstrap()
        }
    }

    var storage: StorageManager {
        currentRuntime.storage
    }

    var rootIdentity: String {
        runtimeGeneration.uuidString
    }

    private func performInitialBootstrap() async {
        appendLog("开始执行启动期旧库导入检查")

        do {
            await mergeLegacyCloudStoreIfNeeded()
            try await bootstrapper.importLegacyStoreIfNeeded(into: currentRuntime.storage)
            let repairedCount = await currentRuntime.storage.repairImportedMigrationTimestampsIfNeeded()
            let repairedClassificationCount = await repairTextClassificationsIfNeeded(using: currentRuntime.storage)
            let repairedAppIconColorCount = await repairAppIconColorsIfNeeded(using: currentRuntime.storage)
            let repairedBinaryFlagCount = await repairBinaryPresenceFlagsIfNeeded(using: currentRuntime.storage)
            await MainActor.run {
                NotificationCenter.default.post(name: .clipboardDataDidChange, object: nil)
            }
            if repairedCount > 0 {
                appendLog("已修复 \(repairedCount) 条迁移记录的时间戳基准错误")
            }
            if repairedClassificationCount > 0 {
                appendLog("已修复 \(repairedClassificationCount) 条文本/代码分类记录")
            }
            if repairedAppIconColorCount > 0 {
                appendLog("已修复 \(repairedAppIconColorCount) 条 App 图标主色记录")
            }
            if repairedBinaryFlagCount > 0 {
                appendLog("已回填 \(repairedBinaryFlagCount) 条记录的二进制存在性标记")
            }
            scheduleWarmCacheRefresh(using: currentRuntime.storage, routeKey: rootIdentity)
            appendLog("启动期旧库导入检查完成")
        } catch {
            appendLog("启动期旧库导入失败：\(error.localizedDescription)")
        }

        scheduleMaintenance()
    }

    /// iCloud 同步已移除：把历史 `clipboard-cloud.store` 中的数据一次性合并进本地库，
    /// 避免曾经开启过同步的用户升级后看不到原有历史。
    /// 旧仓库文件保持不动，作为兜底备份。
    private func mergeLegacyCloudStoreIfNeeded() async {
        let currentVersion = 1
        guard defaults.integer(forKey: Keys.legacyCloudStoreMergeVersion) < currentVersion else {
            return
        }

        let legacyURL = ClipboardModelContainerFactory.legacyCloudStoreURL
        guard FileManager.default.fileExists(atPath: legacyURL.path) else {
            defaults.set(currentVersion, forKey: Keys.legacyCloudStoreMergeVersion)
            return
        }

        do {
            let legacyContainer = try containerFactory.makeLegacyCloudContainer()
            let legacyStorage = StorageManager(modelContainer: legacyContainer)
            let payload = await legacyStorage.exportStore()

            guard payload.records.isEmpty == false || payload.groups.isEmpty == false else {
                defaults.set(currentVersion, forKey: Keys.legacyCloudStoreMergeVersion)
                appendLog("检测到历史 iCloud 库但其中没有数据，已跳过合并")
                return
            }

            try await currentRuntime.storage.importStoreExport(payload)
            defaults.set(currentVersion, forKey: Keys.legacyCloudStoreMergeVersion)
            appendLog("已将历史 iCloud 库的 \(payload.records.count) 条记录、\(payload.groups.count) 个分组合并到本地库")
        } catch {
            // 不写版本键：下次启动重试，旧库文件仍然完整保留。
            appendLog("历史 iCloud 库合并失败，将在下次启动重试：\(error.localizedDescription)")
        }
    }

    private func removeLegacySyncPreferences() {
        defaults.removeObject(forKey: Keys.legacySyncEnabled)
        defaults.removeObject(forKey: Keys.legacyLastSyncDate)
    }

    private func scheduleMaintenance() {
        maintenanceTask?.cancel()

        let retentionRaw = defaults.string(forKey: "historyRetention") ?? HistoryRetention.oneMonth.rawValue
        guard let retention = HistoryRetention(rawValue: retentionRaw),
              let expirationDate = retention.expirationDate else {
            return
        }

        maintenanceTask = Task {
            // Avoid contending with startup hydration and visible panel work.
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard Task.isCancelled == false else { return }

            while ClipboardPanelManager.shared.isVisible {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard Task.isCancelled == false else { return }
            }

            StorageManager.shared.performAutoCleanup(before: expirationDate)
        }
    }

    private func scheduleWarmCacheRefresh(using storage: StorageManager, routeKey: String) {
        Task.detached(priority: .background) {
            let warmItems = await storage.fetchItemsPage(
                searchText: "",
                fetchLimit: ClipboardHistoryWarmCache.defaultLimit,
                offset: 0
            )
            await ClipboardHistoryWarmCache.shared.update(items: warmItems, routeKey: routeKey)
            await MainActor.run {
                NotificationCenter.default.post(
                    name: .clipboardWarmCacheDidChange,
                    object: nil,
                    userInfo: ["routeKey": routeKey]
                )
            }
        }
    }

    private func repairTextClassificationsIfNeeded(using storage: StorageManager) async -> Int {
        let currentVersion = ClipboardContentClassifier.repairVersion
        let storedVersion = defaults.integer(forKey: Keys.textClassificationRepairVersion)

        guard storedVersion < currentVersion else {
            return 0
        }

        let repairedCount = await storage.repairTextClassificationsIfNeeded()
        defaults.set(currentVersion, forKey: Keys.textClassificationRepairVersion)
        return repairedCount
    }

    private func repairAppIconColorsIfNeeded(using storage: StorageManager) async -> Int {
        let currentVersion = 1
        let storedVersion = defaults.integer(forKey: Keys.appIconColorRepairVersion)

        guard storedVersion < currentVersion else {
            return 0
        }

        let bundleIDs = await storage.fetchDistinctAppBundleIDsForColorRepair()
        guard bundleIDs.isEmpty == false else {
            defaults.set(currentVersion, forKey: Keys.appIconColorRepairVersion)
            return 0
        }

        var colorsByBundleID: [String: String] = [:]
        colorsByBundleID.reserveCapacity(bundleIDs.count)

        for bundleID in bundleIDs {
            guard let colorHex = AppIconManager.shared.dominantColorHex(for: bundleID) else {
                continue
            }

            colorsByBundleID[bundleID] = colorHex
        }

        let repairedCount = await storage.repairAppIconDominantColors(using: colorsByBundleID)
        defaults.set(currentVersion, forKey: Keys.appIconColorRepairVersion)
        return repairedCount
    }

    /// 一次性回填二进制存在性标记（hasImageData/hasPreviewImage/hasRTF），
    /// 使列表查询不再访问 externalStorage 属性。
    private func repairBinaryPresenceFlagsIfNeeded(using storage: StorageManager) async -> Int {
        let currentVersion = 1
        let storedVersion = defaults.integer(forKey: Keys.binaryPresenceFlagsRepairVersion)

        guard storedVersion < currentVersion else {
            return 0
        }

        // 仅在回填完整成功时写版本键；中途失败返回 nil，不写键，下次启动重试，
        // 避免剩余记录被永久跳过（标记停在 false，旧记录有图却不显示缩略图）。
        guard let repairedCount = await storage.repairBinaryPresenceFlagsIfNeeded() else {
            appendLog("二进制存在性标记回填未完成，将在下次启动重试")
            return 0
        }
        defaults.set(currentVersion, forKey: Keys.binaryPresenceFlagsRepairVersion)
        return repairedCount
    }

    private func appendLog(_ message: String) {
        print("ℹ️ [ClipboardRuntimeStore] \(message)")
    }
}

private final class ClipboardStorageBox: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var currentStorage: StorageManager?

    nonisolated func update(storage: StorageManager) {
        lock.lock()
        currentStorage = storage
        lock.unlock()
    }

    nonisolated func storage() -> StorageManager {
        lock.lock()
        defer { lock.unlock() }

        guard let currentStorage else {
            fatalError("Clipboard storage runtime has not been configured.")
        }

        return currentStorage
    }
}

enum ClipboardStorageRegistry {
    nonisolated private static let box = ClipboardStorageBox()

    nonisolated static func update(storage: StorageManager) {
        box.update(storage: storage)
    }

    nonisolated static func storage() -> StorageManager {
        box.storage()
    }
}

private extension ClipboardRuntimeStore {
    enum Keys {
        static let legacySyncEnabled = "enable_icloud_sync"
        static let legacyLastSyncDate = "last_sync_date"
        static let textClassificationRepairVersion = "clipboard_text_classification_repair_version"
        static let appIconColorRepairVersion = "clipboard_app_icon_color_repair_version"
        static let binaryPresenceFlagsRepairVersion = "clipboard_binary_presence_flags_repair_version"
        static let legacyCloudStoreMergeVersion = "clipboard_legacy_cloud_store_merge_version"
    }
}
