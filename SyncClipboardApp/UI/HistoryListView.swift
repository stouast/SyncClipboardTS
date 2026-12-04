import SwiftUI

enum HistoryFilterKind: String, CaseIterable, Identifiable {
    case all = "全部"
    case text = "文本"
    case image = "图片"
    case file = "文件"

    var id: String { rawValue }
}

struct HistoryListView: View {
    @EnvironmentObject private var engine: SyncEngine
    @EnvironmentObject private var store: HistoryStore

    @State private var filterKind: HistoryFilterKind = .all
    @State private var searchText: String = ""
    @State private var confirmClearAll: Bool = false
    @State private var toastMessage: String?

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
                                    fullTextPreview: record.type == .text ? store.readFullText(for: record) : nil,
                                    onCopy: {
                                        let ok = engine.copyHistoryRecordToClipboard(record)
                                        if record.type == .text || record.type == .image {
                                            showToast(ok ? "已复制到本机剪贴板" : "复制失败：文件已丢失")
                                        }
                                    },
                                    onShare: {
                                        engine.shareHistoryRecord(record)
                                    },
                                    onReupload: {
                                        Task {
                                            await engine.reuploadHistoryRecord(record)
                                            showToast("已触发重新上传")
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
            .overlay(alignment: .top) {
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
        }
        .navigationViewStyle(.stack)
    }

    private var headerControlBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Label(
                    engine.config.enableHistory ? "历史已开启" : "历史已关闭",
                    systemImage: engine.config.enableHistory ? "checkmark.circle.fill" : "pause.circle.fill"
                )
                .font(.caption.bold())
                .foregroundColor(engine.config.enableHistory ? .green : .orange)

                Spacer()

                Text("\(store.records.count) / \(engine.config.clampedMaxHistoryCount) 条")
                    .font(.caption.monospacedDigit().bold())
                    .foregroundColor(.secondary)

                Text("·")
                    .foregroundColor(.secondary)

                Text(CryptoHelper.formatByteSize(store.totalStorageBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            if !engine.config.enableHistory {
                HStack {
                    Text("开启后将自动记录文本、图片与同步文件，超出上限自动物理删档。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("立即开启") {
                        var updated = engine.config
                        updated.enableHistory = true
                        engine.updateConfig(updated)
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
            Text(engine.config.enableHistory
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

    private func showToast(_ message: String) {
        withAnimation(.spring()) {
            toastMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeOut) {
                if toastMessage == message {
                    toastMessage = nil
                }
            }
        }
    }
}

private struct HistoryRecordCard: View {
    let record: ClipboardHistoryRecord
    let fullTextPreview: String?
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
                    HistoryActionPill(title: "复制", icon: "doc.on.doc", tint: .blue, action: onCopy)
                }
                HistoryActionPill(title: "分享", icon: "square.and.arrow.up", tint: .indigo, action: onShare)
                HistoryActionPill(title: "重传", icon: "icloud.and.arrow.up", tint: .teal, action: onReupload)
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
            Text(fullTextPreview ?? record.text)
                .font(.subheadline)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

        case .image:
            HStack(spacing: 12) {
                if let url = record.localFileURL,
                   let uiImg = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImg)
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

private struct HistoryActionPill: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.bold())
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12))
            .foregroundColor(tint)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}
