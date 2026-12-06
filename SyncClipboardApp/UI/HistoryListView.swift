import SwiftUI
import ImageIO

enum HistoryFilterKind: String, CaseIterable, Identifiable {
    case all = "全部"
    case text = "文本"
    case image = "图片"
    case file = "文件"

    var id: String { rawValue }
}

struct HistoryListView: View {
    @EnvironmentObject private var store: HistoryStore

    @State private var filterKind: HistoryFilterKind = .all
    @State private var searchText: String = ""
    @State private var confirmClearAll: Bool = false
    @State private var toastMessage: String?
    @State private var toastToken: Int = 0
    @State private var toastDismissTask: Task<Void, Never>?

    @State private var recentlyCopiedRecordID: String?
    @State private var copiedResetTask: Task<Void, Never>?
    @State private var reuploadingRecordIDs: Set<String> = []
    @State private var previewingTextRecord: ClipboardHistoryRecord?

    private var filteredRecords: [ClipboardHistoryRecord] {
        store.records.filter { rec in
            let typeMatch: Bool
            switch filterKind {
            case .all:
                typeMatch = true
            case .text:
                typeMatch = (rec.type == .text)
            case .image:
                typeMatch = (rec.type == .image)
            case .file:
                typeMatch = (rec.type == .file || rec.type == .group)
            }
            if !typeMatch { return false }

            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if query.isEmpty { return true }
            if rec.text.lowercased().contains(query) { return true }
            if let fn = rec.fileName?.lowercased(), fn.contains(query) { return true }
            if let names = rec.groupFileNames, names.contains(where: { $0.lowercased().contains(query) }) {
                return true
            }
            return false
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                headerControlBar

                if filteredRecords.isEmpty {
                    emptyPlaceholderView
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(filteredRecords) { record in
                                HistoryRecordCard(
                                    record: record,
                                    isRecentlyCopied: recentlyCopiedRecordID == record.id,
                                    isReuploading: reuploadingRecordIDs.contains(record.id),
                                    onOpenTextDetail: {
                                        previewingTextRecord = record
                                    },
                                    onCopy: {
                                        let ok = SyncEngine.shared.copyHistoryRecordToClipboard(record)
                                        if ok {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            markRecentlyCopied(recordID: record.id)
                                            if record.type == .text || record.type == .image {
                                                showToast("已复制到本机剪贴板")
                                            }
                                        } else if record.type == .text || record.type == .image {
                                            showToast("复制失败：文件已丢失")
                                        }
                                    },
                                    onShare: {
                                        let res = SyncEngine.shared.shareHistoryRecord(record)
                                        if !res.ok {
                                            showToast(res.message ?? "无法分享：本地文件已丢失")
                                        }
                                    },
                                    onReupload: {
                                        guard !reuploadingRecordIDs.contains(record.id) else { return }
                                        reuploadingRecordIDs.insert(record.id)
                                        Task {
                                            let res = await SyncEngine.shared.reuploadHistoryRecord(record)
                                            reuploadingRecordIDs.remove(record.id)
                                            showToast(res.message)
                                        }
                                    },
                                    onDelete: {
                                        store.deleteRecord(id: record.id)
                                        showToast("已删除记录及本地文件")
                                    }
                                )
                            }
                        }
                        .padding(16)
                    }
                    .background(Color(UIColor.systemGroupedBackground))
                }
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("剪贴板历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        confirmClearAll = true
                    } label: {
                        Text("清空")
                            .foregroundColor(.red)
                    }
                    .disabled(store.records.isEmpty && store.totalStorageBytes == 0)
                }
            }
            .alert("确认清空所有历史记录？", isPresented: $confirmClearAll) {
                Button("取消", role: .cancel) {}
                Button("全部删除", role: .destructive) {
                    store.clearAll()
                    showToast("已清空全部历史及磁盘缓存")
                }
            } message: {
                Text("将同步删除全部历史记录及本地已保存的文件、图片与压缩包，释放 \(CryptoHelper.formatByteSize(store.totalStorageBytes)) 空间。")
            }
            .sheet(item: $previewingTextRecord) { record in
                HistoryTextDetailSheet(
                    record: record,
                    fullText: store.readFullText(for: record),
                    onCopy: {
                        let ok = SyncEngine.shared.copyHistoryRecordToClipboard(record)
                        if ok {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            markRecentlyCopied(recordID: record.id)
                            showToast("已复制到本机剪贴板")
                        } else {
                            showToast("复制失败：文件已丢失")
                        }
                    }
                )
            }
            .overlay(alignment: .top) {
                Group {
                    if let msg = toastMessage {
                        Text(msg)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Color.black.opacity(0.82)))
                            .padding(.top, 10)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.2), value: toastToken)
            }
        }
        .navigationViewStyle(.stack)
    }

    private var headerControlBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Label(
                    store.isHistoryEnabled ? "历史已开启" : "历史已关闭",
                    systemImage: store.isHistoryEnabled ? "checkmark.circle.fill" : "pause.circle.fill"
                )
                .font(.caption.bold())
                .foregroundColor(store.isHistoryEnabled ? .green : .orange)

                Spacer()

                Text("\(store.records.count) / \(store.maxHistoryCount) 条")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundColor(.secondary)

                Text("·")
                    .foregroundColor(.secondary)

                Text(CryptoHelper.formatByteSize(store.totalStorageBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            if !store.isHistoryEnabled {
                HStack {
                    Text("开启后将自动记录文本、图片与同步文件，超出上限自动物理删档。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("立即开启") {
                        SyncEngine.shared.enableHistoryFromUI()
                    }
                    .font(.caption.bold())
                }
                .padding(8)
                .background(Color.orange.opacity(0.10))
                .cornerRadius(8)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.caption)
                TextField("搜索文本或文件名…", text: $searchText)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(9)

            Picker("筛选类型", selection: $filterKind) {
                ForEach(HistoryFilterKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(UIColor.systemBackground))
    }

    private var emptyPlaceholderView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 42))
                .foregroundColor(.secondary.opacity(0.6))
            Text(searchText.isEmpty ? "暂无历史记录" : "没有匹配的记录")
                .font(.headline)
                .foregroundColor(.secondary)
            Text(store.isHistoryEnabled
                 ? "同步或上传剪贴板内容、图片与文件后会自动记录在这里。"
                 : "历史记录功能当前处于关闭状态。")
                .font(.caption)
                .foregroundColor(.secondary.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func markRecentlyCopied(recordID: String) {
        copiedResetTask?.cancel()
        recentlyCopiedRecordID = recordID
        copiedResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, recentlyCopiedRecordID == recordID else { return }
            recentlyCopiedRecordID = nil
        }
    }

    private func showToast(_ message: String) {
        toastDismissTask?.cancel()
        toastToken &+= 1
        let activeToken = toastToken
        toastMessage = message
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, toastToken == activeToken else { return }
            toastToken &+= 1
            toastMessage = nil
        }
    }
}

