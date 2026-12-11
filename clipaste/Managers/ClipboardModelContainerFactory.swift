import Foundation
import SwiftData

struct ClipboardRuntime {
    let container: ModelContainer
    let storage: StorageManager
}

final class ClipboardModelContainerFactory: @unchecked Sendable {
    static let shared = ClipboardModelContainerFactory()
    /// 仅保留本地库。配置名保留下来用于区分容器来源（诊断/日志）。
    static let localStoreConfigurationName = "ClipboardLocalStore"
    private static let legacyCloudStoreConfigurationName = "ClipboardCloudStore"

    private init() {}

    func makeRuntime() throws -> ClipboardRuntime {
        let container = try makeContainer()
        let storage = StorageManager(modelContainer: container)
        return ClipboardRuntime(container: container, storage: storage)
    }

    func makeContainer() throws -> ModelContainer {
        let schema = Schema([ClipboardRecord.self, ClipboardGroupModel.self])
        let configuration = ModelConfiguration(
            Self.localStoreConfigurationName,
            schema: schema,
            url: Self.localStoreURL,
            cloudKitDatabase: .none
        )

        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// 打开历史 iCloud 同步库（配置名沿用旧值，避免与旧库元数据不一致）。
    /// 同步功能已移除，此方法只用于把旧库数据一次性导出合并到本地库。
    func makeLegacyCloudContainer() throws -> ModelContainer {
        let schema = Schema([ClipboardRecord.self, ClipboardGroupModel.self])
        let configuration = ModelConfiguration(
            Self.legacyCloudStoreConfigurationName,
            schema: schema,
            url: Self.legacyCloudStoreURL,
            cloudKitDatabase: .none
        )

        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static var applicationSupportDirectory: URL {
        let fileManager = FileManager.default
        let baseDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "clipaste"
        let directory = baseDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true)

        if fileManager.fileExists(atPath: directory.path) == false {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        return directory
    }

    private static var storesDirectory: URL {
        let directory = applicationSupportDirectory.appendingPathComponent("Stores", isDirectory: true)

        if FileManager.default.fileExists(atPath: directory.path) == false {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        return directory
    }

    static var localStoreURL: URL {
        storesDirectory.appendingPathComponent("clipboard-local.store", isDirectory: false)
    }

    /// 历史 iCloud 同步库路径。同步功能已移除，仅用于一次性把旧数据合并回本地库。
    static var legacyCloudStoreURL: URL {
        storesDirectory.appendingPathComponent("clipboard-cloud.store", isDirectory: false)
    }
}
