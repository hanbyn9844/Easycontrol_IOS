# 更新记录 (Changelog)

## v1.0.57 (2026-12-30)
- **摄像头转发新增「均衡 (720p · 高清流畅)」中间档**（[Device.swift](Easycontrol/Sources/Models/Device.swift)、[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)）：
  - 画质档位扩展为三档：`超清 (1080p · 扫码微距)` → `均衡 (720p · 高清流畅)` → `极速 (480p · 低延迟活体)`，控屏菜单 `···` 与设备编辑页均支持三档循环切换；
  - `均衡 (720p)` 采用 `H.264 Baseline` 编码、自适应码流 `[1.5M, 2.5M, 4M, 6M]`（流畅模式 `[1.0M, 1.5M, 2.5M, 3.5M]`）、发送队列上限 `4` 帧，后摄同样启用复合虚拟相机与 `1x` 自动微距对焦。

## v1.0.56 (2026-12-30)
- **修复 OpCore 模式下摄像头按需转发不触发的问题**（[ClientStream.swift](Easycontrol/Sources/Core/Network/ClientStream.swift)）：
  - 对齐 Android 端最新 `ClientStream.java`（2026-12-30）协议变更，在 `CMD_CONFIG (13)` 的 `flags` 中补上 **`1 << 7`（`0x80`，`isCameraRelayEnabled`）** 标志位，并记录 `flags` 十六进制日志；
  - 此前因缺失该标志位，被控端 OpCore 服务端判定客户端未启用摄像头转发，导致不再下发 `CAMERA_DEMAND_EVENT (4)`，新旧 iOS 版本均出现黑屏无画面。

## v1.0.55 (2026-12-29)
- **补齐摄像头转发全链路诊断日志**（[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)）：
  - 在 `MainIn` 记录 `CAMERA_DEMAND_EVENT` 与 `REQUEST_SYNC_EVENT`；
  - 在 `handleCameraDemand` / `toggleCameraQuality` 记录开关状态、当前画质与活跃推流实例；
  - 在 `CameraStreamer` 全面补齐相机权限、设备选择、输入/输出添加、会话 `runtimeError` / 中断、`VTCompressionSessionCreate`、编码回调错误、`SPS/PPS` 首包、首帧、每 2 秒发送/丢帧统计以及 `writeToMain` 异常日志，彻底消除静默吞错。

## v1.0.54 (2026-12-23)
- **修复应用图标在桌面文件夹内不显示小图标的问题**（[AppIcon.appiconset](Easycontrol/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json)、[build-ipa.yml](.github/workflows/build-ipa.yml)）：
  - 原先仅配置单一 `1024×1024` 槽位（Single Size），且由 CI 通过 `sips` 从 `icon.webp` 转出带透明通道（RGBA，`color_type=6`）的 PNG，导致打包产物缺失 `20pt / 29pt / 40pt` 等小尺寸与 `60pt@3x`；
  - 改为显式全尺寸 `All Sizes` 槽位（覆盖 iPhone / iPad 的 `20`、`29`、`40`、`60`、`76`、`83.5` 与 `1024`），全部导出为 **8-bit 不透明 RGB（无 Alpha 通道，`color_type=2`）**；
  - 移除 CI 中用 `icon.webp` 覆盖图标的步骤，改为强校验所有图标文件存在且均为不透明 RGB，并在打包后输出 `CFBundleIcons` 与产物内 `AppIcon*.png` 清单。
- **应用图标美化为 iOS 27 Liquid Glass 风格**：保留双手机叠层远控辨识元素，采用蔚蓝至深靛蓝渐变背景、半透明青蓝磨砂后机与珍珠白液态玻璃前机（灵动岛 + 蓝光控制圆点），高对比度且在小尺寸文件夹缩略图下依然清晰锐利。

## v1.0.53 (2026-12-22)
- **版本号升级与重新打包**：升级版本号至 `v1.0.53`，基于 Linux 环境通过 GitHub Actions 重新构建无签名 IPA。

## v1.0.52 (2026-12-22)
- **加宽设备卡片 IP 地址显示区域**（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：移除多余占位 `Spacer()`、适当收紧卡片水平内边距与拖拽手柄宽度，并为地址文本提升 `layoutPriority`，让 `192.168.100.205:35992` 等三位网段地址完整显示。
- **「允许横屏旋转」改为应用全局横竖屏开关**（[EasycontrolApp.swift](Easycontrol/Sources/EasycontrolApp.swift)、[AppSettings.swift](Easycontrol/Sources/Models/AppSettings.swift)、[RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift)、[SettingsView.swift](Easycontrol/Sources/Views/SettingsView.swift)、[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)）：应用启动及切换开关时立即同步全局方向掩码（关闭锁定竖屏、开启允许横竖屏），控屏页退出时按当前开关状态恢复方向。
- **打包产物默认携带版本号与构建号**（[build-ipa.yml](.github/workflows/build-ipa.yml)）：GitHub Actions 自动生成 `Easycontrol-v<version>-b<build>.ipa`。

## v1.0.51 (2026-12-22)
- **移除滚动列表内 SwiftUI `DragGesture`，改为原生 UIKit 水平轻扫识别并增强滚动诊断**（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：
  - 根据诊断日志定位到列表滑到底/顶回弹后，多次垂直滑动被 SwiftUI 手势图与 `UIScrollViewPanGestureRecognizer` 的仲裁直接拦截为 `pan=failed`（而右滑、长按正常）；
  - 将每张设备卡片上的 `.simultaneousGesture(DragGesture(minimumDistance: 12))` 迁入 `CardTouchOverlay` 的原生 `UIPanGestureRecognizer` 中，通过 `gestureRecognizerShouldBegin` 严格仅在横向滑动（`|vx| > |vy| * 1.3`）时介入，垂直滑动直接快速让步不参与 `UIScrollView` 竞争，并完整处理 `.cancelled/.failed` 状态清理；
  - 若极端情况下仍出现 `pan=failed`，诊断探针会进一步输出 `UIScrollView` 代理及完整手势链状态。

## v1.0.50 (2026-12-22)
- **新增设备列表触摸与滚动诊断日志（仅开启诊断日志时记录）**（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：
  - 在设备列表 `ScrollView` 上挂载无侵入旁路探针 `ScrollViewTouchProbe`，在开启诊断日志时记录 `UIScrollView` 属性、`contentOffset` 边界、`panGestureRecognizer` 状态、列表触摸按下/滑动/抬起/取消及当前抢占手势的识别器列表，以及卡片点击/长按/横滑/拖拽排序与全屏进出边界日志，用于精准定位拖到底/顶后短暂无法上下滑动的底层原因。

