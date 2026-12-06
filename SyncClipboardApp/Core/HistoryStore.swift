import Foundation
import Combine

enum HistoryRecordType: String, Codable, CaseIterable {
    case text = "Text"
    case image = "Image"
    case file = "File"
    case group = "Group"

    var displayLabel: String {
        switch self {
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        case .group: return "文件组"
        }
    }

    var systemSymbolName: String {
        switch self {
        case .text: return "doc.text.fill"
        case .image: return "photo.fill"
        case .file: return "doc.fill"
        case .group: return "folder.fill"
        }
    }
}

struct ClipboardHistoryRecord: Codable, Identifiable, Equatable {
    var id: String
    var type: HistoryRecordType
    var hash: String
    var transferDataHash: String?
    var text: String
    var fileName: String?
    var relativeStorageDir: String?
    var sizeBytes: Int64
    var direction: String
    var createdAt: TimeInterval
    var lastAccessedAt: TimeInterval
    var groupFileNames: [String]?

    var identityKey: String {
        "\(type.rawValue.uppercased())-\(hash.uppercased())"
    }

    var storageDirectoryURL: URL? {
        guard let rel = relativeStorageDir, !rel.isEmpty else { return nil }
        return SharedContainer.historyDirURL.appendingPathComponent(rel, isDirectory: true)
    }

    var localFileURL: URL? {
        guard let dir = storageDirectoryURL, let name = fileName, !name.isEmpty else { return nil }
        return dir.appendingPathComponent(name)
    }

