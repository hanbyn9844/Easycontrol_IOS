# Easycontrol iOS（天鹰云控）项目交接文档

> **更新时间**：2026-12-30  
> **原对话 ID**：`35b2a278-ad92-4de5-b774-9bc2eb98f441`（当前续接：`97efa3a2-54d4-423b-b561-e98a261e529b`）  
> **Linux 项目路径**：`/workspace/IOS/Easycontrol_IOS`  
> **Android 参考目录**：`/workspace/IOS/Android`（详见第 5 节）  
> **GitHub 仓库**：`https://github.com/hanbyn9844/Easycontrol_IOS`（分支 `main`，`PUBLIC`）  
> **当前工作区版本**：`MARKETING_VERSION: "1.0.57"`（见 [project.yml](project.yml)）

---

## 1. 项目当前最新状态与已实现的功能

### 1.1 版本现状
- **当前已完成下载校验的版本**：`v1.0.57 (68)`
  - Commit：`269815e`（功能提交 `eb7851f`，脱敏提交 `327cc5c`）
  - GitHub Actions Run ID：`52735977660`（`build-ipa` 成功，编译 `13m5s`）
  - BuildTime：`2026-12-30 19:20:08 (+08:00)`
  - 产物文件名：`Easycontrol-v1.0.57-b68.ipa`（`1,640,268` bytes；新增 `均衡 (720p · 高清流畅)` 摄像头转发中间档）
- **上一个版本**：`v1.0.56 (64)`（commit `9d558c7`，Run ID `52718023198`，`Easycontrol-v1.0.56-b64.ipa`，`1,639,745` bytes）。
- **上一个版本**：`v1.0.55 (63)`（commit `762007d`，Run ID `52538498533`，`Easycontrol-v1.0.55-b63.ipa`，`1,639,386` bytes）。
- **上一个版本**：`v1.0.54 (62)`（commit `cff944f`，Run ID `51351794294`，`Easycontrol-v1.0.54-b62.ipa`，`1,631,539` bytes）。
- **上一个版本**：`v1.0.53 (61)`（commit `06be681`，Run ID `51141396874`，`Easycontrol-v1.0.53-b61.ipa`，`970,180` bytes）。
- **历史基线版本**：`v1.0.52 (60)`（commit `bd88ff8`，Run ID `51061616036`，`Easycontrol-v1.0.52-b60.ipa`）。

### 1.2 核心已实现功能（截至 `v1.0.52` / `v1.0.53`）
1. **双模式连接与多设备管理**：
   - 支持 **OpCore 直连** 与 **ADB** 两种连接模式，自动内网探测失败后切换外网路线（全局 / 单设备路线可选：`自动 / 仅内网 / 仅外网`）。
   - 主页设备卡片展示设备名、品牌标签、分离应用标签、路线标签（`内` / `外`）、地址与端口、摄像头/麦克风转发图标。
   - 设备卡片交互（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：
     - 单击连接设备；长按（`0.38s`）在手指附近弹出毛玻璃操作对话框（克隆 / 浏览 / 发送 / 恢复 / 修改 / 删除）；
     - 原生 UIKit 左滑删除（支持露出删除按钮、深拉确认、极深拉直接删除 + CoreHaptics 触觉反馈）；
     - 右侧拖拽手柄长按（`0.22s`）进入虚拟槽位 1:1 跟手拖动排序，松手提交并持久化；
     - `v1.0.52` 已加宽设备卡片 IP 地址显示区域（如 `192.168.100.205:35992` 可完整显示）。
2. **多窗口小窗模式 & 最小化胶囊栏**（[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)、[SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift)）：
   - 支持 App 内多设备悬浮小窗、顶部极细小白条拖动、左右下角外缘弧形缩放条（`CurvedCornerGrip`）及双指捏合缩放。
   - 小窗右上角 `···` 直接弹出与全屏共享的毛玻璃控制面板（[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)），支持全屏、最小化、允许横屏、导航栏、背光开关、旋转被控端、输入文本、电源按键、分离当前应用投屏、切换摄像头画质、断开连接及多会话切换。
   - 小窗最小化后点击顶部胶囊恢复回小窗模式，全屏最小化则恢复回全屏；记忆每台设备与全局默认窗口宽度及位置。
   - **平台限制**：iOS 系统不允许第三方 App 在桌面层悬浮可交互小窗（不同于 Android 悬浮窗），仅能在 App 内实现。