## v1.0.49 (2026-12-21)
- **修复设备数量较多时进入再退出控屏后列表页短暂划不动的问题**（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[MicrophoneRelay.swift](Easycontrol/Sources/Core/Media/MicrophoneRelay.swift)、[RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift)）：
  - **消除设备列表整表重复重绘与 Preference 反馈循环**：将设备列表 `VStack` 改为按需渲染的 `LazyVStack`，把行坐标空间 `.coordinateSpace(name: "deviceList")` 移入列表内容层使滚动不再触发行框测量，并将行位置缓存由 `@State` 改为引用容器 `RowFrameCache`（仅在长按拖拽排序时按需插值计算屏幕外行位置），同时拆分 `MinimizedSessionsBar` / `FloatingWindowsHost` / `SessionOverlayAndFullscreenHost` 隔离 `SessionManager` 状态订阅，避免进出控屏时全量刷新大量 Liquid Glass 设备卡片与手势覆层；
  - **退出会话与音频清理移出主线程**：将 `RemoteSession.close()` 中的关闭锁屏/亮屏控制包发送与 Socket/ADB 连接关闭、以及 `MicrophoneRelay.stop()` 中的 `AVAudioEngine.stop()` 移至后台队列异步执行，并在全屏退场方向未变化时跳过冗余窗口方向重排，保证退出返回列表即刻可顺滑滚动。

## v1.0.48 (2026-12-14)
- **摄像头转发升级至 1080p 超清并支持后置自动微距对焦**（[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)、[Device.swift](Easycontrol/Sources/Models/Device.swift)）：
  - **分辨率与编码大幅提质**：超清模式从 `720p` 升级为 `1080p`（`.hd1920x1080`），编码切换为 `H.264 High Profile`（保留零 B 帧低延迟）与 `2.5~10 Mbps` 自适应码流（起跑 `6M`），并放宽关键帧发送缓冲避免误降码率，精细二维码边缘与文字大幅锐化；
  - **启用后置复合镜头自动微距（Auto Macro）**：后摄超清模式优先选用三摄/双广角复合虚拟相机并对齐 `1x` 焦距（`virtualDeviceSwitchOverVideoZoomFactors`），同时解除近景对焦限制与平滑对焦拖影；近距离扫描电脑或手机屏幕二维码时可自动切换超广角微距对焦，彻底解决 `720p` 单广角镜近拍失焦发糊的问题。

## v1.0.47 (2026-12-14)
- **恢复摄像头转发默认「高清 (720p)」并新增画质清晰度切换开关**（[Device.swift](Easycontrol/Sources/Models/Device.swift)、[DeviceDetailView.swift](Easycontrol/Sources/Views/DeviceDetailView.swift)、[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)）：
  - **默认恢复 720p 高清画质（扫码清晰）**：默认切换为 `高清 (720p · 扫码清晰)`，使用 `1280×720`、`1.5~6 Mbps`（起跑 `4M`）及连续自动对焦/自动曝光白平衡，解决先前为外网闪光活体调低到 `480p` 后导致扫描二维码模糊的问题；
  - **保留极速低延迟档并支持双入口一键切换**：可在 **设备编辑 → 摄像头转发画质** 预设，也可以在控屏时直接从 **浮球 / 小窗 `···` 控制菜单** 一键实时切换 `高清 (720p)` / `极速 (480p · 低延迟活体)`，切换后无需断开重连，仅重载相机流即时生效。

## v1.0.46 (2026-12-10)
- **全面升级远程文件管理与自动 Root 提权支持**（[RemoteFilesView.swift](Easycontrol/Sources/Views/RemoteFilesView.swift)、[RemoteFileSheets.swift](Easycontrol/Sources/Views/RemoteFileSheets.swift)、[DeviceOperations.swift](Easycontrol/Sources/Core/Network/DeviceOperations.swift)、[AdbClient.swift](Easycontrol/Sources/Core/Network/AdbClient.swift)）：
  - **自动探测并启用 Root 权限**：打开文件浏览时自动检测 `uid=0`（`adb root`）、`su -c` / `su 0`（Magisk / KernelSU）及 OpCore 特权访问能力；支持在右上角权限徽章切换 Root/普通模式或重新探测，使用 Root 权限可直接浏览并读写 `/data`、`/data/data`、`/data/adb`、`/system` 等受保护目录并完整展示权限与修改时间；
  - **新增底部常用工具栏**：支持 **上一级、新建（文件夹 / 空白文件）、上传到当前目录（支持多选）、粘贴（复制 / 移动剪切板）、多选（全选 / 复制 / 移动 / 批量保存 / 删除确认）、刷新**；
  - **完善浏览与编辑体验**：新增常用目录快捷跳转栏、可手动输入路径直达、当前挂载剩余空间显示、排序（名称/大小/时间+升降序）与隐藏文件开关、本地过滤 + 子目录深度递归搜索、单项 `···` 与长按上下文菜单（**预览、内置文本编辑器直接修改并写回远端、下载分享、重命名、复制、移动、`chmod` 权限修改、复制路径、属性详情**）。

## v1.0.45 (2026-12-10)
- **进一步优化外网远程微信人脸核验（`CameraStreamer.swift`）**：
  - **切换为 `480×640`（`3:4` 竖屏）`30fps` + 低延迟码流阶梯（`450K~1.5M`，起跑 `1.05M`）**：匹配微信竖屏人脸核验 3:4 视野避免被 VCam HAL 中心裁剪掉下巴/额头，同时将外网上行带宽与被控端纯 Java NV12 解码耗时降低 3~6 倍，消除 `ReverseVideoDecode` 队列积压丢帧导致的闪色不同步；
  - **同步锁定曝光（AE）与白平衡（AWB）+ 转发期自动提亮 iPhone 屏幕**：前摄开启后自动拉高屏幕亮度至 `100%`（关闭相机后自动恢复），等待环境光收敛后同时锁定 AWB 与 AE，防止强闪白/闪彩时相机自动压暗曝光、中和色偏；
  - **透传源像素色彩矩阵与 Primaries/Transfer 至 H.264 VUI**：确保 Android 解码端精准还原 Full-Range BT.601 色彩幅值。