    var hasExistingLocalFile: Bool {
        guard let url = localFileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var records: [ClipboardHistoryRecord] = []
    @Published private(set) var totalStorageBytes: Int64 = 0
    @Published private(set) var isHistoryEnabled: Bool
    @Published private(set) var maxHistoryCount: Int

    private let fm = FileManager.default

    private init() {
        let cfg = SyncConfig.load()
        self.isHistoryEnabled = cfg.enableHistory
        self.maxHistoryCount = cfg.clampedMaxHistoryCount
        loadFromDisk()
        reconcileOrphanFiles()
        recalculateStorageBytes()
    }

    func syncHistorySettings(enabled: Bool, maxCount: Int) {
        if isHistoryEnabled != enabled {
            isHistoryEnabled = enabled
        }
        if maxHistoryCount != maxCount {
            maxHistoryCount = maxCount
        }
    }

    // MARK: - 写入历史记录（文本 / 图片 / 单文件 / 文件组）

    @discardableResult
    func addTextRecord(
        text: String,
        hash: String,
        direction: String,
        maxCount: Int
    ) -> ClipboardHistoryRecord {
        let normalizedHash = hash.uppercased()
        let now = Date().timeIntervalSince1970

        if let existingIdx = records.firstIndex(where: { $0.type == .text && $0.hash.caseInsensitiveCompare(normalizedHash) == .orderedSame }) {
            var existing = records.remove(at: existingIdx)
            existing.lastAccessedAt = now
            existing.direction = direction
            // 若是超长文本且此前磁盘文件丢失，补写磁盘全文
            if text.utf16.count > AppConstants.inlineTextThreshold && !existing.hasExistingLocalFile {
                let fileName = "Text_\(normalizedHash.prefix(12)).txt"
                if writeLongTextFile(text, recordID: existing.id, fileName: fileName) {
                    existing.relativeStorageDir = "items/\(existing.id)"
                    existing.fileName = fileName
                    existing.text = String(text.prefix(600))
                }
            }
            records.insert(existing, at: 0)
            enforceMaxCount(maxCount)
            return existing
        }

        let recordID = UUID().uuidString
        var relativeDir: String?
        var fileName: String?
        var storedText = text

        // 超过内联阈值的长文本存为独立文件，防止 index.json 膨胀卡顿
        if text.utf16.count > AppConstants.inlineTextThreshold {
            let name = "Text_\(normalizedHash.prefix(12)).txt"
            if writeLongTextFile(text, recordID: recordID, fileName: name) {
                relativeDir = "items/\(recordID)"
                fileName = name
                storedText = String(text.prefix(600))
            }
        }

        let record = ClipboardHistoryRecord(
            id: recordID,
            type: .text,
            hash: normalizedHash,
            transferDataHash: nil,
            text: storedText,
            fileName: fileName,
            relativeStorageDir: relativeDir,
            sizeBytes: Int64(text.utf8.count),
            direction: direction,
            createdAt: now,
            lastAccessedAt: now,
            groupFileNames: nil
        )
        records.insert(record, at: 0)
        enforceMaxCount(maxCount)
        return record
    }

    @discardableResult
    func addFileBasedRecord(
        type: HistoryRecordType,
        hash: String,
        transferDataHash: String?,
        displayText: String,
        fileName: String,
        sourceFileURL: URL,
        moveSource: Bool,
        groupFileNames: [String]? = nil,
        direction: String,
        maxCount: Int
    ) throws -> ClipboardHistoryRecord {
        let normalizedHash = hash.uppercased()
        let safeName = ZipArchiveHelper.sanitizedFileName(fileName, fallback: "file_\(normalizedHash.prefix(8))")
        let now = Date().timeIntervalSince1970

        // 1. 命中共识记录：复用已有存储并置顶，避免冗余文件堆积
        if let existingIdx = records.firstIndex(where: { $0.type == type && $0.hash.caseInsensitiveCompare(normalizedHash) == .orderedSame }) {
            var existing = records.remove(at: existingIdx)
            existing.lastAccessedAt = now
            existing.direction = direction
            existing.text = displayText
            existing.transferDataHash = transferDataHash ?? existing.transferDataHash
            if let g = groupFileNames {
                existing.groupFileNames = g
            }

            if let existingFile = existing.localFileURL, fm.fileExists(atPath: existingFile.path) {
                // 已有文件完好：若调用方请求 moveSource 且 source 是另一份临时下载文件，立即清除多余源文件
                if moveSource && sourceFileURL.standardizedFileURL != existingFile.standardizedFileURL {
                    try? fm.removeItem(at: sourceFileURL)
                }
                existing.sizeBytes = fileSize(at: existingFile)
            } else {
                // 历史索引存在但本地文件曾被清理：重新入库到原 ID 目录
                let destURL = try placeFileIntoRecordDir(
                    recordID: existing.id,
                    fileName: safeName,
                    sourceURL: sourceFileURL,
                    moveSource: moveSource
                )
                existing.relativeStorageDir = "items/\(existing.id)"
                existing.fileName = safeName
                existing.sizeBytes = fileSize(at: destURL)
            }

            records.insert(existing, at: 0)
            enforceMaxCount(maxCount)
            return existing
        }

        // 2. 新记录：落盘至 history/items/<id>/<safeName>
        let recordID = UUID().uuidString
        let destURL = try placeFileIntoRecordDir(
            recordID: recordID,
            fileName: safeName,
            sourceURL: sourceFileURL,
            moveSource: moveSource
        )
        let bytes = fileSize(at: destURL)

        let record = ClipboardHistoryRecord(
            id: recordID,
            type: type,
            hash: normalizedHash,
            transferDataHash: transferDataHash?.uppercased(),
            text: displayText,
            fileName: safeName,
            relativeStorageDir: "items/\(recordID)",
            sizeBytes: bytes,
            direction: direction,
            createdAt: now,
            lastAccessedAt: now,
            groupFileNames: groupFileNames
        )

        records.insert(record, at: 0)
        enforceMaxCount(maxCount)
        return record
    }

    // MARK: - 严格上限裁剪与彻底删除（防遗留残存文件）

    func enforceMaxCount(_ rawLimit: Int) {
        let limit = max(1, min(AppConstants.maxAllowedHistoryCount, rawLimit))
        if records.count > limit {
            let evicted = Array(records[limit...])
            records = Array(records.prefix(limit))
            for rec in evicted {
                removeRecordDirectory(for: rec.id)
            }
        }
        saveIndexToDisk()
        reconcileOrphanFiles()
        recalculateStorageBytes()
    }

    func deleteRecord(id: String) {
        if let idx = records.firstIndex(where: { $0.id == id }) {
            let removed = records.remove(at: idx)
            removeRecordDirectory(for: removed.id)
        } else {
            removeRecordDirectory(for: id)
        }
        saveIndexToDisk()
        reconcileOrphanFiles()
        recalculateStorageBytes()
    }

    func deleteRecordByIdentity(type: HistoryRecordType, hash: String) {
        let matching = records.filter {
            $0.type == type && $0.hash.caseInsensitiveCompare(hash) == .orderedSame
        }
        records.removeAll {
            $0.type == type && $0.hash.caseInsensitiveCompare(hash) == .orderedSame
        }
        for rec in matching {
            removeRecordDirectory(for: rec.id)
        }
        saveIndexToDisk()
        reconcileOrphanFiles()
        recalculateStorageBytes()
    }

    func clearAll() {
        let allIDs = records.map(\.id)
        records.removeAll()
        for id in allIDs {
            removeRecordDirectory(for: id)
        }
        saveIndexToDisk()

        // 彻底清空 items、received_temp 与 transfer_cache 目录，确保零残留
        wipeSubitems(in: SharedContainer.historyItemsDirURL)
        wipeSubitems(in: SharedContainer.receivedTempDirURL)
        wipeSubitems(in: SharedContainer.tempTransferDirURL)
        recalculateStorageBytes()
    }

    /// 扫描历史存储目录和临时中转目录，物理清扫一切已不在 `records` 中的孤儿目录和过期缓存文件
    func reconcileOrphanFiles(preservingTempDirIDs: Set<String> = []) {
        let validIDs = Set(records.map(\.id))
        let itemsDir = SharedContainer.historyItemsDirURL

        if let subDirs = try? fm.contentsOfDirectory(at: itemsDir, includingPropertiesForKeys: nil) {
            for url in subDirs {
                let dirName = url.lastPathComponent
                if !validIDs.contains(dirName) {
                    try? fm.removeItem(at: url)
                }
            }
        }

        // 清理超过 10 分钟的 transfer_cache 孤儿文件
        let cutoffTransfer = Date().addingTimeInterval(-600)
        if let cachedFiles = try? fm.contentsOfDirectory(
            at: SharedContainer.tempTransferDirURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) {
            for url in cachedFiles {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoffTransfer {
                    try? fm.removeItem(at: url)
                }
            }
        }

        // 清理 received_temp 中不在保留名单且超过 30 分钟的临时目录
        let cutoffTemp = Date().addingTimeInterval(-1800)
        if let tempDirs = try? fm.contentsOfDirectory(
            at: SharedContainer.receivedTempDirURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) {
            for url in tempDirs {
                if preservingTempDirIDs.contains(url.lastPathComponent) { continue }
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mod < cutoffTemp {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }

    // MARK: - 历史记录读取 & 未开启历史时的临时接收文件托管

    func readFullText(for record: ClipboardHistoryRecord) -> String {
        if record.type == .text, let fileURL = record.localFileURL,
           let data = try? Data(contentsOf: fileURL) {
            return String(decoding: data, as: UTF8.self)
        }
        return record.text
    }

    /// 当用户关闭历史记录时，仅在 received_temp 中暂存本次接收的文件以支持弹窗分享；
    /// 存入前顺带清空更早的旧临时目录，保证存储不会无限增长。
    func storeTemporaryReceivedFile(sourceFileURL: URL, fileName: String) throws -> (tempDirID: String, savedFileURL: URL) {
        wipeSubitems(in: SharedContainer.receivedTempDirURL)

        let tempDirID = UUID().uuidString
        let targetDir = SharedContainer.receivedTempDirURL.appendingPathComponent(tempDirID, isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let safeName = ZipArchiveHelper.sanitizedFileName(fileName, fallback: "received_file")
        let destURL = targetDir.appendingPathComponent(safeName)
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.moveItem(at: sourceFileURL, to: destURL)
        return (tempDirID, destURL)
    }

    func removeTemporaryReceivedDir(tempDirID: String) {
        let dir = SharedContainer.receivedTempDirURL.appendingPathComponent(tempDirID, isDirectory: true)
        if fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
    }

    // MARK: - 内部文件操作

    private func writeLongTextFile(_ text: String, recordID: String, fileName: String) -> Bool {
        let dir = SharedContainer.historyItemsDirURL.appendingPathComponent(recordID, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent(fileName)
            try Data(text.utf8).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func placeFileIntoRecordDir(
        recordID: String,
        fileName: String,
        sourceURL: URL,
        moveSource: Bool
    ) throws -> URL {
        let dir = SharedContainer.historyItemsDirURL.appendingPathComponent(recordID, isDirectory: true)
        if fm.fileExists(atPath: dir.path) {
            wipeSubitems(in: dir)
        } else {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let destURL = dir.appendingPathComponent(fileName)
        if sourceURL.standardizedFileURL != destURL.standardizedFileURL {
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            if moveSource {
                try fm.moveItem(at: sourceURL, to: destURL)
            } else {
                try fm.copyItem(at: sourceURL, to: destURL)
            }
        }
        return destURL
    }

    private func removeRecordDirectory(for recordID: String) {
        let dir = SharedContainer.historyItemsDirURL.appendingPathComponent(recordID, isDirectory: true)
        if fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
    }

    private func wipeSubitems(in directory: URL) {
        guard let contents = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for item in contents {
            try? fm.removeItem(at: item)
        }
    }

    private func fileSize(at url: URL) -> Int64 {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let sz = vals?.fileSize { return Int64(sz) }
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    func recalculateStorageBytes() {
        totalStorageBytes = directoryByteSize(SharedContainer.historyItemsDirURL)
    }

    private func directoryByteSize(_ dir: URL) -> Int64 {
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [],
            errorHandler: nil
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true,
               let sz = vals.fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    private func loadFromDisk() {
        let url = SharedContainer.historyIndexFileURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ClipboardHistoryRecord].self, from: data) else {
            records = []
            return
        }
        records = decoded
    }

    private func saveIndexToDisk() {
        let url = SharedContainer.historyIndexFileURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(records) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
