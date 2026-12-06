import Foundation

enum OTPNotificationFilterMode: String, Codable, CaseIterable, Equatable {
    case all = "all"
    case messagesAndMail = "messagesAndMail"
    case customBlacklist = "customBlacklist"

    var displayName: String {
        switch self {
        case .all:
            return "全部通知"
        case .messagesAndMail:
            return "仅信息与邮件"
        case .customBlacklist:
            return "排除指定应用"
        }
    }
}

struct SyncConfig: Codable, Equatable {
    // WebDAV 连接配置
    var webDavURL: String = ""
    var username: String = ""
    var password: String = ""
    var allowInsecureSSL: Bool = false

    // 同步行为配置（对齐原版 SyncClipboard SyncConfig.cs）
    var syncEnabled: Bool = true
    var autoPull: Bool = true
    var autoPush: Bool = true
    var syncText: Bool = true
    var syncImage: Bool = true
    var syncSingleFile: Bool = true
    var syncMultiFile: Bool = true
    var maxFileSizeMB: Int = AppConstants.defaultMaxFileSizeMB
    var retryTimes: Int = 3
    var timeoutSeconds: Int = 100
    var pollIntervalSeconds: Double = 2.5

    // 顶部弹窗配置（对齐原版 NotifyOnDownloaded & NotificationDurationSeconds）
    var notifyOnFileDownloaded: Bool = true
    var notificationDurationSeconds: Int = 6

    // 历史记录配置（对齐原版 HistoryConfig.cs，MaxItemCount 限制最大 100）
    var enableHistory: Bool = true
    var maxHistoryCount: Int = AppConstants.maxAllowedHistoryCount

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

    // 全局通知验证码自动识别与上传配置
    var autoUploadOTP: Bool = false
    var otpWriteLocalPasteboard: Bool = true
    var otpShowTopBanner: Bool = true
    var otpExcludePickupCodes: Bool = true
    var otpFilterMode: OTPNotificationFilterMode = .all
    var otpExcludedBundleIDs: String = ""
    var otpCustomRegex: String = ""
    var otpCustomRegexOverrideBuiltin: Bool = false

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
        syncSingleFile = try c.decodeIfPresent(Bool.self, forKey: .syncSingleFile) ?? defaults.syncSingleFile
        syncMultiFile = try c.decodeIfPresent(Bool.self, forKey: .syncMultiFile) ?? defaults.syncMultiFile

        let rawMaxSizeMB = try c.decodeIfPresent(Int.self, forKey: .maxFileSizeMB) ?? defaults.maxFileSizeMB
        maxFileSizeMB = max(1, min(200, rawMaxSizeMB))

        let rawRetry = try c.decodeIfPresent(Int.self, forKey: .retryTimes) ?? defaults.retryTimes
        retryTimes = max(0, min(5, rawRetry))

        let rawTimeout = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        timeoutSeconds = max(15, min(300, rawTimeout))

        pollIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .pollIntervalSeconds) ?? defaults.pollIntervalSeconds

        notifyOnFileDownloaded = try c.decodeIfPresent(Bool.self, forKey: .notifyOnFileDownloaded) ?? defaults.notifyOnFileDownloaded
        let rawDuration = try c.decodeIfPresent(Int.self, forKey: .notificationDurationSeconds) ?? defaults.notificationDurationSeconds
        notificationDurationSeconds = max(0, min(30, rawDuration))

        enableHistory = try c.decodeIfPresent(Bool.self, forKey: .enableHistory) ?? defaults.enableHistory
        let rawMaxHistory = try c.decodeIfPresent(Int.self, forKey: .maxHistoryCount) ?? defaults.maxHistoryCount
        maxHistoryCount = max(1, min(AppConstants.maxAllowedHistoryCount, rawMaxHistory))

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

        autoUploadOTP = try c.decodeIfPresent(Bool.self, forKey: .autoUploadOTP) ?? defaults.autoUploadOTP
        otpWriteLocalPasteboard = try c.decodeIfPresent(Bool.self, forKey: .otpWriteLocalPasteboard) ?? defaults.otpWriteLocalPasteboard
        otpShowTopBanner = try c.decodeIfPresent(Bool.self, forKey: .otpShowTopBanner) ?? defaults.otpShowTopBanner
        otpExcludePickupCodes = try c.decodeIfPresent(Bool.self, forKey: .otpExcludePickupCodes) ?? defaults.otpExcludePickupCodes
        otpFilterMode = try c.decodeIfPresent(OTPNotificationFilterMode.self, forKey: .otpFilterMode) ?? defaults.otpFilterMode
        otpExcludedBundleIDs = try c.decodeIfPresent(String.self, forKey: .otpExcludedBundleIDs) ?? defaults.otpExcludedBundleIDs
        otpCustomRegex = try c.decodeIfPresent(String.self, forKey: .otpCustomRegex) ?? defaults.otpCustomRegex
        otpCustomRegexOverrideBuiltin = try c.decodeIfPresent(Bool.self, forKey: .otpCustomRegexOverrideBuiltin) ?? defaults.otpCustomRegexOverrideBuiltin
    }

    var clampedMaxHistoryCount: Int {
        max(1, min(AppConstants.maxAllowedHistoryCount, maxHistoryCount))
    }

    var maxFileSizeBytes: Int64 {
        Int64(max(1, min(200, maxFileSizeMB))) * 1024 * 1024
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
        var sanitized = self
        sanitized.maxHistoryCount = clampedMaxHistoryCount
        sanitized.maxFileSizeMB = max(1, min(200, sanitized.maxFileSizeMB))
        sanitized.retryTimes = max(0, min(5, sanitized.retryTimes))
        sanitized.timeoutSeconds = max(15, min(300, sanitized.timeoutSeconds))
        sanitized.notificationDurationSeconds = max(0, min(30, sanitized.notificationDurationSeconds))

        let url = SharedContainer.configFileURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(sanitized) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
