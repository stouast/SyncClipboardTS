import Foundation

enum AppConstants {
    static let appBundleID = "com.troll.syncclipboard"
    static let widgetBundleID = "com.troll.syncclipboard.widget"
    static let appGroupID = "group.com.troll.syncclipboard"
    static let widgetKind = "SyncClipboardStatusWidget"

    // Darwin 跨进程通知名称
    static let pasteboardChangedDarwinNotification = "com.apple.pasteboard.notify.changed"
    static let commandDarwinNotification = "com.troll.syncclipboard.command"
    static let configChangedDarwinNotification = "com.troll.syncclipboard.configChanged"
    static let statusChangedDarwinNotification = "com.troll.syncclipboard.statusChanged"

    // SyncClipboard 协议常量（对齐 Jeric-X/SyncClipboard v3.3+）
    static let inlineTextThreshold = 10240
    static let remoteMetadataFileName = "SyncClipboard.json"
    static let remoteFileFolder = "file"
    static let maxAllowedHistoryCount = 100
    static let defaultMaxFileSizeMB = 20

    // 心跳超时判定（秒）：小组件检测到超过该时间无心跳则触发后台静默唤醒
    static let heartbeatStaleInterval: TimeInterval = 20.0
}

enum SharedContainer {
    /// 获取主程序与小组件共享的 App Group 目录。
    /// 针对 TrollStore 下主程序脱沙盒（no-sandbox）可能导致标准 API 返回 nil 的边界情况，
    /// 自动扫描 /var/mobile/Containers/Shared/AppGroup 匹配元数据 plist 进行兜底。
    static func directoryURL() -> URL {
        let fm = FileManager.default
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID) {
            try? fm.createDirectory(at: groupURL, withIntermediateDirectories: true)
            return groupURL
        }

        let sharedRoot = URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup", isDirectory: true)
        if let dirs = try? fm.contentsOfDirectory(at: sharedRoot, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let metaURL = dir.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
                if let dict = NSDictionary(contentsOf: metaURL),
                   let id = dict["MCMMetadataIdentifier"] as? String,
                   id == AppConstants.appGroupID {
                    return dir
                }
            }
        }

        let fallback = URL(fileURLWithPath: "/var/mobile/Library/Preferences/SyncClipboardTS", isDirectory: true)
        if (try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)) != nil {
            return fallback
        }

        let doc = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return doc
    }

    static var configFileURL: URL {
        directoryURL().appendingPathComponent("config.json")
    }

    static var statusFileURL: URL {
        directoryURL().appendingPathComponent("status.json")
    }

    static var commandFileURL: URL {
        directoryURL().appendingPathComponent("pending_command.json")
    }

    static var tempTransferDirURL: URL {
        let url = directoryURL().appendingPathComponent("transfer_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var historyDirURL: URL {
        let url = directoryURL().appendingPathComponent("history", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var historyIndexFileURL: URL {
        historyDirURL.appendingPathComponent("index.json")
    }

    static var historyItemsDirURL: URL {
        let url = historyDirURL.appendingPathComponent("items", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var receivedTempDirURL: URL {
        let url = directoryURL().appendingPathComponent("received_temp", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