3. **跨窗口视频渲染与触控可靠性**：
   - 每个 `TouchVideoUIView` 永久持有各自独立的 `AVSampleBufferDisplayLayer`（不跨窗口迁移），`VideoDecoder` 维护 GOP 帧缓存并在切换全屏/小窗时通过 `attachDisplayLayer(_:)` 冲刷重放（`v1.0.38`）。
   - 切换窗口/全屏及销毁视图时主动释放所有未抬起的触控指针（`releaseAllPointers()`、`willMove(toWindow: nil)`、`dismantleUIView`）。
4. **吸附键盘输入条**（[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)）：
   - 修复内外输入法双输入问题；输入栏吸附在键盘上方；「清空」按钮位于输入框右下角，底部按钮紧凑单行排列（`[⌫] [⏎] [逐键] [发送]`）。
5. **分离当前应用投屏 & 被控端旋转增强**：
   - 支持识别前台应用并启动单应用虚拟屏；修复内网路线下 `applyingEndpoint(...)` 清空 `lanAddress` 导致的分离投屏报错（`v1.0.39`）。
   - 分离应用投屏自动继承原设备（及最近一次）悬浮球位置与贴边偏好；贴边竖条具备 `46×60pt` 隐形触控热区（`v1.0.41`）。
   - 「旋转被控端」支持常规镜像模式 ADB 兜底（`settings put system accelerometer_rotation 0; wm user-rotation lock <0|1>`）以及分离应用虚拟屏交换宽高分辨率（`v1.0.42`）。
6. **切后台保留连接（后台保活）**（[BackgroundKeepAlive.swift](Easycontrol/Sources/Models/BackgroundKeepAlive.swift)）：
   - [Info.plist](Easycontrol/Info.plist) 已开启 `UIBackgroundModes: audio`；支持在设置页配置 `关闭 / 3 分钟 / 5 分钟 / 10 分钟`（默认 5 分钟），切后台时通过 `beginBackgroundTask` 与混音静音保活维持连接。
7. **摄像头转发（三档画质 + 后摄自动微距 + 前摄活体优化）**（[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)、[Device.swift](Easycontrol/Sources/Models/Device.swift)）：
   - **默认 `.hd` 档 — `超清 (1080p · 扫码微距)`**：`.hd1920x1080`（回退 `.hd1280x720`）、`H.264 High Profile`（零 B 帧 `AllowFrameReordering = false`）、自适应码流 `[2.5M, 4M, 6M, 10M]` 起跑 `6M`（`fluentMode`: `[1.5M, 2.5M, 4M, 6M]` 起跑 `4M`）、发送队列丢帧阈值 `6` 帧、连续 AF/AE/AWB、`autoFocusRangeRestriction = .none`、`isSmoothAutoFocusEnabled = false`；后摄按 `.builtInTripleCamera` → `.builtInDualWideCamera` → `.builtInDualCamera` → `.builtInWideAngleCamera` 选用复合虚拟相机，首镜头为超广角时将 `videoZoomFactor` 对齐 `virtualDeviceSwitchOverVideoZoomFactors`（1x 视野 + 自动微距）。
   - **`.balanced` 档 — `均衡 (720p · 高清流畅)`（`v1.0.57` 新增）**：`.hd1280x720`（回退 `.vga640x480`）、`H.264 Baseline`（兼容性与低延迟兼顾）、自适应码流 `[1.5M, 2.5M, 4M, 6M]` 起跑 `4M`（`fluentMode`: `[1.0M, 1.5M, 2.5M, 3.5M]` 起跑 `2.5M`）、发送队列丢帧阈值 `4` 帧；后摄同样选用复合虚拟相机 + `1x` 自动微距。
   - **`.lowLatency` 档 — `极速 (480p · 低延迟活体)`**：`.vga640x480`（`480×640`）、码流 `[450K, 750K, 1.05M, 1.5M]`（`fluentMode`: `[350K, 600K, 850K, 1.2M]`）、前摄自动拉高屏幕亮度至 `100%`（结束恢复）、环境光收敛后同步锁定 AWB 与 AE、丢帧阈值 `3` 帧。
   - **方向与色彩**：使用 `AVCaptureDevice.RotationCoordinator.videoRotationAngleForHorizonLevelCapture` 动态对齐传感器方向，按 `CVPixelBuffer` 实际宽高配置编码器，透传色彩矩阵 / Primaries / Transfer 至 H.264 VUI，保持 `isVideoMirrored = false` 对齐 Android HAL 契约。
   - 设备编辑页与控屏 `···` 菜单双入口一键无缝切换（切换时调用 `stop(sendStopPacket: false)` 避免尾随 stop 包误杀新流）。
