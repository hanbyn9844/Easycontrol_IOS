# 更新记录 (Changelog)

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