private struct HistoryRecordCard: View {
    let record: ClipboardHistoryRecord
    let isRecentlyCopied: Bool
    let isReuploading: Bool
    let onOpenTextDetail: () -> Void
    let onCopy: () -> Void
    let onShare: () -> Void
    let onReupload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: record.type.systemSymbolName)
                    .font(.subheadline.bold())
                    .foregroundColor(badgeColor)
                Text(record.type.displayLabel)
                    .font(.caption.bold())
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.14))
                    .cornerRadius(5)

                Text(record.direction)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)

                Spacer()

                if record.sizeBytes > 0 {
                    Text(CryptoHelper.formatByteSize(record.sizeBytes))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }

                Text(Self.formatDate(record.lastAccessedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            contentPreview

            Divider()

            HStack(spacing: 10) {
                if record.type == .text || record.type == .image {
                    HistoryActionPill(
                        title: isRecentlyCopied ? "已复制" : "复制",
                        icon: isRecentlyCopied ? "checkmark" : "doc.on.doc",
                        tint: isRecentlyCopied ? .green : .blue,
                        action: onCopy
                    )
                }
                HistoryActionPill(title: "分享", icon: "square.and.arrow.up", tint: .indigo, action: onShare)
                HistoryActionPill(
                    title: isReuploading ? "重传中" : "重传",
                    icon: "icloud.and.arrow.up",
                    tint: .teal,
                    isLoading: isReuploading,
                    isDisabled: isReuploading,
                    action: onReupload
                )
                Spacer()
                HistoryActionPill(title: "删除", icon: "trash", tint: .red, action: onDelete)
            }
        }
        .padding(14)
        .background(Color(UIColor.systemBackground))
        .cornerRadius(14)
        .shadow(color: Color.black.opacity(0.03), radius: 5, x: 0, y: 2)
    }

    @ViewBuilder
    private var contentPreview: some View {
        switch record.type {
        case .text:
            Button(action: onOpenTextDetail) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.text)
                        .font(.subheadline)
                        .foregroundColor(.primary)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if record.fileName != nil || record.text.count > 120 {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2)
                            Text("点击查看全文与自由选字")
                                .font(.caption2)
                        }
                        .foregroundColor(.secondary.opacity(0.85))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .image:
            HStack(spacing: 12) {
                HistoryThumbnailView(cacheKey: "\(record.id)_\(record.hash)", fileURL: record.localFileURL)

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.fileName ?? record.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Text(record.hasExistingLocalFile ? "本地图片缓存完好" : "本地文件已清理")
                        .font(.caption2)
                        .foregroundColor(record.hasExistingLocalFile ? .secondary : .orange)
                }
                Spacer()
            }

        case .file:
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.opacity(0.12))
                    .cornerRadius(8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.fileName ?? record.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Text(record.hasExistingLocalFile ? "可分享或重传（删除会同步删文件）" : "本地文件已不存在")
                        .font(.caption2)
                        .foregroundColor(record.hasExistingLocalFile ? .secondary : .orange)
                }
                Spacer()
            }

        case .group:
            VStack(alignment: .leading, spacing: 4) {
                let items = record.groupFileNames ?? record.text.components(separatedBy: CharacterSet.newlines).filter { !$0.isEmpty }
                Text("共 \(max(1, items.count)) 个文件项目（归档：\(record.fileName ?? "ZIP")）")
                    .font(.subheadline.weight(.medium))
                if !items.isEmpty {
                    Text(items.prefix(4).joined(separator: "、") + (items.count > 4 ? " 等" : ""))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }

    private var badgeColor: Color {
        switch record.type {
        case .text: return .blue
        case .image: return .purple
        case .file: return .orange
        case .group: return .teal
        }
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    private static func formatDate(_ ts: TimeInterval) -> String {
        dateFormatter.string(from: Date(timeIntervalSince1970: ts))
    }
}

private struct HistoryTextDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let record: ClipboardHistoryRecord
    let fullText: String
    let onCopy: () -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("\(fullText.count) 字符")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(record.direction)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Divider()
                    Text(fullText)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(18)
            }
            .background(Color(UIColor.systemBackground))
            .navigationTitle("文本全文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        onCopy()
                        dismiss()
                    } label: {
                        Label("复制全文", systemImage: "doc.on.doc")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private final class HistoryThumbnailCache {
    static let shared = HistoryThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 80
        return c
    }()

    private let decodeQueue = DispatchQueue(label: "com.troll.syncclipboard.thumb", qos: .userInitiated)

    private init() {}

    func cachedImage(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func loadThumbnail(cacheKey: String, fileURL: URL, completion: @escaping (UIImage?) -> Void) {
        if let hit = cache.object(forKey: cacheKey as NSString) {
            completion(hit)
            return
        }

        decodeQueue.async { [weak self] in
            guard let self = self else { return }
            let thumb = Self.makeDownsampledImage(at: fileURL, maxPixelSize: 160)
            if let img = thumb {
                self.cache.setObject(img, forKey: cacheKey as NSString)
            }
            DispatchQueue.main.async {
                completion(thumb)
            }
        }
    }

    private static func makeDownsampledImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImg)
    }
}