8. **远程文件浏览与自动 Root 提权**（[RemoteFilesView.swift](Easycontrol/Sources/Views/RemoteFilesView.swift)、[RemoteFileSheets.swift](Easycontrol/Sources/Views/RemoteFileSheets.swift)、[DeviceOperations.swift](Easycontrol/Sources/Core/Network/DeviceOperations.swift)、[AdbClient.swift](Easycontrol/Sources/Core/Network/AdbClient.swift)）：
   - 自动探测 `uid=0`（`adb root`）、`su -c` / `su 0`（Magisk / KernelSU）及 OpCore 特权访问能力，右上角权限徽章可切换 Root / 普通模式或重新探测。
   - 底部常用工具栏（上一级、新建、多选上传、粘贴、多选批量操作、刷新）、常用目录快捷栏、手动路径直达、剩余空间、排序与隐藏文件开关、本地过滤与子目录递归搜索、预览、内置文本编辑器直接写回远端、`chmod` 权限修改、复制/移动/重命名/删除/下载分享。
9. **全局横竖屏开关**（[EasycontrolApp.swift](Easycontrol/Sources/EasycontrolApp.swift)、[AppSettings.swift](Easycontrol/Sources/Models/AppSettings.swift)）：
   - `SettingsView` 中的「允许横屏旋转」（`AppSettings.shared.autoRotate`）已改为应用全局生效：启动及切换时立即同步 `OrientationManager.shared.mask`（关闭锁死 `.portrait`，开启允许 `.allButUpsideDown`），退出控屏页按当前开关状态恢复。
10. **iOS 27 Liquid Glass 全尺寸不透明图标**（`v1.0.54`）：
   - [AppIcon.appiconset](Easycontrol/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json) 已从单一 `1024×1024`（Single Size）改为显式全尺寸 `All Sizes` 槽位（覆盖 `20 / 29 / 40 / 60 / 76 / 83.5 / 1024`，共 13 个去重 PNG），全部为 **8-bit 不透明 RGB（无 Alpha，`color_type=2`）**；
   - 保留双手机叠层远控元素，重绘为蔚蓝至靛蓝渐变背景 + 半透明青蓝磨砂后机 + 珍珠白液态玻璃前机（灵动岛 + 蓝光控制圆点）。

---

## 2. 关键配置、设备 IP、包名、端口与重要参数

### 2.1 工程与构建配置
| 配置项 | 值 | 来源 |
| --- | --- | --- |
| Bundle ID | `top.saymzx.easycontrol.ios` | `project.yml` |
| 显示名称 | `天鹰云控` (`Easycontrol`) | `Easycontrol/Info.plist` |
| `bundleIdPrefix` | `top.saymzx` | `project.yml` |
| `deploymentTarget` | `iOS: "26.0"` | `project.yml` |
| `xcodeVersion` / Swift | `16.0` / `SWIFT_VERSION: "5.9"` | `project.yml` |
| `MARKETING_VERSION` | `1.0.57` | `project.yml` |
| `UIBackgroundModes` | `audio` | `Easycontrol/Info.plist` |
| 文件共享 | `UIFileSharingEnabled: true`、`LSSupportsOpeningDocumentsInPlace: true` | `Easycontrol/Info.plist` |
| 权限描述 | 相机 / 麦克风 / 本地网络（`NSCameraUsageDescription` / `NSMicrophoneUsageDescription` / `NSLocalNetworkUsageDescription`） | `Easycontrol/Info.plist` |
| CI Runner | `macos-15-intel` + Xcode 26 + XcodeGen（`macos-15` arm64 在 2026-12-30 触发账号 billing/spending limit 拦截） | `.github/workflows/build-ipa.yml` |
| CI Artifact Name | `Easycontrol-unsigned-ipa` | `.github/workflows/build-ipa.yml` |
| IPA 文件名规则 | `Easycontrol-v${SHORT_VER}-b${GITHUB_RUN_NUMBER}.ipa` | `.github/workflows/build-ipa.yml` |
| GitHub Actions `paths-ignore` | `*.md`（仅改 `.md` 不触发构建） | `.github/workflows/build-ipa.yml` |

