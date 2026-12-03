import Foundation
import UIKit
import WidgetKit
import Combine

enum LivePullOutcome: String, Equatable {
    case updated = "已同步"
    case unchanged = "无变化"
    case empty = "远端为空"
    case skipped = "已跳过"
    case error = "拉取报错"
}

struct LivePullRecord: Identifiable, Equatable {
    let id: UUID = UUID()
    let sequence: Int
    let timestamp: TimeInterval
    let isManual: Bool
    let outcome: LivePullOutcome
    let contentSummary: String
    let detail: String?
    let errorMessage: String?
}

@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published var config: SyncConfig
    @Published private(set) var status: RuntimeStatusSnapshot
    @Published private(set) var isTestingConnection: Bool = false
    @Published private(set) var isPullingNow: Bool = false
    @Published private(set) var latestPullRecord: LivePullRecord?
    @Published private(set) var livePullHistory: [LivePullRecord] = []

    private var webDavClient: WebDavClient
    private var pollTask: Task<Void, Never>?
    private var heartbeatTimer: Timer?
    private var isSyncingNow: Bool = false
    private var pullSequenceCounter: Int = 0

    /// 记录最近已同步的 Profile 身份键（"{TYPE}-{HASH}"），严格避免多端乒乓死循环
    private var lastSyncedIdentityKey: String = ""

    private var commandNotifyToken: Int32 = -1
    private var configNotifyToken: Int32 = -1

    private init() {
        let loadedConfig = SyncConfig.load()
        self.config = loadedConfig
        self.webDavClient = WebDavClient(config: loadedConfig)

        var initialStatus = RuntimeStatusSnapshot.load()
        initialStatus.pid = getpid()
        initialStatus.startedAt = Date().timeIntervalSince1970
        initialStatus.lastHeartbeat = Date().timeIntervalSince1970
        self.status = initialStatus
    }

    func start() {
        applyRuntimeSettings()
        registerDarwinListeners()
        startHeartbeatTimer()
        startPasteboardObserver()
        restartPollingLoop()

        // 处理可能由桌面小组件唤醒时投递的待执行指令
        Task {
            await processPendingCommandIfNeeded()
        }
    }

    func updateConfig(_ newConfig: SyncConfig) {
        let oldConfig = self.config
        self.config = newConfig
        newConfig.save()

        self.webDavClient = WebDavClient(config: newConfig)
        applyRuntimeSettings()

        if oldConfig.pollIntervalSeconds != newConfig.pollIntervalSeconds ||
           oldConfig.syncEnabled != newConfig.syncEnabled ||
           oldConfig.autoPull != newConfig.autoPull ||
           oldConfig.normalizedBaseURL != newConfig.normalizedBaseURL ||
           oldConfig.username != newConfig.username ||
           oldConfig.password != newConfig.password {
            restartPollingLoop()
        }
    }

    private func applyRuntimeSettings() {
        // 1. 同步左下角全局呼吸小绿点状态与位置
        SCTOverlayIndicator.shared().applyEnabled(
            config.indicatorEnabled,
            followOrientation: config.indicatorFollowOrientation,
            offsetX: CGFloat(config.indicatorOffsetX),
            offsetY: CGFloat(config.indicatorOffsetY),
            diameter: CGFloat(config.indicatorSize),
            maxOpacity: CGFloat(config.indicatorMaxOpacity),
            hideWhenLocked: config.indicatorHideWhenLocked
        )

        // 2. 同步可选静音音频辅助保活开关
        SCTKeepAliveRuntime.shared().setSilentAudioKeepAliveEnabled(config.enableSilentAudioBackup)

        // 3. 更新连接状态标签
        if !config.isConfigured {
            status.connectionState = "未配置"
            status.isSyncActive = false
            SCTOverlayIndicator.shared().setWarningState(false)
        } else if !config.syncEnabled {
            status.connectionState = "已暂停"
            status.isSyncActive = false
            SCTOverlayIndicator.shared().setWarningState(false)
        } else {
            status.connectionState = "运行中"
            status.isSyncActive = true
        }
        persistStatus(reloadWidget: true)
    }

    // MARK: - 心跳与跨进程指令监听

    private func startHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        status.pid = getpid()
        status.lastHeartbeat = Date().timeIntervalSince1970
        persistStatus(reloadWidget: true)

        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                self.status.pid = getpid()
                self.status.lastHeartbeat = Date().timeIntervalSince1970
                self.persistStatus(reloadWidget: false)
            }
        }
    }

    private func registerDarwinListeners() {
        if commandNotifyToken == -1 {
            commandNotifyToken = SCTKeepAliveRuntime.shared().registerDarwinNotification(
                AppConstants.commandDarwinNotification
            ) { [weak self] in
                Task { @MainActor in
                    await self?.processPendingCommandIfNeeded()
                }
            }
        }

        if configNotifyToken == -1 {
            configNotifyToken = SCTKeepAliveRuntime.shared().registerDarwinNotification(
                AppConstants.configChangedDarwinNotification
            ) { [weak self] in
                Task { @MainActor in
                    guard let self = self else { return }
                    let reloaded = SyncConfig.load()
                    if reloaded != self.config {
                        self.updateConfig(reloaded)
                    }
                }
            }
        }
    }

    func processPendingCommandIfNeeded() async {
        guard let cmd = CommandQueueStore.consume() else { return }
        switch cmd.action {
        case .syncNow:
            appendLog(direction: "• 系统", summary: "收到小组件指令：立即双向同步")
            await pullFromRemoteNow(manual: true)
        case .pullNow:
            appendLog(direction: "• 系统", summary: "收到小组件指令：立即拉取远端")
            await pullFromRemoteNow(manual: true)
        case .pushNow:
            appendLog(direction: "• 系统", summary: "收到小组件指令：立即上传本机剪贴板")
            await pushLocalClipboardNow(manual: true)
        case .wakeOnly:
            appendLog(direction: "• 系统", summary: "由主屏幕小组件静默唤醒成功")
            persistStatus(reloadWidget: true)
        }
    }

    // MARK: - 本地剪贴板静默监听 -> 自动上传 WebDAV

    private func startPasteboardObserver() {
        SCTPasteboardMonitor.shared().startMonitoring { [weak self] payload in
            Task { @MainActor in
                guard let self = self else { return }
                guard self.config.isConfigured, self.config.syncEnabled, self.config.autoPush else { return }
                await self.handleLocalClipboardChanged(payload, manual: false)
            }
        }
    }

    func pushLocalClipboardNow(manual: Bool = true) async {
        guard config.isConfigured else {
            status.lastErrorMessage = "请先配置 WebDAV 地址"
            persistStatus(reloadWidget: true)
            return
        }
        let payload = SCTPasteboardMonitor.shared().readCurrentPayload()
        await handleLocalClipboardChanged(payload, manual: manual)
    }

    private func handleLocalClipboardChanged(_ payload: SCTClipboardPayload, manual: Bool) async {
        switch payload.kind {
        case .text:
            guard config.syncText || manual else { return }
            guard let fullText = payload.text, !fullText.isEmpty else { return }
            await uploadTextProfile(fullText, force: manual)

        case .image:
            guard config.syncImage || manual else { return }
            guard let pngData = payload.pngData, !pngData.isEmpty else { return }
            await uploadImageProfile(pngData, force: manual)

        case .empty:
            if manual {
                appendLog(direction: "• 系统", summary: "当前本机剪贴板为空，无需上传")
            }
        @unknown default:
            break
        }
    }

    private func uploadTextProfile(_ fullText: String, force: Bool) async {
        let textHash = CryptoHelper.sha256UpperHex(fullText)
        let identity = "TEXT-\(textHash)"
        if !force && identity == lastSyncedIdentityKey {
            return
        }

        do {
            // 上传前先对比远端，若远端已是同一份数据则跳过重复上传（对齐 SyncClipboard UploadService）
            if !force, let remote = try? await webDavClient.getProfileDto(), remote.identityKey == identity {
                lastSyncedIdentityKey = identity
                return
            }

            try await cleanupPreviousRemoteFilesIfNeeded()

            let utf16Len = fullText.utf16.count
            let dto: ProfileDto

            if utf16Len > AppConstants.inlineTextThreshold && !config.inlineLongText {
                // 标准长文本附件模式（type 依然是 "Text"，电脑端会读取 .txt 还原为纯文本）
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let fileName = "Text_\(formatter.string(from: Date()))_\(textHash.prefix(6)).txt"
                let textData = Data(fullText.utf8)

                try await webDavClient.putTransferFile(fileName: fileName, data: textData)

                let preview = CryptoHelper.utf16SafePrefix(fullText, maxUTF16Units: AppConstants.inlineTextThreshold)
                dto = ProfileDto(
                    type: .text,
                    hash: textHash,
                    text: preview,
                    hasData: true,
                    dataName: fileName,
                    transferDataHash: textHash,
                    size: Int64(utf16Len),
                    syncedAt: ProfileDto.iso8601Now()
                )
            } else {
                // 纯文本内联模式（直传全文至 SyncClipboard.json，零额外附件文件）
                dto = ProfileDto(
                    type: .text,
                    hash: textHash,
                    text: fullText,
                    hasData: false,
                    dataName: nil,
                    transferDataHash: nil,
                    size: Int64(utf16Len),
                    syncedAt: ProfileDto.iso8601Now()
                )
            }

            try await webDavClient.putProfileDto(dto)
            lastSyncedIdentityKey = identity

            let snippet = Self.makeSummary(fromText: fullText)
            markSyncSuccess(direction: "↑ 上传", summary: snippet, hash: textHash, isUpload: true)
        } catch {
            markSyncError("上传文本失败：\(error.localizedDescription)")
        }
    }

    private func uploadImageProfile(_ pngData: Data, force: Bool) async {
        // 严格对齐 SyncClipboard ImageProfile / FileProfile 双哈希计算：
        // 1. TransferDataHash = UpperHex(SHA256(pngBytes))
        // 2. fileName = "Image_<TransferDataHash前32位>.png"
        // 3. Profile.Hash = UpperHex(SHA256(UTF8("\(fileName)|\(TransferDataHash)")))
        let contentHash = CryptoHelper.sha256UpperHex(pngData)
        let fileName = "Image_\(contentHash.prefix(32)).png"
        let profileHash = CryptoHelper.combineFileProfileHash(fileName: fileName, contentHashUpper: contentHash)
        let identity = "IMAGE-\(profileHash)"

        if !force && identity == lastSyncedIdentityKey {
            return
        }

        do {
            if !force, let remote = try? await webDavClient.getProfileDto(), remote.identityKey == identity {
                lastSyncedIdentityKey = identity
                return
            }

            try await cleanupPreviousRemoteFilesIfNeeded()

            try await webDavClient.putTransferFile(fileName: fileName, data: pngData)

            let dto = ProfileDto(
                type: .image,
                hash: profileHash,
                text: fileName,
                hasData: true,
                dataName: fileName,
                transferDataHash: contentHash,
                size: Int64(pngData.count),
                syncedAt: ProfileDto.iso8601Now()
            )
            try await webDavClient.putProfileDto(dto)
            lastSyncedIdentityKey = identity

            let sizeKB = String(format: "%.1f KB", Double(pngData.count) / 1024.0)
            markSyncSuccess(direction: "↑ 上传", summary: "[图片] \(fileName) (\(sizeKB))", hash: profileHash, isUpload: true)
        } catch {
            markSyncError("上传图片失败：\(error.localizedDescription)")
        }
    }

    private func cleanupPreviousRemoteFilesIfNeeded() async throws {
        guard config.deletePreviousFilesOnPush else { return }
        do {
            try await webDavClient.cleanupRemoteTransferFiles(precise: config.preciseDelete)
        } catch WebDavError.unauthorized {
            throw WebDavError.unauthorized
        } catch WebDavError.invalidURL {
            throw WebDavError.invalidURL
        } catch {
            appendLog(direction: "• 系统", summary: "清理远端旧附件已跳过：\(error.localizedDescription)")
        }
    }

    // MARK: - 定时轮询 WebDAV -> 哈希校验并静默写入本机剪贴板

    func restartPollingLoop() {
        pollTask?.cancel()
        pollTask = nil

        guard config.isConfigured, config.syncEnabled, config.autoPull else {
            return
        }

        let interval = max(0.5, config.pollIntervalSeconds)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pullFromRemoteNow(manual: false)
                let ns = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
            }
        }
    }

    func pullFromRemoteNow(manual: Bool = true) async {
        guard config.isConfigured else {
            let msg = "请先填写合法的 WebDAV 地址"
            recordLivePull(manual: manual, outcome: .error, summary: "配置未完成", detail: nil, errorMessage: msg)
            if manual {
                markSyncError(msg)
            }
            return
        }
        if isSyncingNow { return }
        isSyncingNow = true
        isPullingNow = true
        defer {
            isSyncingNow = false
            isPullingNow = false
        }

        do {
            let dto = try await webDavClient.getProfileDto()
            // 空剪贴板忽略
            if dto.type == .text && dto.text.isEmpty && !dto.hasData {
                recoverConnectionStateIfNeeded(reloadWidget: false)
                recordLivePull(
                    manual: manual,
                    outcome: .empty,
                    summary: "远端剪贴板为空",
                    detail: "SyncClipboard.json 无有效内容",
                    errorMessage: nil
                )
                return
            }

            let remoteIdentity = dto.identityKey
            if !manual && remoteIdentity == lastSyncedIdentityKey {
                recoverConnectionStateIfNeeded(reloadWidget: true)
                recordLivePull(
                    manual: manual,
                    outcome: .unchanged,
                    summary: Self.describeRemoteDto(dto),
                    detail: Self.hashShortDetail(dto.hash),
                    errorMessage: nil
                )
                return
            }

            // 检查是否已与当前本机剪贴板内容相同（避免应用首次启动时把已有内容重复刷写）
            if !manual && isAlreadyMatchingLocalPasteboard(dto) {
                lastSyncedIdentityKey = remoteIdentity
                recoverConnectionStateIfNeeded(reloadWidget: true)
                recordLivePull(
                    manual: manual,
                    outcome: .unchanged,
                    summary: Self.describeRemoteDto(dto),
                    detail: "与本机剪贴板一致 · \(Self.hashShortDetail(dto.hash))",
                    errorMessage: nil
                )
                return
            }

            if dto.type == .text {
                guard config.syncText || manual else {
                    recoverConnectionStateIfNeeded(reloadWidget: false)
                    recordLivePull(
                        manual: manual,
                        outcome: .skipped,
                        summary: Self.describeRemoteDto(dto),
                        detail: "已关闭文本自动同步",
                        errorMessage: nil
                    )
                    return
                }
                let applied = try await applyRemoteTextProfile(dto, remoteIdentity: remoteIdentity)
                recordLivePull(
                    manual: manual,
                    outcome: .updated,
                    summary: applied.summary,
                    detail: "已写入本机剪贴板 · SHA256 \(applied.hash.prefix(12))",
                    errorMessage: nil
                )
            } else if dto.effectiveIsImage {
                guard config.syncImage || manual else {
                    recoverConnectionStateIfNeeded(reloadWidget: false)
                    recordLivePull(
                        manual: manual,
                        outcome: .skipped,
                        summary: Self.describeRemoteDto(dto),
                        detail: "已关闭图片自动同步",
                        errorMessage: nil
                    )
                    return
                }
                let applied = try await applyRemoteImageProfile(dto, remoteIdentity: remoteIdentity)
                recordLivePull(
                    manual: manual,
                    outcome: .updated,
                    summary: applied.summary,
                    detail: "已写入本机剪贴板 · SHA256 \(applied.hash.prefix(12))",
                    errorMessage: nil
                )
            } else {
                // 非文本/图片类型（如 PC 端复制的压缩包或普通非图片文件），记录识别但不覆盖剪贴板
                lastSyncedIdentityKey = remoteIdentity
                recoverConnectionStateIfNeeded(reloadWidget: false)
                let skippedSummary = "远端为 \(dto.type.rawValue) 类型 (\(dto.text))"
                recordLivePull(
                    manual: manual,
                    outcome: .skipped,
                    summary: skippedSummary,
                    detail: "当前仅同步文本与图片",
                    errorMessage: nil
                )
                if manual {
                    appendLog(direction: "• 系统", summary: "远端当前为 \(dto.type.rawValue) 文件 (\(dto.text))，已跳过")
                }
            }
        } catch {
            let errText = error.localizedDescription
            recordLivePull(
                manual: manual,
                outcome: .error,
                summary: "拉取异常",
                detail: nil,
                errorMessage: errText
            )
            markSyncError("轮询拉取失败：\(errText)")
        }
    }

    @discardableResult
    private func applyRemoteTextProfile(_ dto: ProfileDto, remoteIdentity: String) async throws -> (summary: String, hash: String) {
        let finalText: String
        let verifiedHash: String

        if dto.hasData, let dataName = dto.dataName, !dataName.isEmpty {
            // 电脑端发来的 >10240 字长文本附件：下载 .txt 校验 SHA-256 后作为纯文本写入 iPad 剪贴板
            let fileData = try await webDavClient.getTransferFile(fileName: dataName)
            let actualHash = CryptoHelper.sha256UpperHex(fileData)
            let expectedFileHash = dto.transferDataHash ?? dto.hash
            if !expectedFileHash.isEmpty && !CryptoHelper.sha256Equal(actualHash, expectedFileHash) {
                throw WebDavError.hashMismatch(expected: expectedFileHash, actual: actualHash)
            }
            finalText = String(decoding: fileData, as: UTF8.self)
            verifiedHash = actualHash
        } else {
            finalText = dto.text
            let actualHash = CryptoHelper.sha256UpperHex(finalText)
            if !dto.hash.isEmpty && !CryptoHelper.sha256Equal(actualHash, dto.hash) {
                throw WebDavError.hashMismatch(expected: dto.hash, actual: actualHash)
            }
            verifiedHash = actualHash
        }

        _ = SCTPasteboardMonitor.shared().writeTextSilently(finalText)
        lastSyncedIdentityKey = remoteIdentity

        let snippet = Self.makeSummary(fromText: finalText)
        markSyncSuccess(direction: "↓ 下载", summary: snippet, hash: verifiedHash, isUpload: false)
        return (snippet, verifiedHash)
    }

    @discardableResult
    private func applyRemoteImageProfile(_ dto: ProfileDto, remoteIdentity: String) async throws -> (summary: String, hash: String) {
        guard let dataName = dto.dataName, !dataName.isEmpty else {
            throw WebDavError.emptyData
        }
        let imgData = try await webDavClient.getTransferFile(fileName: dataName)
        guard !imgData.isEmpty else {
            throw WebDavError.emptyData
        }

        let actualContentHash = CryptoHelper.sha256UpperHex(imgData)
        // 1. 校验 TransferDataHash（若远端携带）
        if let expectedTransferHash = dto.transferDataHash, !expectedTransferHash.isEmpty {
            if !CryptoHelper.sha256Equal(actualContentHash, expectedTransferHash) {
                throw WebDavError.hashMismatch(expected: expectedTransferHash, actual: actualContentHash)
            }
        }
        // 2. 校验组合语义哈希 Profile.Hash = SHA256("fileName|contentHash")
        let actualProfileHash = CryptoHelper.combineFileProfileHash(fileName: dataName, contentHashUpper: actualContentHash)
        if !dto.hash.isEmpty && !CryptoHelper.sha256Equal(actualProfileHash, dto.hash) {
            throw WebDavError.hashMismatch(expected: dto.hash, actual: actualProfileHash)
        }

        let ok = SCTPasteboardMonitor.shared().writeImageDataSilently(imgData)
        guard ok else {
            throw WebDavError.httpStatus(-2, "图片解码或写入系统剪贴板失败")
        }

        lastSyncedIdentityKey = remoteIdentity
        let sizeKB = String(format: "%.1f KB", Double(imgData.count) / 1024.0)
        let summary = "[图片] \(dataName) (\(sizeKB))"
        markSyncSuccess(direction: "↓ 下载", summary: summary, hash: actualProfileHash, isUpload: false)
        return (summary, actualProfileHash)
    }

    private func isAlreadyMatchingLocalPasteboard(_ dto: ProfileDto) -> Bool {
        let local = SCTPasteboardMonitor.shared().readCurrentPayload()
        if dto.type == .text && local.kind == .text, let localText = local.text {
            let localHash = CryptoHelper.sha256UpperHex(localText)
            return CryptoHelper.sha256Equal(localHash, dto.hash)
        }
        if dto.effectiveIsImage && local.kind == .image, let png = local.pngData, let name = dto.dataName {
            let contentHash = CryptoHelper.sha256UpperHex(png)
            if let expectedTransfer = dto.transferDataHash, CryptoHelper.sha256Equal(contentHash, expectedTransfer) {
                return true
            }
            let combined = CryptoHelper.combineFileProfileHash(fileName: name, contentHashUpper: contentHash)
            return CryptoHelper.sha256Equal(combined, dto.hash)
        }
        return false
    }

    // MARK: - 测试连接与状态记录

    func testWebDavConnection() async -> Result<String, Error> {
        isTestingConnection = true
        defer { isTestingConnection = false }

        let tempClient = WebDavClient(config: config)
        do {
            let msg = try await tempClient.testAndInitializeDirectories()
            appendLog(direction: "• 系统", summary: msg)
            status.lastErrorMessage = nil
            if config.syncEnabled {
                status.connectionState = "运行中"
            }
            SCTOverlayIndicator.shared().setWarningState(false)
            persistStatus(reloadWidget: true)
            return .success(msg)
        } catch {
            markSyncError("连接测试失败：\(error.localizedDescription)")
            return .failure(error)
        }
    }

    func clearLogs() {
        status.recentLogs.removeAll()
        persistStatus(reloadWidget: false)
    }

    func clearLivePullHistory() {
        livePullHistory.removeAll()
        latestPullRecord = nil
    }

    private func recoverConnectionStateIfNeeded(reloadWidget: Bool) {
        let targetState = config.syncEnabled ? "运行中" : "已暂停"
        if status.connectionState != targetState || status.lastErrorMessage != nil {
            status.connectionState = targetState
            status.lastErrorMessage = nil
            SCTOverlayIndicator.shared().setWarningState(false)
            persistStatus(reloadWidget: reloadWidget)
        }
    }

    private func recordLivePull(
        manual: Bool,
        outcome: LivePullOutcome,
        summary: String,
        detail: String?,
        errorMessage: String?
    ) {
        pullSequenceCounter += 1
        let record = LivePullRecord(
            sequence: pullSequenceCounter,
            timestamp: Date().timeIntervalSince1970,
            isManual: manual,
            outcome: outcome,
            contentSummary: summary,
            detail: detail,
            errorMessage: errorMessage
        )
        latestPullRecord = record
        livePullHistory.insert(record, at: 0)
        if livePullHistory.count > 20 {
            livePullHistory = Array(livePullHistory.prefix(20))
        }
    }

    private static func describeRemoteDto(_ dto: ProfileDto) -> String {
        if dto.type == .text {
            if dto.hasData, let dataName = dto.dataName, !dataName.isEmpty {
                let preview = makeSummary(fromText: dto.text)
                return preview.isEmpty ? "[长文本] \(dataName)" : "[长文本] \(preview)"
            }
            return "[文本] \(makeSummary(fromText: dto.text))"
        }
        if dto.effectiveIsImage {
            let name = dto.dataName ?? (dto.text.isEmpty ? "Image" : dto.text)
            if let size = dto.size, size > 0 {
                let sizeKB = String(format: "%.1f KB", Double(size) / 1024.0)
                return "[图片] \(name) (\(sizeKB))"
            }
            return "[图片] \(name)"
        }
        return "[\(dto.type.rawValue)] \(dto.text)"
    }

    private static func hashShortDetail(_ hash: String) -> String? {
        guard !hash.isEmpty else { return nil }
        return "SHA256: \(hash.prefix(12))"
    }

    private func markSyncSuccess(direction: String, summary: String, hash: String, isUpload: Bool) {
        status.connectionState = config.syncEnabled ? "运行中" : "已暂停"
        status.lastSyncTime = Date().timeIntervalSince1970
        status.lastSyncDirection = direction
        status.lastContentSummary = summary
        status.lastProfileHash = hash
        status.lastErrorMessage = nil
        if isUpload {
            status.totalPushedCount += 1
        } else {
            status.totalPulledCount += 1
        }

        SCTOverlayIndicator.shared().setWarningState(false)
        SCTOverlayIndicator.shared().pulseSyncFlash()

        appendLog(direction: direction, summary: summary, detail: "SHA256: \(hash.prefix(16))...")
        persistStatus(reloadWidget: true)
    }

    private func markSyncError(_ message: String) {
        status.connectionState = "连接异常"
        status.lastErrorMessage = message
        SCTOverlayIndicator.shared().setWarningState(true)
        appendLog(direction: "! 错误", summary: message)
        persistStatus(reloadWidget: true)
    }

    private func appendLog(direction: String, summary: String, detail: String? = nil) {
        let entry = SyncLogEntry(direction: direction, summary: summary, detail: detail)
        status.recentLogs.insert(entry, at: 0)
        if status.recentLogs.count > 40 {
            status.recentLogs = Array(status.recentLogs.prefix(40))
        }
    }

    private func persistStatus(reloadWidget: Bool) {
        status.pid = getpid()
        status.lastHeartbeat = Date().timeIntervalSince1970
        status.save()
        if reloadWidget {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private static func makeSummary(fromText text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= 48 {
            return cleaned
        }
        return String(cleaned.prefix(48)) + "… (\(text.count)字)"
    }
}
