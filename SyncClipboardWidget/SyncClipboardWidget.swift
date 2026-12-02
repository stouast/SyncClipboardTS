import WidgetKit
import SwiftUI
import AppIntents

struct SyncWidgetEntry: TimelineEntry {
    let date: Date
    let status: RuntimeStatusSnapshot
    let isAlive: Bool
    let justTriggeredWake: Bool
}

struct SyncWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SyncWidgetEntry {
        var demo = RuntimeStatusSnapshot()
        demo.connectionState = "运行中"
        demo.lastContentSummary = "已连接云端 WebDAV 自动同步"
        return SyncWidgetEntry(date: Date(), status: demo, isAlive: true, justTriggeredWake: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (SyncWidgetEntry) -> Void) {
        let snap = RuntimeStatusSnapshot.load()
        let alive = SCTWidgetLauncher.isProcessRunning(pid: snap.pid) && snap.isProcessAliveEstimate
        completion(SyncWidgetEntry(date: Date(), status: snap, isAlive: alive, justTriggeredWake: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SyncWidgetEntry>) -> Void) {
        // 伪开机自启核心：每次 iPad 解锁加载主屏幕小组件或定刷新时，自动探测主程序心跳；
        // 若主程序尚未运行，立即通过 FrontBoardServices 在后台静默唤醒！
        let beforeSnap = RuntimeStatusSnapshot.load()
        let wasAlive = SCTWidgetLauncher.isProcessRunning(pid: beforeSnap.pid) && beforeSnap.isProcessAliveEstimate

        WidgetWakeHelper.ensureHostAliveOnTimelineLoad { wokeSuccess in
            let latestSnap = RuntimeStatusSnapshot.load()
            let nowAlive = wasAlive || wokeSuccess || (SCTWidgetLauncher.isProcessRunning(pid: latestSnap.pid) && latestSnap.isProcessAliveEstimate)

            let entry = SyncWidgetEntry(
                date: Date(),
                status: latestSnap,
                isAlive: nowAlive,
                justTriggeredWake: !wasAlive && wokeSuccess
            )
            // 每 15 分钟做一次看门狗巡检刷新
            let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

struct SyncClipboardWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SyncWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        default:
            mediumView
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(indicatorColor)
                    .frame(width: 9, height: 9)
                Text(stateText)
                    .font(.caption.bold())
                    .lineLimit(1)
                Spacer()
            }

            Text(entry.status.lastContentSummary)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if #available(iOS 17.0, *) {
                HStack(spacing: 6) {
                    Button(intent: PullNowWidgetIntent()) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)

                    Button(intent: PushNowWidgetIntent()) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                }
            } else {
                HStack(spacing: 6) {
                    Link(destination: URL(string: "syncclipboardts://pull")!) {
                        Label("拉取", systemImage: "arrow.down")
                            .font(.caption2.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(Color.blue.opacity(0.18))
                            .cornerRadius(6)
                    }
                    Link(destination: URL(string: "syncclipboardts://push")!) {
                        Label("上传", systemImage: "arrow.up")
                            .font(.caption2.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(Color.teal.opacity(0.18))
                            .cornerRadius(6)
                    }
                }
            }
        }
        .widgetAdaptivePadding(10)
        .widgetBackground()
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(indicatorColor)
                    .frame(width: 10, height: 10)
                    .shadow(color: indicatorColor.opacity(0.6), radius: 3)

                Text("SyncClipboard TS · \(stateText)")
                    .font(.subheadline.bold())
                    .lineLimit(1)

                Spacer()

                if let ts = entry.status.lastSyncTime {
                    Text(Self.shortTime(ts))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }

            Text(entry.status.lastContentSummary)
                .font(.footnote)
                .foregroundColor(.primary.opacity(0.85))
                .lineLimit(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if #available(iOS 17.0, *) {
                HStack(spacing: 8) {
                    Button(intent: PullNowWidgetIntent()) {
                        Label("拉取远端", systemImage: "icloud.and.arrow.down")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)

                    Button(intent: PushNowWidgetIntent()) {
                        Label("上传本机", systemImage: "icloud.and.arrow.up")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)

                    Button(intent: WakeKeepAliveWidgetIntent()) {
                        Image(systemName: "bolt.heart.fill")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                    .tint(.green)
                }
            } else {
                HStack(spacing: 8) {
                    Link(destination: URL(string: "syncclipboardts://pull")!) {
                        Label("拉取远端", systemImage: "icloud.and.arrow.down")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.blue.opacity(0.16))
                            .foregroundColor(.blue)
                            .cornerRadius(8)
                    }
                    Link(destination: URL(string: "syncclipboardts://push")!) {
                        Label("上传本机", systemImage: "icloud.and.arrow.up")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.teal.opacity(0.16))
                            .foregroundColor(.teal)
                            .cornerRadius(8)
                    }
                }
            }
        }
        .widgetAdaptivePadding(12)
        .widgetBackground()
    }

    private var indicatorColor: Color {
        if !entry.isAlive { return .red }
        if entry.status.connectionState == "连接异常" { return .orange }
        return .green
    }

    private var stateText: String {
        if entry.justTriggeredWake { return "已自启唤醒" }
        if !entry.isAlive { return "待唤醒" }
        return entry.status.connectionState
    }

    private static func shortTime(_ ts: TimeInterval) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df.string(from: Date(timeIntervalSince1970: ts))
    }
}

private extension View {
    @ViewBuilder
    func widgetAdaptivePadding(_ fallbackPadding: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            self
        } else {
            self.padding(fallbackPadding)
        }
    }

    @ViewBuilder
    func widgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(.fill.tertiary, for: .widget)
        } else {
            self.background(Color(UIColor.systemBackground))
        }
    }
}

@main
struct SyncClipboardWidgetBundle: Widget {
    let kind: String = AppConstants.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SyncWidgetProvider()) { entry in
            SyncClipboardWidgetView(entry: entry)
        }
        .configurationDisplayName("SyncClipboard 守护看板")
        .description("放在主屏幕即可在重启解锁时后台静默唤醒剪贴板同步守护，并提供快捷同步按钮。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