## v1.0.44 (2026-12-10)
- **针对远程微信「打光活体 / 人脸检测」优化摄像头转发链路**（[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)）：
  - **锁定白平衡（AWB Lock）保留屏幕闪色偏**：开播后等待环境白平衡收敛（最长 `2s` 兜底）即自动锁定 `whiteBalanceMode = .locked`，防止 iPhone 连续自动白平衡把屏幕红/绿/蓝闪光造成的人脸真实色偏主动抵消，避免微信验活判定「未检测到闪色响应」；
  - **前置摄像头取消硬编码镜像以对齐 Android 相机 HAL 契约**：与 Android 端原版客户端保持一致（`isVideoMirrored = false`），避免前置镜像导致左右脸光照及动作方向反转；
  - **外网弱网自适应码率与参考链保护（Need-IDR 门控）**：起始码率下调为自适应 `2Mbps`（阶梯 `500K / 1M / 2M / 4M`），发生丢帧拥塞时立即降档、丢弃残缺 P 帧并限频请求 IDR（`1s` 关键帧间隔），防止外网转发出现花屏或丢掉关键闪光帧；在硬件支持时优先开启更高帧率（最高 `60fps`）以捕捉快速闪光变化。

## v1.0.43 (2026-12-10)
- **修复前置摄像头转发时画面向左歪斜及拉伸变形的问题**（[CameraStreamer.swift](Easycontrol/Sources/Core/Media/CameraStreamer.swift)）：
  - **动态匹配硬件传感器方向**：移除原先写死的 `videoRotationAngle = 90`（部分新款 iPhone 前置摄像头竖屏原生即 `0°`，强行再转 `90°` 会导致画面倒向左侧），改用 `AVCaptureDevice.RotationCoordinator.videoRotationAngleForHorizonLevelCapture` 自动对齐当前前后摄传感器朝向，并实时监听设备旋转；
  - **按真实像素帧尺寸配置编码器**：移除先验写死的 `720×1280` 编码器初始化，改为在首帧到达时按 `CVPixelBuffer` 实际宽高创建（及横竖屏切换时自动重建）`VTCompressionSession`，彻底避免宽高倒置造成的画面拉伸变形，并保证相机流配置包不会被拥塞丢弃。