### 2.2 已知测试设备与网络参数（来自历史排查日志与截图）
- **测试被控端 A51（Samsung）**：
  - 局域网 IP：`<LAN_IP_1>`（示例：`192.168.1.51`）
  - 外网域名：`<WAN_DOMAIN>`（已脱敏）
  - OpCore Server 端口：`35992`（默认值 `Device.defaultOpCorePort = 35992`）
  - ADB 端口：`35991`（默认值 `Device.defaultAdbPort = 35991`）
  - 传统 ADB 转发端口：`Device.adbForwardPort = 25166`
  - LAN 探测超时：`550ms`；WAN 连接超时：`7500ms`
  - 被控端画面分辨率：`864x1920`（H.265 + AAC 48kHz 2ch）
- **其他设备列表中出现的内网地址示例**（来自 `v1.0.52` 截图）：
  - `192.168.100.66:35992`
  - `192.168.100.205:35992`

### 2.3 重要默认参数（`Device.swift` / `AppSettings.swift`）
- `Device` 默认值：`maxSize = 1600`、`maxFps = 60`、`maxVideoBit = 4`、`useH265 = true`、`isDirectService = true`、`changeToFullOnConnect = true`、`lockOnClose = true`、`cameraRelayQuality = .hd`、`listenClip = true`、`wakeOnConnect = true`、`showNavBarOnConnect = true`。
- `AppSettings` 默认值：`autoRotate = true`、`enableLogging = false`、`backgroundKeepAlive = .min5`（`300` 秒）、`networkRoute = .auto`、`language = .zh`、`themeMode = .system`。
- **诊断日志**：
  - 开启方式：App 右上角 **设置 → 「查看诊断日志」右侧开关**。
  - 文件位置：App 沙盒 `Documents/diagnostic_log.txt`，上限 `400` 行 / `64 KB`。
  - 关键标签：`[Route]`、`[Socket]`、`[OpCore]`、`[VideoUI]`、`[VideoDec]`、`[Touch]`、`[Camera]`、`[ListScroll]`、`[ListTouch]`、`[ListUI]`、`[SessionMgr]`。

---

## 3. 之前踩过的坑、排错结论与绝对不能碰的雷区

### 3.1 设备列表滑到底/顶回弹后短暂划不动（已根治，`v1.0.51`）
- **现象**：设备数量较多时，进入再退出控屏，或者在列表页往上/往下拖到底回弹后，会有几秒钟无法上下滑动，但右滑删除、长按弹菜单正常。
- **排错结论**（经 `v1.0.50` 探针日志证实）：
  - 回弹结束后 `UIScrollView` 自身的 `scrollEn=true`、`panEn=true`、`decel=false`，但连续多次纵向滑动被仲裁成 **`pan=failed`**（甚至短暂 `pan=began` 但 `drag=false`，随后 `failed`）。
  - 根因是列表每张卡片上的 **SwiftUI `.simultaneousGesture(DragGesture(minimumDistance: 12))`** 与 `UIScrollViewPanGestureRecognizer` 在边界回弹后的手势图仲裁冲突。
- **最终方案**：移除行级 SwiftUI `DragGesture`，迁入 `CardTouchOverlay` 的原生 UIKit `UIPanGestureRecognizer`，并在 `gestureRecognizerShouldBegin` 中严格仅当 `|vx| > |vy| * 1.3` 时才介入，纵向滑动直接返回 `false` 放行给 `ScrollView`。
- **雷区**：**绝对不要**在 `ScrollView` 设备行上重新添加 SwiftUI `.simultaneousGesture(DragGesture(...))`；也不要把 `.coordinateSpace(name: "deviceList")` 移回 `ScrollView` 外层，更不要把 `RowFrameCache` 改回 `@State`。

