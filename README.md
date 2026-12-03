# SyncClipboard TS (TrollStore Edition for iPad & iPhone)

专为 **TrollStore（巨魔）** 环境打造的 iOS / iPadOS 静默剪贴板多端同步工具，协议与哈希校验严格兼容开源项目 [Jeric-X/SyncClipboard](https://github.com/Jeric-X/SyncClipboard) 的 **云端 WebDAV 轮询模式**。

---

## 核心特性

1. **后台静默剪贴板读写**：
   - 注入 `com.apple.Pasteboard.background-access` 与 `com.apple.Pasteboard.paste-unchecked` 权限。
   - 基于系统级 `com.apple.pasteboard.notify.changed` Darwin 广播实时捕获本机复制动作并自动上传 WebDAV；定时轮询远端变更并静默写入本机剪贴板。
2. **桌面小组件「伪开机自启」+ 交互看板**：
   - 将 **SyncClipboard 守护看板** 小组件添加到 iPad / iPhone 主屏幕后，每次设备重启解锁加载主屏幕时，系统 `chronod` 刷新小组件会自动探测主进程心跳；若未运行，通过 `FrontBoardServices` 在后台**无感静默唤醒主程序**（不跳前台、不打断操作）。
   - 支持在小组件上一键触发**拉取远端**、**上传本机**与**唤醒守护**（iPadOS 17+ 原地无感执行，iPadOS 15/16 URL 联动兼容）。
3. **`ImmortalizerTS` 同源后台常驻保活**：
   - 启动入口动态调用 `FBSystemShellInitialize` 向 `runningboardd` 注册系统级不挂起断言，配合 `memorystatus_control` 抬高 Jetsam 内存水位，锁屏及切入后台持续存活；另提供可选的静音混音辅助保活双保险开关。
4. **屏幕左下角可调全局呼吸小绿点（原生适配 iPad 横竖屏）**：
   - 只要后台处于存活态，屏幕左下角即显示一颗缓慢呼吸的柔和翠绿圆点（基于 `UIRootSceneWindow` 动态穿透窗口 + GPU CoreAnimation 驱动，**0% CPU 开销，100% 触摸手势穿透，不抢占外接键盘焦点**）。
   - 支持在设置中实时开关、自定义 **X / Y 边距**、圆点直径、呼吸峰值透明度，并支持**跟随 iPad 横竖屏旋转自动定位在视觉左下角**及锁屏自动隐藏；当 WebDAV 连接异常时自动切换为琥珀橙色提示。
5. **100% 对齐 SyncClipboard 协议与双哈希校验**：
   - **文本 (`Text`)**：无 BOM UTF-8 计算 64 位大写 SHA-256。默认开启「超长文本 (>10240字) 直接内联不拆分 `.txt`」，同时完整兼容接收电脑端拆分上传的长文本 `.txt` 附件并自动还原为纯文本粘贴（不会变成文件）。
   - **图片 (`Image`)**：严格按照 SyncClipboard 源码规范校验文件字节 `transferDataHash = SHA256(bytes)` 与组合语义哈希 `hash = SHA256("文件名|transferDataHash")`。

---

## 使用 GitHub Actions 云端编译

本地无需 macOS 或 Xcode 环境：

1. 将本仓库推送到你的 GitHub 仓库（`main` 或 `master` 分支）。
2. 进入 GitHub 仓库顶部的 **Actions** 标签页，选择 **Build TrollStore TIPA**（推送代码会自动触发，也可点击 **Run workflow** 手动触发）。
3. 等待约 2~3 分钟构建完成后，在构建详情页底部的 **Artifacts** 下载 `SyncClipboardTS-TrollStore.zip`，解压即可获得 **`SyncClipboardTS.tipa`**。
   - 若推送 `v1.0.0` 格式的 Git Tag，流水线会自动创建 GitHub Release 并附带 `.tipa` 与 `.ipa` 安装包。

---

## iPad / iPhone 安装与首次设置步骤

1. 将编译产出的 `SyncClipboardTS.tipa` 发送到设备，使用 **TrollStore** 打开并安装。
2. 打开一次 **SyncClipboard** 主程序：
   - 填入与你电脑端 `SyncClipboard` 完全一致的 **WebDAV 目录 URL**、**用户名** 和 **密码**，点击 **「保存并测试连接」**。
   - 根据喜好微调左下角呼吸小绿点的 **X / Y 边距**。
   - *（可选兜底）*：若你的系统版本在首次读取剪贴板时弹出过一次系统询问，前往 **系统设置 -> SyncClipboard -> 从其他 App 粘贴** 设为 **「允许」** 即可永久静默。
3. **开启伪开机自启**：
   - 若长按桌面添加小组件时暂未看到 `SyncClipboard`，请打开 TrollStore -> `Settings` -> 点击 **`Reload Icon Cache`**（刷新图标与插件缓存）。
   - 将 **SyncClipboard 守护看板** 小组件添加到主屏幕即可完成闭环。

---

## 鸣谢

本项目的实现离不开以下优秀的开源项目与工具链：

- **[Jeric-X/SyncClipboard](https://github.com/Jeric-X/SyncClipboard)**（MIT License）：本项目严格兼容其云端 WebDAV 同步协议、`ProfileDto` 数据格式与双 SHA-256 哈希校验规范。
- **[opa334/TrollStore](https://github.com/opa334/TrollStore)**（MIT License）：提供 iOS / iPadOS 免签持久化与系统级 Entitlements 运行环境。
- **[sergealagon/ImmortalizerTS](https://github.com/sergealagon/ImmortalizerTS)**（GPL-3.0 License）：启发了本项目基于 `FBSystemShellInitialize` 注册 `runningboardd` 断言的后台常驻保活实现思路。
- **[yonaskolb/XcodeGen](https://github.com/yonaskolb/XcodeGen)** 与 **[ProcursusTeam/ldid](https://github.com/ProcursusTeam/ldid)**：支持在 GitHub Actions 云端自动生成 Xcode 工程并注入 Mach-O 权限签名。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
