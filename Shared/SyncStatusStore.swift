import Foundation

enum PendingCommandAction: String, Codable {
    case syncNow = "syncNow"
    case pullNow = "pullNow"
    case pushNow = "pushNow"
    case wakeOnly = "wakeOnly"
}

struct PendingCommand: Codable {
    var id: String = UUID().uuidString
    var action: PendingCommandAction
    var createdAt: TimeInterval = Date().timeIntervalSince1970
}

struct SyncLogEntry: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var timestamp: TimeInterval = Date().timeIntervalSince1970
    var direction: String // "↑ 上传" | "↓ 下载" | "• 系统" | "! 错误"
    var summary: String
    var detail: String?
}

struct RuntimeStatusSnapshot: Codable, Equatable {
    var pid: Int32 = 0
    var lastHeartbeat: TimeInterval = 0
    var startedAt: TimeInterval = 0
    var isSyncActive: Bool = false
    var connectionState: String = "未配置" // "运行中" | "同步中" | "未配置" | "连接异常" | "已暂停"
    var lastSyncTime: TimeInterval?
    var lastSyncDirection: String?
    var lastContentSummary: String = "暂无同步记录"
    var lastProfileHash: String = ""
    var lastErrorMessage: String?
    var totalPulledCount: Int = 0
    var totalPushedCount: Int = 0
    var recentLogs: [SyncLogEntry] = []

    var isProcessAliveEstimate: Bool {
        guard lastHeartbeat > 0 else { return false }
        let delta = Date().timeIntervalSince1970 - lastHeartbeat
        return delta >= -5 && delta <= AppConstants.heartbeatStaleInterval
    }

    static func load() -> RuntimeStatusSnapshot {
        let url = SharedContainer.statusFileURL
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(RuntimeStatusSnapshot.self, from: data) else {
            return RuntimeStatusSnapshot()
        }
        return snapshot
    }

    func save() {
        let url = SharedContainer.statusFileURL
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

enum CommandQueueStore {
    static func enqueue(_ action: PendingCommandAction) {
        let cmd = PendingCommand(action: action)
        if let data = try? JSONEncoder().encode(cmd) {
            try? data.write(to: SharedContainer.commandFileURL, options: .atomic)
        }
    }

    static func consume() -> PendingCommand? {
        let url = SharedContainer.commandFileURL
        guard let data = try? Data(contentsOf: url),
              let cmd = try? JSONDecoder().decode(PendingCommand.self, from: data) else {
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        // 丢弃超过 60 秒的陈旧指令
        if Date().timeIntervalSince1970 - cmd.createdAt > 60 {
            return nil
        }
        return cmd
    }
}