### 3.2 窗口 ↔ 全屏切换后画面卡死不动（已根治，`v1.0.38`）
- **现象**：点击被控端有声音（触控已送达），但画面冻结不动，切回小窗也不动。
- **排错结论**：同一个 `AVSampleBufferDisplayLayer` 在主窗口与 `fullScreenCover` 独立 `UIWindow` 之间跨窗口迁移父图层时，会断开 CoreAnimation 渲染服务导致后续帧静默冻结。
- **雷区**：**绝对不要**在 `RemoteSession` 里共享单个 `AVSampleBufferDisplayLayer` 给多个视图。必须保持每个 `TouchVideoUIView` 拥有自己独立的 `AVSampleBufferDisplayLayer`，由 `VideoDecoder.attachDisplayLayer(_:)` 切换输出并重放 GOP 缓冲。

### 3.3 摄像头转发相关雷区（`v1.0.43` – `v1.0.48`）
- **前置歪斜与变形**：部分新款 iPhone 前摄竖屏原生即 `0°`，**不要**写死 `videoRotationAngle = 90` 或写死编码器宽高；必须用 `AVCaptureDevice.RotationCoordinator` 动态对齐，并按 `CVPixelBuffer` 实际宽高创建/重建 `VTCompressionSession`。
- **前摄镜像**：**不要**在推流端开启 `isVideoMirrored = true`（须与 Android Camera2 / VCam HAL 契约一致）。
- **扫码发糊的真正双重原因**：
  1. `v1.0.45` 为迁就外网微信闪光活体把分辨率全局降到了 `480×640` 低码率；
  2. 后摄仅选用 `.builtInWideAngleCamera` 单广角主摄，Pro 系列 iPhone 近距离拍二维码无法触发自动微距对焦（失焦发糊）。
  - **不要**把 `.hd` 档改回单 `.builtInWideAngleCamera` 或 `720p`；同时 `.hd` 下选用 `.builtInTripleCamera` / `.builtInDualWideCamera` 时，**必须**检查 `constituentDevices.first?.deviceType == .builtInUltraWideCamera` 并把 `videoZoomFactor` 设到 `virtualDeviceSwitchOverVideoZoomFactors.first`（钳位在 `minAvailableVideoZoomFactor` 与 `maxAvailableVideoZoomFactor` 之间），否则默认 `1.0` 会变成 `0.5x` 超广角视角。
