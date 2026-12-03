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

    /// 推送新剪贴板前自动清理远端 /file/ 目录中的历史附件（对齐原版 DeletePreviousFilesOnPush）
    var deletePreviousFilesOnPush: Bool = true

    /// 精细逐个删除远端 /file/ 下文件（对齐原版 PreciseDelete；关闭时直接删除并重建 /file 目录）
    var preciseDelete: Bool = false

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

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SyncConfig()
        webDavURL = try c.decodeIfPresent(String.self, forKey: .webDavURL) ?? defaults.webDavURL
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? defaults.username
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? defaults.password
        allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? defaults.allowInsecureSSL

        syncEnabled = try c.decodeIfPresent(Bool.self, forKey: .syncEnabled) ?? defaults.syncEnabled
        autoPull = try c.decodeIfPresent(Bool.self, forKey: .autoPull) ?? defaults.autoPull
        autoPush = try c.decodeIfPresent(Bool.self, forKey: .autoPush) ?? defaults.autoPush
        syncText = try c.decodeIfPresent(Bool.self, forKey: .syncText) ?? defaults.syncText
        syncImage = try c.decodeIfPresent(Bool.self, forKey: .syncImage) ?? defaults.syncImage
        pollIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .pollIntervalSeconds) ?? defaults.pollIntervalSeconds

        inlineLongText = try c.decodeIfPresent(Bool.self, forKey: .inlineLongText) ?? defaults.inlineLongText
        deletePreviousFilesOnPush = try c.decodeIfPresent(Bool.self, forKey: .deletePreviousFilesOnPush) ?? defaults.deletePreviousFilesOnPush
        preciseDelete = try c.decodeIfPresent(Bool.self, forKey: .preciseDelete) ?? defaults.preciseDelete
        enableSilentAudioBackup = try c.decodeIfPresent(Bool.self, forKey: .enableSilentAudioBackup) ?? defaults.enableSilentAudioBackup

        indicatorEnabled = try c.decodeIfPresent(Bool.self, forKey: .indicatorEnabled) ?? defaults.indicatorEnabled
        indicatorFollowOrientation = try c.decodeIfPresent(Bool.self, forKey: .indicatorFollowOrientation) ?? defaults.indicatorFollowOrientation
        indicatorOffsetX = try c.decodeIfPresent(Double.self, forKey: .indicatorOffsetX) ?? defaults.indicatorOffsetX
        indicatorOffsetY = try c.decodeIfPresent(Double.self, forKey: .indicatorOffsetY) ?? defaults.indicatorOffsetY
        indicatorSize = try c.decodeIfPresent(Double.self, forKey: .indicatorSize) ?? defaults.indicatorSize
        indicatorMaxOpacity = try c.decodeIfPresent(Double.self, forKey: .indicatorMaxOpacity) ?? defaults.indicatorMaxOpacity
        indicatorHideWhenLocked = try c.decodeIfPresent(Bool.self, forKey: .indicatorHideWhenLocked) ?? defaults.indicatorHideWhenLocked
    }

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