## v1.0.42 (2026-12-03)
- **修复「旋转被控端」失效或无响应的问题**（[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[DeviceOperations.swift](Easycontrol/Sources/Core/Network/DeviceOperations.swift)）：
  - **常规镜像模式补强**：发送协议旋转指令 `rotateEvent()` 后，若被控端因自身开启“系统自动旋转”被重力传感器立即拉回或因 Android 14+ 反射兼容性未生效，自动通过 ADB 执行 `settings put system accelerometer_rotation 0; wm user-rotation lock <0|1>` 强制切换横竖屏；
  - **分离应用投屏独立旋转**：针对单应用虚拟屏无法通过物理屏幕旋转指令横竖切换的问题，发送交换宽高分辨率事件（`changeResolution`），实现单独将分离应用切换为横屏/竖屏；
  - 若当前前台应用本身锁死竖屏（如桌面、部分社交页面），会弹出 Toast 提示说明原因并记录诊断日志，不再静默无反应。

## v1.0.41 (2026-12-03)
- **小窗 `···` 菜单直接弹出完整浮球功能面板**（[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)、[RemoteOverlayComponents.swift](Easycontrol/Sources/Views/RemoteOverlayComponents.swift)、[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：
  - 点击小窗右上角 `···` 不再只显示系统简版菜单，而是直接弹出与全屏一致的毛玻璃控制面板：支持 **全屏显示、最小化、随屏旋转、导航栏、背光开关、旋转被控端、输入文本（吸附键盘）、电源按键、分离当前应用投屏、断开连接** 以及多设备会话切换；
  - 小窗内同步显示操作 Toast 提示，并记忆小窗拖拽/缩放后的位置。
- **修复分离投屏后悬浮球停留在右中且难以拖动的问题**（[RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift)）：
  - 贴边收起为竖条状态时扩展为实际 `46×60pt` 隐形触控热区，告别 `12pt` 窄边热区难抓拖的问题，同时在屏幕旋转或尺寸变化时自动贴边校准；
  - 分离应用投屏自动继承原设备（及最近一次）的悬浮球位置与贴边偏好，并在会话内及全局持久保存拖动结果，不再固定重置到右侧中间。

## v1.0.40 (2026-12-03)
- **优化主页设备列表长按拖动排序体验**（[MainView.swift](Easycontrol/Sources/Views/MainView.swift)）：
  - **彻底消除拖动卡片「回弹脱离手指」问题**：改用拖拽期间虚拟槽位偏移机制（拖动中不再实时重排底层数组，且将 `.scaleEffect` 移到 `.offset` 之前），使被拖动的卡片全程 1:1 紧贴手指移动，仅由被挤开的相邻卡片平滑滑入空位，松手后再无缝落地提交排序；
  - **收紧挤动触发时机至完全重合**：移除了原先提前 `6pt` 的触发偏移，改为拖到与目标卡片中心重合（`draggedMidY` 越过目标槽位中心）时才触发挤动与触觉反馈，避免刚碰到邻卡边缘就过早触发让位。

## v1.0.39 (2026-12-03)
- **新增「切后台保留连接」后台保活机制（默认 5 分钟）**：
  - 新增 [BackgroundKeepAlive.swift](Easycontrol/Sources/Models/BackgroundKeepAlive.swift) 并在 [Info.plist](Easycontrol/Info.plist) 开启 `audio` 后台模式：当有设备处于连接状态切入后台时，自动通过 `beginBackgroundTask` 与混音静音保活通道维持 Socket 不断线，回到前台即刻继续控制并刷新最新画面（不打断微信/音乐声音，超时后自动结束保活不耗电）；
  - 在 [SettingsView.swift](Easycontrol/Sources/Views/SettingsView.swift) 新增 **「切后台保留连接」** 选项（`关闭 / 3 分钟 / 5 分钟 / 10 分钟`）。
- **修复内网模式下「分离当前应用投屏」报错未配置内网地址**：
  - 修复 [Device.swift](Easycontrol/Sources/Models/Device.swift) 中 `applyingEndpoint(...)` 在锁死内网路线时把 `lanAddress` 清空，导致后续 `DeviceOperations`（含分离应用探测 `focusedPackage` 与内网直连品牌识别）误报「该设备未配置内网地址」的问题。
- **优化吸附键盘输入条按钮排版**：
  - 将「清空」按钮移至输入框右下角（[RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift)），文本模式下底部收敛为紧凑的 `[⌫] [⏎] [逐键] [发送]` 单行排列，彻底消除按钮拥挤与文字换行。

## v1.0.38 (2026-12-02)
- **彻底解决窗口 ↔ 全屏来回切换后画面卡死不动问题**（[VideoSurfaceView.swift](Easycontrol/Sources/Views/VideoSurfaceView.swift)、[VideoDecoder.swift](Easycontrol/Sources/Core/Media/VideoDecoder.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)）：
  - **定位根因**：此前由日志确认触控实际已送达被控端（有点击声音），真正卡死的是渲染层——同一个 `AVSampleBufferDisplayLayer` 在主窗口和小窗/全屏弹窗（`fullScreenCover` 独立 `UIWindow`）之间跨窗口迁移父图层时，会断开 CoreAnimation 渲染服务导致后续帧静默冻结；
  - **修复方案**：改为每个 `TouchVideoUIView` 永久持有各自独立的 `AVSampleBufferDisplayLayer`（永不跨窗口迁移），`VideoDecoder` 新增当前 GOP 帧缓存与 `attachDisplayLayer(_:)`：窗口与全屏切换时直接把解码输出切换并冲刷到新视图自己的渲染图层，无缝重放最近一个关键帧以来的序列，画面零卡顿、自由来回切换均流畅实时刷新。

## v1.0.37 (2026-12-02)
- **收紧全屏悬浮球手势作用域 & 补充触控事件诊断日志**：
  - 将 [RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift) 悬浮球 `.highPriorityGesture(DragGesture(minimumDistance: 0))` 移到 `.position(...)` 之前，确保手势识别区严格限定在悬浮球本身而不扩及整屏容器；
  - 在 [VideoSurfaceView.swift](Easycontrol/Sources/Views/VideoSurfaceView.swift) 与 [SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift) 增加 `[VideoUI]` / `[Touch]` / `[SessionMgr]` 前序诊断日志，精确定位窗口切换全屏后的触控接收状态。

## v1.0.36 (2026-12-02)
- **修复窗口模式切换至全屏模式后触摸失效问题**（[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)、[VideoSurfaceView.swift](Easycontrol/Sources/Views/VideoSurfaceView.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift)）：
  - 在小窗 `···` 菜单触发全屏/最小化/关闭前留出 `0.12~0.14s` 菜单收起缓冲，避免 iOS `UIMenu` 销毁动画与 `fullScreenCover` 弹窗动画并发导致新窗口触控响应链路卡死；
  - 新增 `VideoSurfaceView.dismantleUIView`、`willMove(toWindow: nil)` 与 `RemoteSession.releaseAllPointers()`，切窗/退窗前主动释放所有未抬起的触控指针，防止安卓端残留按下状态锁死触屏。

## v1.0.35 (2026-12-02)
- **小窗最小化按原状态恢复 + 记忆窗口尺寸**（[SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift)、[RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift)、[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)）：
  - 从小窗菜单最小化到顶部胶囊栏后，再次点击胶囊恢复时自动恢复回悬浮小窗模式（从全屏最小化则仍恢复回全屏，小窗菜单「全屏显示」可随时切入全屏）；
  - 缩放或捏合小窗后自动保存设备专属及全局默认窗口宽度，后续每次进入窗口模式都会自动套用上次调整的尺寸。

## v1.0.34 (2026-12-02)
- **小窗极简标题菜单 & 外缘微透缩放弯弧优化**（[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)）：
  - 将原先并排的「最小化 / 全屏 / 断开」三个小按钮收起为右上角单个 `···` 原生玻璃菜单，彻底防止缩到最小时误触并释放更多设备名称展示空间；
  - 将左右下角缩放弯弧外移至窗体外缘（不再遮挡被控端底部导航栏），并调整顶部小白条与弯弧线宽为更纤细、透明度更高的质感。

## v1.0.33 (2026-12-02)
- **修复窗口最小化无响应问题**：
  - 修复 [SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift) 修改子会话 `isWindowed / isMinimized` 状态时未触发 `objectWillChange.send()` 导致顶部最小化胶囊栏与悬浮窗列表不刷新的 Bug，并将拖动手势限制在标题抓手区避免拦截右上角按钮点击。
- **窗口栏 iOS 化与双下角弧形缩放美化**（[FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift)）：
  - 顶部新增 iOS 风格白色拖动小横条（Grabber）；
  - 紧凑化右上角 `— / □ / ×` 按钮组并换用经典方框（`square`）最大化图标，大幅释放左侧设备名空间，缩到最窄也能清晰显示设备名称；
  - 去掉右下角箭头图标，改为左下角 + 右下角双侧贴合圆角的高亮弯弧缩放条（`CurvedCornerGrip`），左右下角均可顺滑跟手调整窗口大小。

## v1.0.32 (2026-12-02)
- **新增 VMOS 风格「应用内多窗口 / 自由缩放小窗」模式**：
  - 新增 [FloatingWindowOverlay.swift](Easycontrol/Sources/Views/FloatingWindowOverlay.swift) 与 [SessionManager.swift](Easycontrol/Sources/Core/Client/SessionManager.swift) 窗口化调度，支持多台设备或分离应用同屏多窗悬浮运行；
  - 支持拖拽标题栏自由移动位置、双指捏合或拖拽右下角把手**任意比例放大缩小窗口**、点击窗口自动置顶层级，窗口内支持直接触控与可选底栏三键，并可随时一键全屏 / 收起 / 断开；
  - 在 [DeviceDetailView.swift](Easycontrol/Sources/Views/DeviceDetailView.swift) 机器设置中新增「窗口模式启动」开关，在全屏浮窗菜单中也加入「窗口模式」快捷入口。
- **浮窗菜单分组重构与视觉美化**：
  - 将 [RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift) 浮窗菜单按「视图与窗口」「设备控制」「分离当前应用投屏」「断开连接」整齐分组，彻底消除孤立按钮留白。
- **修复实时键盘重复输入（`22` 变 `2222`）并升级为键盘吸附输入栏**：
  - 修复 [RemoteSession.swift](Easycontrol/Sources/Core/Client/RemoteSession.swift) 中 `forceKeyEvents` 模式下发送完按键后又落入剪贴板粘贴导致字符双倍输入的 Bug；
  - 将输入控制由占满半屏的独立弹窗改为直接吸附在 iPhone 键盘顶部的紧凑液态玻璃输入栏，无多余黑色留白且不遮挡被控端上半屏画面。

## v1.0.31 (2026-12-02)
- **主题模式同步生效全界面与设置页**：
  - 在 [MainView.swift](Easycontrol/Sources/Views/MainView.swift)、[SettingsView.swift](Easycontrol/Sources/Views/SettingsView.swift) 与 [RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift) 的所有弹窗/设置页补充 `.preferredColorScheme`，并在 [AppSettings.swift](Easycontrol/Sources/Models/AppSettings.swift) 中递归同步窗口与所有弹出视图控制器的 `overrideUserInterfaceStyle`，解决切换主题后设置页仍保持暗色的问题。
- **浮窗快捷开关体验优化**：
  - 「随屏旋转」「导航栏」「背光开关」统一采用高亮颜色与图标变化区分开关状态（去掉多余的「:开/:关」后缀文字），且点击后不关闭浮窗，方便直接观察画面实时变化。
- **全新输入控制面板（支持锁屏实时键传）**：
  - 精简提示文本至大号液态玻璃输入框内部占位符，自动聚焦弹起键盘；
  - 拆分为「文本发送」（支持中文剪贴板粘贴与保留「逐键输入」按钮）与「实时键盘（密码/锁屏）」双模式——开启实时键盘后，iPhone 键盘的每次按键、退格及回车都会即时直传被控端（适合黑屏/锁屏盲输密码并回车解锁），底部并常驻「退格 / 回车 / 清空」快捷按键栏。
- **直连模式 `build.prop` 品牌/型号补充探测**：
  - 当 OpCore `capabilities` 与 ADB 辅助端口均未返回品牌时，额外尝试直接读取 `/vendor/build.prop`、`/system/build.prop` 等系统属性解析 `SM-` 型号（如 `SM-G981N`）与三星制造商信息，并记录完整 `[Brand]` 诊断日志。

## v1.0.30 (2026-12-02)
- **彻底修复控制界面旋转锁定与浮窗旋转开关**：
  - 在 [EasycontrolApp.swift](Easycontrol/Sources/EasycontrolApp.swift) 引入 `AppDelegate` + `OrientationManager`，真正接管窗口级方向限制：当设置中「自动旋转控制界面」关闭时，控制界面严格锁定竖屏，不再因横握 iPhone 导致画面跟着横屏或触发横向分辨率自适应；开启时才允许横竖屏随画面/手机旋转。
  - 优化 [RemoteControlView.swift](Easycontrol/Sources/Views/RemoteControlView.swift) 浮窗菜单：新增「随屏旋转: 开/关」快捷开关（可直接控制界面是否随屏旋转），并将原「旋转屏幕」明确为「旋转被控端」（向安卓端发送手动旋屏指令）。
- **新增外观主题设置（跟随手机 / 黑夜模式 / 白天模式）**：
  - 在 [AppSettings.swift](Easycontrol/Sources/Models/AppSettings.swift) 与 [SettingsView.swift](Easycontrol/Sources/Views/SettingsView.swift) 新增「外观主题」选项，同时应用 SwiftUI `.preferredColorScheme` 与全窗口 `overrideUserInterfaceStyle` 即时切换。
- **增强 LineageOS 等第三方系统品牌图标识别**：
  - 扩展 [DeviceOperations.swift](Easycontrol/Sources/Core/Network/DeviceOperations.swift)、[ClientStream.swift](Easycontrol/Sources/Core/Network/ClientStream.swift) 与 [Theme.swift](Easycontrol/Sources/Models/Theme.swift)，综合读取 OpCore `capabilities`（`brand/manufacturer/model`）及多组系统属性（`ro.product.brand`、`manufacturer`、`vendor.brand`、`odm.brand`、`SM-` 型号前缀等），解决三星 LineageOS 连接后未显示品牌图标的问题。

## v1.0.29 (2026-12-02)
- **无限左拉删除 + 渐强持续触感反馈（仿 Gmail 丝滑左滑手感）**：
  - 取消 [MainView.swift](Easycontrol/Sources/Views/MainView.swift) 原先 `-155pt` 左滑硬限位，改为无阻尼无限跟手左拉，红色液态玻璃删除条随拉动宽度同步延展铺满；
  - 新增分级触感与操作区间：
    - `-36pt ~ -150pt`：松手停靠显示「删除」按钮（轻震提示）；
    - `-150pt ~ -250pt`：切换「松手确认」，拉动过程中 `CoreHaptics` 持续振动强度从 `28%` 渐强至 `100%`，松手弹出删除确认框；
    - `-250pt` 及以上：强震锁档并切换「直接删除」，松手即刻删除设备无需二次弹窗。
  - 在 [HapticFeedback.swift](Easycontrol/Sources/Models/HapticFeedback.swift) 中基于 `CHHapticAdvancedPatternPlayer` 实现连续动态强度/锐度调制及安全停止机制。

## v1.0.28 (2026-12-02)
- **修复左滑手势坐标系漂移导致深拉阈值与震动未触发的问题**：
  - [MainView.swift](Easycontrol/Sources/Views/MainView.swift) 中左滑 `DragGesture` 原先采用默认 `.local` 坐标系且挂在 `.offset(x: totalSwipeX)` 之后，卡片随手指左移时原点同步左移导致 `translation.width` 缩水/震荡、难以稳定穿过深拉阈值；现改用 `.global` 全局坐标系实现稳定 1:1 跟手，并将深拉阈值统一调优为 `-100pt`（左滑露出「删除」按钮时轻震，拉至「松手删除」时重震）。
  - 完善 [HapticFeedback.swift](Easycontrol/Sources/Models/HapticFeedback.swift) 的 `CoreHaptics` / `UIImpactFeedbackGenerator` 调用日志，方便确认触感触发状态。

## v1.0.27 (2026-12-02)
- **接入 CoreHaptics 底层触感引擎修复左滑与拖动无振动问题**：
  - 新增 [HapticFeedback.swift](Easycontrol/Sources/Models/HapticFeedback.swift)，在滑动/长按手势开始时提前预热 `CHHapticEngine`，达到左滑深拉 `-105pt` 阈值、长按弹窗及拖动换位时直接通过 `CoreHaptics` 瞬态触感事件触发振动，并在不支持或受限时回退至绑定当前 `UIWindow` 的 `UIImpactFeedbackGenerator(style:view:)`。

## v1.0.26 (2026-12-02)
- **彻底修复 ADB 流读取超 64KB 时的 `Data.subdata` 越界闪崩**（小米 `206` 连接崩溃根因）：
  - 在 [AdbClient.swift](Easycontrol/Sources/Core/Network/AdbClient.swift) 的 `AdbStream.readExact` 中，原先 `buffer.removeFirst(readOffset)` 会使 `Data.startIndex` 向前偏移且不归零，导致下一帧调用 `buffer.subdata(in: 0..<4)` 时因下标小于 `startIndex` 触发 Swift 运行时 `SIGTRAP` 崩溃；
  - 现统一按 `startIndex + readOffset` 切片并在消费超过 `64KB` 后通过 `subdata` 生成新缓冲归零 `startIndex`，同步加固 `readAllUntilClose`、`write`、`pushFile` 与 [DeviceOperations.swift](Easycontrol/Sources/Core/Network/DeviceOperations.swift) 的切片索引计算。
- **优化左滑深拉震动触发机制**：
  - 将 [MainView.swift](Easycontrol/Sources/Views/MainView.swift) 临时 `UIImpactFeedbackGenerator` 实例替换为 SwiftUI 原生 `.sensoryFeedback(.impact(weight: .heavy, intensity: 1.0), trigger:)`，避免手势帧内创建即释放导致 Taptic Engine 未就绪。

## v1.0.25 (2026-12-02)
- **修复左滑删除按钮与卡片重叠 & 增强深拉震动提示**：
  - 严格按卡片滑出宽度裁剪右侧红色「删除」按钮并固定 8pt 间距，彻底消除按钮边缘穿插在卡片下方的问题；
  - 将深拉确认阈值优化为 `-105pt`，滑过阈值即刻触发强震动并切换为「松手删除」视觉提示，松手弹出确认框。
- **底层崩溃信号捕获 + 细化视频帧日志**：
  - 新增 `CrashSignalHandler`（`SIGABRT / SIGSEGV / SIGBUS / SIGILL / SIGTRAP` 原生信号堆栈落盘），并将 `VideoIn / VideoDec` 帧日志扩展至前 10~12 帧，精准捕获小米连接闪崩瞬间调用栈。

## v1.0.24 (2026-12-02)
- **左滑深拉删除确认与全路径删除防误触弹窗**：
  - 左滑设备卡片幅度较大时（红色「删除」按钮随手指拉伸并触发震动提示），松手直接弹出删除确认框；点击左滑「删除」或长按弹出菜单「删除」也统一弹出二次确认弹窗，防止误删设备。

## v1.0.23 (2026-12-02)
- **左滑菜单精简与设备卡片紧凑排版**：
  - 左滑设备卡片仅保留红色液态玻璃「删除」按钮，取消多余的「设置」按钮避免重叠拥挤。
  - 将 `直连 / ADB` 与摄像头/麦克风小图标恢复至地址行前后；地址栏改为单行精准展示：选择「仅内网 / 仅外网」时显示对应地址，选择「自动」时优先显示最后一次连接成功的地址（未连接过则默认显示外网地址）。

## v1.0.22 (2026-12-02)
- **设备卡片地址清晰排版（上下双排）**：
  - 将「直连 / ADB」标签与摄像头/麦克风小图标上移到设备名称行，腾出整行宽度展示完整地址与端口；
  - 同时配置了内网与外网且处于「自动」模式时，自动以绿色 `[内]` 与蓝色 `[外]` 上下两排完整显示两条地址及端口，彻底解决单行拼接被中间截断的问题；切换「仅内网 / 仅外网」时自动收敛为单行显示。
- 包含 `v1.0.21` 的 `AudioDecoder` Release 模式下 ARC 悬空指针闪崩修复。

## v1.0.21 (2026-12-02)
- **定位并修复小米设备闪崩（`EXC_BAD_ACCESS`）根本原因**：
  - 修复 `AudioDecoder.decodeAAC` 在 Release（`-O`）编译优化下，`InputBox` 通过 `Unmanaged.passUnretained` 传入 `AudioConverterFillComplexBuffer` 后被 ARC 提前释放并回收原始缓冲区、导致首个音频帧解码时直接访问悬空指针闪退的致命问题，改为 `Unmanaged.passRetained` + `defer { release() }` 严格锁定生命周期。

## v1.0.20 (2026-12-01)
- **真正跟手的设备列表长按排序 + 玻璃左滑操作栏**：重构设备列表为实时位置追踪交互，按住卡片右侧设置图标并上下拖移即可实时换位排序并保存；左滑卡片弹出液态玻璃「设置」「删除」快捷按钮。
- **安卓同款手机品牌 Logo 图标**：从安卓原版导入 10 大品牌矢量图标（Xiaomi/Redmi/POCO、Samsung、Google、Huawei、Honor、OnePlus、OPPO、vivo、Motorola、Sony），识别设备品牌后卡片左侧圆角徽章直接渲染对应品牌 Logo。
- **ADB 防崩溃加固与诊断日志落盘持久化**：
  - `AdbClient` 握手遵守远端 `maxdata` 上限，对 Socket/ADB/音视频帧长度与缓冲状态增加越界与 `engine.isRunning` 安全校验，修复特定设备连接闪崩问题。
  - `AppLogger` 新增本地文件实时落盘（`diagnostic_log.txt`）与未捕获异常记录器，即使发生异常重启后也可在「查看诊断日志」中回看完整过程。

## v1.0.19 (2026-12-01)
- **日夜主题流光背景**：主界面新增随系统白天/夜晚自动切换的柔光渐变底纹（白天为清爽晴空薄雾蓝，夜晚为深邃护眼极夜极光蓝），与液态玻璃卡片及按键自然融为一体。
- **长按设置图标拖拽排序**：按住设备卡片右侧设置图标即可自由上下拖动调整设备排列顺序，松手后自动持久化保存；轻点设置图标仍直接进入编辑设备页。

## v1.0.18 (2026-12-01)
- **修复液态玻璃控件点击无响应问题**：
  - 移除按钮内部和交互容器上 `.glassEffect(...interactive())` 的重复手势拦截，全面改用系统原生的 `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)` 配合 `.buttonBorderShape(...)`，修复主界面右下角 `+` 添加按钮、设置按钮、长按菜单按钮、「更多」悬浮菜单及控制栏导航按钮可能吞掉点击事件的问题。

## v1.0.17 (2026-12-01)
- **全面适配 iOS 26 液态玻璃（Liquid Glass）视觉风格**：
  - **主界面设备列表页**：顶栏网络切换胶囊、设置按钮、最小化会话标签、设备列表卡片、底部 `+` 添加按钮，以及文件发送进度卡片与加载提示全面采用系统 `.glassEffect` 液态玻璃质感。
  - **主界面长按弹出菜单**：重构设备操作弹窗为整块玻璃浮层配合交互式玻璃按钮（删除操作保留红色玻璃高亮）。
  - **远程控制浮窗与弹出菜单**：可自由拖动的悬浮「更多」球/贴边竖条、「更多」功能网格弹窗、多会话切换胶囊、连接加载框、失败弹窗、顶部 Toast 与底部导航栏全面升级为深色液态玻璃样式，并适配 `.buttonStyle(.glass)` / `.glassProminent` 原生交互手感。
  - **文件管理与日志页**：路径面包屑、批量操作栏、上传进度条及日志开关头改为玻璃浮条。

## v1.0.16 (2026-12-01)
- **外网与内网双路线连接配置**：
  - 设备编辑页新增独立「外网与内网配置」，支持分别设置外网地址/端口（域名或公网映射端口）与内网地址/端口（局域网 IP），并提供一键「对调外网与内网配置」按钮。
  - 新增全局与单设备连接路线策略：**自动（内网优先）**、**仅内网**、**仅外网**（以及单设备可选「跟随全局」）；自动模式下会先约 0.55 秒快速探测内网，可达即走内网、不通自动切换外网，控制、单应用投屏、文件浏览/发送与恢复分辨率全链路统一生效。
  - 主界面右上角与「设置 -> 常规」均支持一键切换当前连接网络，「更多」菜单顶部实时显示当前会话所走路线与地址端口。

## v1.0.15 (2026-12-01)
- **文本输入功能升级（支持中文与英文）**：重构远程输入文本弹窗，新增基于剪贴板 + `KEYCODE_PASTE (279)` 的中文/Unicode 发送模式，并保留「逐键输入」用于密码框与 ASCII 场景，发送后自动收起弹窗。
- **设置说明清晰化**：将「自动旋转」明确为「自动旋转控制界面」（全屏控制时随被控端横竖屏自动旋转）。
- **单应用投屏虚拟屏防护与提示**：单应用投屏连接时跳过熄屏控制避免虚拟屏黑屏；若被控端未返回视频流头，保留提示并告知虚拟屏未出流状态，不再盲目切入黑屏。

## v1.0.14 (2026-12-01)
- **视频解码与单应用投屏诊断增强**：在 `VideoIn` 与 `VideoDecoder` 补充首帧参数集、帧接收计数、解码器状态及 `CHANGE_SIZE_EVENT` 诊断日志；支持 `csd0` 内联首帧直接解码以排查单应用投屏黑屏原因。

## v1.0.13 (2026-12-01)
- **单应用投屏与分离投屏全面完善**：
  - 修复在全屏控制内触发「分离投屏」时因 `fullScreenCover(item:)` 切换导致新窗口无法正常展示的问题，改为持久化容器配合 `.id(session.id)` 无缝切换。
  - 在「更多」菜单新增多会话快速切换栏与操作 Toast 提示，可在主镜像与已分离的单应用会话间一键切换。
  - `DeviceDetailView` 新增可搜索的应用包名选择器、「清空恢复镜像投屏」快捷按钮及直连模式下的 ADB 辅助端口配置；`DeviceOperations` 增强应用列表与前台包名查询兼容性。
  - 缓存并在连接完成时补发自适应屏幕比例参数，保证单应用虚拟屏幕按 iOS 视口比例精准适配。

## v1.0.12 (2026-12-01)
- **文件发送支持中途取消**：新增线程安全的 `TransferToken`，在主界面与文件管理器的发送进度条上均增加「取消发送」按钮；点击后立即中断当前 Socket / ADB 流写入并自动清理远端未传完的残留文件。

## v1.0.11 (2026-12-01)
- **文件浏览提速（本地级响应）与发送进度**：
  - 增加 `AdbSessionPool` 连接复用与 OpCore 管理通道不支持状态缓存，避免每次切目录等待 6 秒超时与重复握手，目录切换提速至毫秒级；文件管理器增加目录缓存实现秒开秒切。
  - 文件上传新增实时进度条与百分比显示（「正在发送 ...」）。
- **音视频解码与麦克风转发修复**：
  - 为 `AudioDecoder` 补充标准 MPEG-4 `esds` Magic Cookie 与安全内存指针固定，修复 AAC 播放无声问题。
  - 重构 `MicrophoneRelay` 音频捕获与 48kHz PCM16 重采样管线（适配 `AVAudioApplication` 权限与原生 `format: nil` 采集），解决远端录音有动画但无声音的问题。
  - 优化 `VideoDecoder` 调度与积压丢帧策略，移除额外时钟等待以降低画面播放延迟。
- **界面交互优化**：
  - 主界面长按弹窗取消「干什么◔ ‸◔?」标题，改为水平居中放大显示当前设备名称，并在按压点上下预留更大防遮挡距离弹出。
  - 设置页合并日志选项，将日志开关直接置于「查看诊断日志」右侧。

## v1.0.10 (2026-12-01)
- **悬浮球全程零延迟跟手 + 靠边变身圆角竖条**：移除 `Button` 手势冲突，改用 `highPriorityGesture(DragGesture(minimumDistance: 0))` 并关闭拖动过程隐式动画，实现手指 1:1 跟随与放手即停；靠近左右边缘时平滑动画变身为半透明圆角竖条贴边停靠。
- **连接画面渐显过渡**：保持加载遮罩直至分辨率、旋转方向与首帧画面就绪后，再平滑渐显呈现远程桌面，告别进入界面后的生硬跳变。
- **主界面弹窗在按压位置智能弹出**：通过 `CardTouchOverlay` 精确捕获长按屏幕坐标，自动避开屏幕上下左右边界后就近弹出操作卡片。
- **修复文件浏览与发送失败**：`DeviceOperations` 移除 JSON 斜杠转义、缩短直连管理超时并增加 `ADB` 端口自动回退；修复 `UIDocumentPickerViewController` 启用 `asCopy: true` 以解决无法读取文件问题。

## v1.0.9 (2026-12-01)
- **修复刚连入黑屏问题**：改用 `AVSampleBufferDisplayLayer.sampleBufferRenderer` 与标准 `CMSampleTimingInfo` 调度，移除导致首帧 IDR 关键帧被误清空的 `flush()` 逻辑，并缓存最近关键帧在视图首次完成布局或恢复前台时自动重绘。
- **丝滑自由拖拽悬浮球**：支持全屏任意位置跟手拖动、放手即停；仅当靠近屏幕左右边缘时自动平滑弹簧吸附并半隐藏，按设备记忆完整坐标 `(x, y, edge)`，下次重连自动还原。
- **连接日志开关**：在「设置」与「诊断日志」界面新增日志记录开关（默认关闭按需开启），避免日常使用产生额外日志开销。

## v1.0.8 (2026-12-01)
- **原版交互与样式对齐**：
  - 设备卡片长按弹出原版「干什么◔ ‸◔?」双列圆角弹窗（克隆 / 浏览 / 发送 / 恢复 / 修改 / 删除），同时支持列表左滑 iOS 经典操作栏（删除 / 设置）。
  - 克隆设备改为打开预填表单方便修改后保存；新建设备自动生成默认名称并对齐原版分辨率/帧率/码率选项。
  - 全屏控制页「更多」悬浮球支持贴边半隐藏与位置记忆，新增随被控端横竖屏自动旋转窗口适配。
  - 远程文件管理器新增顶部可点击面包屑路径栏、`QuickLook` 文件预览及多选批量保存/删除。

## v1.0.7 (2026-12-01)
- **修复致命连接 Bug（`Socket closed`）**：`TcpSocket.connect()` 在创建系统 Socket 前错误检查了包含 `fd < 0` 的 `isClosed` 属性，导致所有新建连接未发起网络握手即立刻抛出 `Socket closed`；现已改为独立检查取消标志 `_isClosed`，并补充 DNS 与 `connect` 错误日志。

## v1.0.6 (2026-12-01)
- **深浅色系统主题自适应**：`AppTheme` 全面接入系统 `Light/Dark` 动态配色，列表页、卡片、图标徽章及状态栏随系统白天/夜晚模式自动切换。
- **项目主页与显示细节修正**：将「关于 -> 项目主页」链接更新为当前仓库 `https://github.com/hanbyn9844/Easycontrol_IOS`，并修复设备卡片端口号千分位逗号格式化显示问题。

## v1.0.5 (2026-12-01)
- **内置连接诊断日志**：新增 `AppLogger`，全程记录 Socket 连接、OpCore/ADB 握手、读写异常与会话断开原因；在连接失败弹窗及「设置 -> 连接诊断日志」均提供一键查看与复制功能，方便精准定位连接问题。

## v1.0.4 (2026-12-01)
- **根治 Info.plist 被 XcodeGen 覆盖导致未全屏及构建时间未注入问题**：
  - 移除 `project.yml` 中会重写 `Info.plist` 的 `info:` 块，改为直接指定 `INFOPLIST_FILE: Easycontrol/Info.plist` 与 `GENERATE_INFOPLIST_FILE: NO`。
  - 完整保留 `UILaunchStoryboardName`（原生全面屏全分辨率显示）、权限描述及构建元数据。
  - 将 CI 注入的 `BuildTime` 标准化为东八区北京时间格式 `YYYY-MM-DD HH:MM:SS (+08:00)`，并在打包阶段自动校验 `.app/Info.plist`。

## v1.0.3 (2026-11-30)
- **原生全屏分辨率与 iOS 26+ 适配**：
  - 新增 `LaunchScreen.storyboard` 并配置 `UILaunchStoryboardName` 与 `arm64` 设备能力标识，彻底解决全面屏顶部/底部黑边缩放问题。
  - 将工程最低部署目标调整为 `iOS 26.0`，全面迁移至 `NavigationStack`、新版 `onChange`、`AVAudioSession.CategoryOptions.allowBluetoothHFP` 与 `AVCaptureConnection.videoRotationAngle`。

## v1.0.2 (2026-11-30)
- **构建时间与版本号追踪**：在「设置 -> 关于」页面增加 `BuildTime`（构建时间，北京时间）、自增构建号 `CURRENT_PROJECT_VERSION` 及 `BuildCommit`（Git 短提交号）展示，支持点击一键复制，便于定位版本与日志反馈。
- **CI 自动注入**：GitHub Actions 打包流程自动向 `Info.plist` 注入构建时间与提交号。

## v1.0.1 (2026-11-30)
- **默认端口修正**：将直连协议（OpCore）默认端口调整为 `35992`，OpCore 改版无线 ADB 默认端口调整为 `35991`。
- **编译与并发安全修复**：修复 `RemoteSession` 中的异步闭合状态访问与 `try` 表达式语法问题，消除 `AudioDecoder` 指针生命周期警告，GitHub Actions macOS 云打包构建通过。
- **文档结构调整**：将版本更新记录独立至 `update.md`，在 `README.md` 中补充完整的功能说明与底层实现细节。

## v1.0.0 (2026-11-30)
- **完整功能移植**：基于 Easycontrol Android 版完整移植为原生 SwiftUI iOS 客户端（`Easycontrol_IOS`）。
- **双模式连接栈**：
  - 实现 OpCore 直连协议（`OCR2` 多通道会话握手、`CMD_FPS`/`CMD_CONFIG` 配置、管理通道文件/命令操作）。
  - 实现纯 Swift TCP ADB 协议栈（`CNXN`/`AUTH`/`OPEN`/`OKAY`/`WRTE`/`CLSE`）、RSA-2048 密钥对管理及自动推送启动 `easycontrol_server.jar`。
- **音视频与外设转发**：
  - `VideoToolbox` + `AVSampleBufferDisplayLayer` 硬件解码 H.264 / H.265。
  - `AudioToolbox` + `AVAudioEngine` 低延迟解码播放 AAC 音频。
  - 按需反向摄像头转发（`AVCaptureSession` + `VTCompressionSession` H.264）与麦克风转发（48kHz PCM16 + 增益调节）。
- **交互与辅助工具**：多点触控、可吸附边缘「更多」悬浮球、导航栏控制、分离投屏、多会话最小化悬浮条、远程文件管理、本机 IP 查看与中英文切换。
- **云打包流水线**：配置 XcodeGen（`project.yml`）与 GitHub Actions（`.github/workflows/build-ipa.yml`）自动生成未签名 `Easycontrol-unsigned.ipa`。