- **切档/切前后摄尾随停止包**：实时重启 `CameraStreamer` 前必须调用 `stop(sendStopPacket: false)`，防止异步发出的 `reverseVideoStop` 取消刚启动的新流。
- **4K 风险**：Android 接收端 `CamFeed.java` 的 Unix socket 发送缓冲为 `4 << 20`（`4 MB`）：`1080×1920` NV12 单帧约 `3.11 MB` 可顺畅运行，而 `4K`（`2160×3840`）NV12 约 `12.44 MB` 且需纯 Java 循环转 NV12/旋转，会严重掉帧卡死，**不要**盲目将默认档升至 `4K`。
- **静默失败排查与最终根因（`v1.0.55` 定位、`v1.0.56` 修复）**：
  - `v1.0.55 (63)` 日志铁证：连接 `A51`（`<WAN_DOMAIN>:35992`）期间 `MainIn` 正常存活但 **0 条 `CAMERA_DEMAND_EVENT (4)` 到达**，三次切换画质均打印 `hasStreamer=false`；
  - 最终对比 2026-12-30 更新的 Android 端 [ClientStream.java](../Android/Easycontrol/easycontrol/app/src/main/java/top/saymzx/easycontrol/app/client/tools/ClientStream.java#L322) 确认真正根因：**OpCore 服务端新增校验 `CMD_CONFIG (13)` 的 `flags |= 1 << 7`（`0x80`，`isCameraRelayEnabled`）**；iOS 端只发到了 `1 << 6`（麦克风转发），缺少 `1 << 7`，导致服务端判定客户端未启用摄像头转发而不再下发 `CAMERA_DEMAND_EVENT (4)`；
  - `v1.0.56` 已在 [ClientStream.swift](Easycontrol/Sources/Core/Network/ClientStream.swift) 补齐 `if target.isCameraRelayEnabled { flags |= 1 << 7 }` 并记录 `CMD_CONFIG flags=0x...` 日志。
  - **教训 / 规范**：当被控端 OpCore 协议更新后出现“Android 正常、iOS 新旧版本同时失效”时，优先对比 Android 端最新修改的 `ClientStream.java` / `ClientController.java` / `DeviceOperations.java` 协议位，而不是先怀疑 iOS 系统更新。

### 3.4 退出控屏主线程阻塞（已修复，`v1.0.49`）
- **雷区**：`Device.lockOnClose` 默认为 `true`。**不要**在 `@MainActor` 的 `RemoteSession.close()` 中同步调用 `writeToMain(...)`（ADB 模式下可能阻塞等待 `A_OKAY`）或 `MicrophoneRelay.stop()` 中的 `AVAudioEngine.stop()`。

### 3.5 iOS 端下载同名 IPA 缓存坑
- 之前产物固定叫 `Easycontrol-unsigned.ipa`，导致用户从移动端下载两次仍装成旧版 `v1.0.50 (58)`。
- **约定**：以后每次打包和发给用户的下载链接**必须**携带版本号与构建号（`Easycontrol-v<version>-b<build>.ipa`），`.github/workflows/build-ipa.yml` 已自动实现。

### 3.6 桌面文件夹内不显示 App 小图标（已定位并修复，`v1.0.54`）
- **现象**：应用放进 iOS 桌面文件夹后，折叠状态下文件夹缩略图里看不到小图标，点开文件夹才能看到。
- **排错结论**（解包 `Easycontrol-v1.0.53-b61.ipa` 核验）：
  1. `AppIcon.appiconset/Contents.json` 仅配置了单一 `1024×1024`（Single Size），打包产物 `Payload/Easycontrol.app/` 内仅输出 `AppIcon60x60@2x.png`（`120×120`）和 `AppIcon76x76@2x~ipad.png`（`152×152`），**缺失 `20pt / 29pt / 40pt` 与 `60pt@3x`（`180×180`）**；
  2. CI 原先在 `Prepare AppIcon PNG` 步骤用 `sips` 从 `icon.webp` 转出 PNG，编译后 `IHDR` 为 **`color_type=6`（RGBA 带透明通道）**，违反 Apple 图标不透明 RGB 规范，易在 SpringBoard / 侧载工具缩略图渲染时异常。
- **最终方案**：
  - 使用纯 Python 无依赖 SDF 渲染脚本生成 `1024×1024` iOS 27 Liquid Glass 风格全出血不透明 RGB 图标（无预圆角、无白边、无 Alpha；因当次 `image-generator` 服务返回 `503` 容量不足，改用程序化矢量 SDF 渲染并做面积平均高质量降采样）；
  - 改为显式 `All Sizes` `Contents.json` 并提交全部 13 个不透明 RGB PNG（`20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024`）；
  - `build-ipa.yml` 移除 `sips icon.webp` 覆盖逻辑，改为校验所有图标均为 `8-bit RGB (color_type=2)` 并在打包后打印 `CFBundleIcons` 与 `AppIcon*.png` 清单。
- **雷区**：**不要**再在 CI 中用 `sips` 从 `icon.webp` 覆盖 `AppIcon.appiconset`，也不要把图标改成带 Alpha 通道（`RGBA`）或带预裁切圆角的 PNG。
- **真机提示**：若覆盖安装后 SpringBoard 仍缓存旧状态，将图标拖出文件夹再拖回，或卸载重装 / 在主屏幕「自定义」切换一次图标大小即可刷新缓存。

### 3.7 Linux 容器环境踩坑（重启重置 `gh` 软链与登录态）
- **现象**：容器重启/重建后，`gh` 命令提示 `command not found`，`git push` 交互式索要用户名密码。
- **原因**：`/opt/evn/gh/bin/gh` 挂载在宿主机目录得以持久化，但容器层内的 `/usr/local/bin/gh` 软链及 `/root/.config/gh/hosts.yml` 登录态会被清空。
- **恢复方法**：`ln -sf /opt/evn/gh/bin/gh /usr/local/bin/gh`，然后重新执行 `all_proxy="socks5h://<PROXY_HOST>:1088" gh auth login --hostname github.com --git-protocol https --web` 与 `gh auth setup-git`。

### 3.8 Android 端 / 系统层已知限制
- **微信闪光活体**：通过远程前置摄像头 + 锁定 AE/AWB + 提亮屏幕 + `480×640` 低延迟已尽力优化，但是否通过受外网延迟、闪光帧同步及被控端风控影响。
- **桌面级小窗**：iOS 系统限制无法在 App 外桌面层悬浮可交互小窗。
- **Xcode / Actions 平台提示**：`macos-15-intel` 后续可能被 GitHub Actions 逐步弃用（Homebrew 已提示 Intel macOS 不再提供 bottle），若未来构建明显变慢或失败可考虑迁移到 Apple Silicon runner（如 `macos-15` / `macos-latest`）。

---

## 4. 还没做完的待办事项与下一步计划

1. **Linux 新环境依赖检查与收尾（已完成）**：
   - `gh v2.108.0` 已安装至 `/opt/evn/gh` 并软链至 `/usr/local/bin/gh`，已通过 `gh auth login` 授权登录 `hanbyn9844` 并配置 `gh auth setup-git`。
   - 20 个 `brand_*.imageset` 的 CRLF 差异已还原。
   - `v1.0.53`（`06be681`，Run #61 `51141396874`）已打包下载并校验至 `build/Easycontrol-v1.0.53-b61.ipa`。
2. **真机回归验证 `v1.0.54`（及 `v1.0.52` / `v1.0.53`）**：
   - 确认桌面文件夹折叠状态下已正常显示 `天鹰云控` 新版 iOS 27 Liquid Glass 小图标；
   - 设备卡片上 `192.168.100.205:35992` 等三位网段地址是否完整不截断；
   - 设置页「允许横屏旋转」关闭后，全局横握手机（主页与控屏页）是否均锁定竖屏、开启后是否恢复横竖屏；
   - 确认 `v1.0.48` 的 `1080p` + 后摄自动微距在实际扫码场景的清晰度表现。
3. **可选清理（不急，待稳定后再做）**：
   - `MainView.swift` 中的 `ScrollViewTouchProbe` 诊断探针目前仍保留（仅 `AppLogger.isEnabled` 为 `true` 时输出日志，平时无日志开销）。确认滚动问题彻底稳定后，可选择保留作后续排障工具或移除以简化代码。
   - 若 GitHub Actions Intel runner (`macos-15-intel`) 安装 `xcodegen` 再次过慢（曾耗时 17 分钟），可评估切换至 Apple Silicon macOS runner 并验证 Xcode 26 可用性。

---

## 5. 同目录下的 Android 参考目录声明

- **路径**：`/workspace/IOS/Android`（与 `/workspace/IOS/Easycontrol_IOS` 位于同一父目录 `/workspace/IOS` 下）。
- **用途**：该目录为 **Easycontrol Android 端源码（含控制端 App 与被控端 `server`）**，仅作为**协议、行为契约与实现参考**（例如控制包格式、反向视频流 `type 10/11`、相机旋转/镜像 HAL 契约、`CamFeed` / `ReverseVideoDecode` 缓冲区与色彩归一化逻辑等）。
- **约束**：除非用户明确要求修改 Android 端，否则开发与打包 iOS 版本时**仅修改 `/workspace/IOS/Easycontrol_IOS`**，不要擅自改动 `/workspace/IOS/Android`。
- **常用参考文件**：
  - `/workspace/IOS/Android/Easycontrol/easycontrol/app/src/main/java/top/saymzx/easycontrol/app/client/camera/CameraStreamer.java`
  - `/workspace/IOS/Android/Easycontrol/easycontrol/server/src/main/java/top/saymzx/easycontrol/server/helper/CamFeed.java`
  - `/workspace/IOS/Android/Easycontrol/easycontrol/server/src/main/java/top/saymzx/easycontrol/server/helper/ReverseVideoDecode.java`