private struct HistoryThumbnailView: View {
    let cacheKey: String
    let fileURL: URL?

    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if let img = thumbnail {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(UIColor.secondarySystemBackground))
                    .frame(width: 60, height: 60)
                    .overlay(Image(systemName: "photo").foregroundColor(.secondary))
            }
        }
        .onAppear {
            loadIfNeeded()
        }
        .onChange(of: cacheKey) { _ in
            thumbnail = nil
            loadIfNeeded()
        }
    }

    private func loadIfNeeded() {
        if let cached = HistoryThumbnailCache.shared.cachedImage(forKey: cacheKey) {
            thumbnail = cached
            return
        }
        guard let url = fileURL else { return }
        let expectedKey = cacheKey
        HistoryThumbnailCache.shared.loadThumbnail(cacheKey: expectedKey, fileURL: url) { img in
            if self.cacheKey == expectedKey {
                self.thumbnail = img
            }
        }
    }
}

private struct HistoryPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct HistoryActionPill: View {
    let title: String
    let icon: String
    let tint: Color
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: icon)
                        .font(.caption2.bold())
                }
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(tint.opacity(0.12))
            .foregroundColor(tint)
            .cornerRadius(8)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(HistoryPillButtonStyle())
        .disabled(isDisabled)
    }
}
