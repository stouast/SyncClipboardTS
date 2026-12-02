import Foundation

struct SyncConfig: Codable, Equatable {
    // WebDAV 连接配置
    var webDavURL: String = ""
    var username: String = ""
    var password: String = ""
    var allowInsecureSSL: Bool = false

    // 同步行为配置
    var syncEnabled: Bool = true
    var autoPull: Bool = true
    var autoPush: Bool = true
    var syncText: Bool = true
    var syncImage: Bool = true
    var pollIntervalSeconds: Double = 2.5

    /// 是否将超过 10240 字的长文本直接内联在 SyncClipboard.json 中而不拆分为 .txt 附件。
    /// 注：无论开关与否，type 始终为 "Text"，电脑端 SyncClipboard 均会还原为纯文本而非文件。
    var inlineLongText: Bool = true

    /// 辅助静音音频保活（主保活已由 FBSystemShellInitialize 承担，此项作为极端场景可选双保险）
    var enableSilentAudioBackup: Bool = false

    // 左下角全局存活呼吸绿点配置
    var indicatorEnabled: Bool = true
    var indicatorFollowOrientation: Bool = true
    var indicatorOffsetX: Double = 18.0
    var indicatorOffsetY: Double = 18.0
    var indicatorSize: Double = 8.0
    var indicatorMaxOpacity: Double = 0.85
    var indicatorHideWhenLocked: Bool = true

    var normalizedBaseURL: String {
        var trimmed = webDavURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    var isConfigured: Bool {
        guard let url = URL(string: normalizedBaseURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return false
        }
        return true
    }

    static func load() -> SyncConfig {
        let url = SharedContainer.configFileURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(SyncConfig.self, from: data) else {
            return SyncConfig()
        }
        return decoded
    }

    func save() {
        let url = SharedContainer.configFileURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
