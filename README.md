# 天鹰云控 (Easycontrol iOS)

基于 Easycontrol（Android 版）完整移植的原生 iOS 远程控制客户端，使用 Swift / SwiftUI 结合苹果原生多媒体与网络框架构建，支持通过 **OpCore 直连协议（默认端口 `35992`）** 与 **无线 ADB（OpCore 改版默认端口 `35991`）** 高效控制远程安卓设备。

> 版本迭代与历史变更请查看：[update.md](./update.md)

---

## 目录

- [功能特性](#功能特性)
- [系统架构与实现原理](#系统架构与实现原理)
  - [1. 传输与双模式连接协议](#1-传输与双模式连接协议)
  - [2. 硬件视频解码与零拷贝渲染](#2-硬件视频解码与零拷贝渲染)
  - [3. 音频解码与低延迟播放](#3-音频解码与低延迟播放)
  - [4. 反向摄像头与麦克风按需转发](#4-反向摄像头与麦克风按需转发)
  - [5. 多点触控与远程控制协议](#5-多点触控与远程控制协议)
  - [6. 远程文件管理与管理通道](#6-远程文件管理与管理通道)
- [目录结构](#目录结构)
- [云打包与安装（iLoader）](#云打包与安装iloader)

---

## 功能特性

- **双模式连接**：
  - **直连模式（OpCore，默认端口 `35992`）**：无需 ADB 握手与部署步骤，直接通过三通道 TCP 连接被控端内置服务端，启动极快、延迟更低，并支持反向摄像头/麦克风转发及远程设备管理。
  - **ADB 模式（TCP ADB，默认端口 `35991`）**：内置纯 Swift ADB 协议客户端与 RSA-2048 密钥认证，自动检测直连端口 `25166`；若未启动则推送内置 `easycontrol_server.jar` 并通过 `app_process` 拉起服务端，优先直连、失败自动回退 ADB `tcp:` 端口转发。
- **高帧率硬件音视频**：
  - 支持 **H.265 (HEVC)** 与 **H.264 (AVC)** 视频流硬件解码，最高支持 120fps、自定义分辨率/自适应分辨率及弱网「流畅模式」（720p / 30fps / 2Mbps 封顶）。
  - 支持安卓 12+ 设备实时 AAC 音频回传播放。
- **按需外设反向转发（直连模式）**：
  - **摄像头按需转发**：当被控端虚拟相机打开时，自动按协议要求的朝向（前置/后置）采集 iPhone 摄像头编码推送，关闭即自动停止。
  - **麦克风按需转发**：当被控端应用请求录音时，自动采集 iPhone 麦克风音频推送，并支持 `[-12dB, +12dB]` 增益调节。
- **完整的远程交互体验**：
  - 真多点触控映射（最多 10 指并发，带 4px 抖动过滤降低无效报文）。
  - 可自由拖拽并自动吸边的「更多」悬浮球、可开关的底部虚拟导航栏（返回 / 主页 / 多任务）。
  - 支持 **分离投屏（单应用窗口）**、**最小化多会话悬浮条**、旋转屏幕、背光开关、电源键、ASCII 文本实时输入与双向剪贴板同步。
- **设备管理与实用工具**：
  - 远程文件管理器（浏览目录、下载/预览、上传文件至 `/sdcard/Download/Easycontrol/`、删除）。
  - 启动自动连接、连接后唤醒/熄屏/改分辨率、断开后锁屏/恢复背光/自动重连。
  - 查看本机 IPv4/IPv6、自定义与重置 ADB 公私钥、中文 / English 界面实时切换。

---

## 系统架构与实现原理

### 1. 传输与双模式连接协议

#### 底层 Socket 优化（`TcpSocket.swift`）
- 基于 POSIX BSD Socket 实现非阻塞 `connect`（配合 `poll` 实现毫秒级超时与即时取消打断）。
- 启用 `TCP_NODELAY` 关闭 Nagle 算法，避免触控、心跳等小包与视频大包产生队头阻塞；开启 `SO_NOSIGPIPE` 防止断链信号崩溃。
- 在 OpCore 直连模式下对主控通道设置 `SO_SNDBUF = 64KB`，防止弱网时内核发送缓冲无限堆积导致反向视频帧延迟膨胀。

#### OpCore 直连流程（`ClientStream.swift`）
1. **管理握手**：先通过类型 `3`（`OCR2` + `type=3` + `sid=0`）向 `35992` 发送 `capabilities` JSON 查询设备品牌等信息。
2. **三通道建立**：生成随机 `sid`，分别建立 `main (type=0)`、`video (type=1)`、`audio (type=2)` 三条 TCP 长连接，每条连接首部发送 9 字节会话头 `[4B 'OCR2'][1B type][4B sid]`。
3. **会话配置**：在 `main` 通道发送 `CMD_FPS (12)` 与 `CMD_CONFIG (13)`（携带 `maxSize`、`maxVideoBit`、音频/H.265/剪贴板/流畅模式/常亮/麦转发标志位以及 `startApp` 包名）。

#### TCP ADB 协议栈（`AdbClient.swift` / `AdbKeyPair.swift`）
1. **密钥生成与签名**：利用 Apple `Security.framework` 生成 2048 位 RSA 密钥对，在纯 Swift 中实现大数 Montgomery 模幂运算，导出标准 524 字节 ADB 公钥结构（`n0inv`、`N`、`R^2 mod N`、`e`）；认证阶段使用 `SecKeyCreateSignature(.rsaSignatureDigestPKCS1v15SHA1)` 对 20 字节 `AUTH_TOKEN` 进行 PKCS#1 v1.5 签名。
2. **多路复用与 SYNC**：完整实现 `CNXN`、`AUTH`、`OPEN`、`OKAY`、`WRTE`、`CLSE` 消息分片与窗口流控，以及 `sync:` 协议的 `SEND/DATA/DONE`（推包与文件上传）、`LIST/DENT`（列目录）和 `RECV`（文件拉取）。
3. **直连优先 + 回退策略**：ADB 模式连接时先以 350ms 快速探测 `25166` 端口并校验流头；若服务未启动则通过 ADB 推送内置 `easycontrol_server.jar` 并以 `app_process` 启动，随后优先直连 `25166`，不可达时无缝切换至 `adb tcp:25166` 转发通道。

---

### 2. 硬件视频解码与零拷贝渲染

- **源码**：`VideoDecoder.swift`、`VideoSurfaceView.swift`
- **解包与参数集解析**：从视频流读取 `useH265` 标志及初始宽高，解析 `csd0` / `csd1` 中的 Annex-B（`00 00 00 01` / `00 00 01`）NALU，提取 SPS/PPS（H.264）或 VPS/SPS/PPS（H.265），构建 `CMVideoFormatDescription`。
- **AVCC/HVCC 转换与上屏**：将每帧 Annex-B NALU 转为 4 字节大端长度前缀格式写入 `CMBlockBuffer`，构造携带 `kCMSampleAttachmentKey_DisplayImmediately` 的 `CMSampleBuffer`，直接送入 `AVSampleBufferDisplayLayer` 由 GPU 硬件解码并渲染，若检测到渲染队列拥堵或分辨率热切换则自动刷新/重建格式描述，保证低延迟与高帧率流畅度。

---

### 3. 音频解码与低延迟播放

- **源码**：`AudioDecoder.swift`
- **格式协商**：连接阶段客户端固定上报 `supportOpus = 0`，引导被控端统一输出硬件兼容性极佳的 **48kHz 双声道 AAC-LC** 音频流。
- **实时硬解播放**：读取首帧 `csd0`（AudioSpecificConfig）作为 `kAudioConverterDecompressionMagicCookie` 初始化 `AudioConverterRef`，后续每帧 AAC 数据在专用高优先级队列实时转为 Float32 PCM `AVAudioPCMBuffer`，通过 `AVAudioEngine` + `AVAudioPlayerNode` 连续调度输出。

---

### 4. 反向摄像头与麦克风按需转发

- **摄像头转发（`CameraStreamer.swift`）**：
  - 监听主控流 `CAMERA_DEMAND_EVENT (4)`（携带开关与前后摄标志）及 `REQUEST_SYNC_EVENT (5)`。
  - 启动 `AVCaptureSession`（720p、正立方向输出，前置自动镜像）结合 `VTCompressionSession` 实时 H.264 编码（关闭 B 帧重排 `AllowFrameReordering = false`）。
  - 通过长度为 3 的有界发送队列控制弱网延迟上限；队列满时自动丢弃旧帧并请求强制 IDR 关键帧，保证对端解码参考链不断裂；编码输出按 `type=10`（启动/停止配置）与 `type=11`（帧数据）回传。
- **麦克风转发（`MicrophoneRelay.swift`）**：
  - 监听主控流 `MICROPHONE_DEMAND_EVENT (6)`，按需开启 `AVAudioEngine` 输入采样 Tap。
  - 通过 `AVAudioConverter` 实时重采样为 **48kHz 单声道 Int16 PCM**，应用分贝增益（`pow(10, gainDb / 20)`），打包为每 20ms 一帧（1920 字节）通过独立音频 Socket 上行发送；停止时发送 0 长度帧通知服务端关闭注入轨道。

---

### 5. 多点触控与远程控制协议

- **多点触控映射（`VideoSurfaceView.swift`）**：
  - 自定义 `TouchVideoUIView` 开启 `isMultipleTouchEnabled = true`，为每个活跃 `UITouch` 动态分配 `0..9` 的 `pointerId`。
  - 根据视频实际等比缩放或自适应填充区域计算归一化坐标 `[0.0, 1.0]`，并在 `touchesMoved` 中进行 4px 移动阈值过滤，显著减少高频无效触控包。
- **二进制指令集（`ControlPacket.swift` / `RemoteSession.swift`）**：
  - 统一大端二进制协议：触控（`1`）、按键与 ASCII 字符映射（`2`）、剪贴板（`3`）、保活心跳（`4`）、自适应比例（`5`）、旋转（`6`）、背光开关（`7`）、电源状态（`8`）、指定宽高分辨率（`9`）。

---

### 6. 远程文件管理与管理通道

- **源码**：`DeviceOperations.swift`、`RemoteFilesView.swift`
- **OpCore 模式**：通过 `OCR2` 管理通道发送 JSON 请求（`list`、`pull`、`push`、`delete`、`launcher-apps`、`reset`、`focus`、`command`），支持分块文件传输。
- **ADB 模式**：自动回退为 ADB `sync:` 协议与 Shell 命令，保证两套连接模式下的文件浏览、下载保存（调用系统 `UIActivityViewController`）、上传（调用 `UIDocumentPickerViewController`）及单应用列表查询功能完全一致。

---

## 目录结构

```text
Easycontrol_IOS/
├── project.yml                           # XcodeGen 工程配置
├── README.md                             # 功能介绍与实现原理文档
├── update.md                             # 版本更新记录
├── .github/workflows/build-ipa.yml       # GitHub Actions 云打包工作流
└── Easycontrol/
    ├── Info.plist                        # 权限声明（本地网络/相机/麦克风/文件共享）
    ├── Resources/
    │   ├── easycontrol_server.jar        # 内置安卓端被控服务（ADB 模式自动推送）
    │   ├── icon.webp                     # 应用图标源图
    │   └── Assets.xcassets               # 图标与启动背景资源
    └── Sources/
        ├── EasycontrolApp.swift          # App 入口
        ├── Models/                       # 设备模型、持久化存储、主题与多语言
        ├── Core/
        │   ├── Network/                  # TcpSocket / AdbKeyPair / AdbClient / ClientStream / DeviceOperations
        │   ├── Media/                    # VideoDecoder / AudioDecoder / CameraStreamer / MicrophoneRelay
        │   └── Client/                   # ControlPacket / RemoteSession / SessionManager
        └── Views/                        # MainView / DeviceDetailView / RemoteControlView / VideoSurfaceView / RemoteFilesView / SettingsView
```

---

## 云打包与安装（iLoader）

仓库已集成 GitHub Actions 云打包工作流（`.github/workflows/build-ipa.yml`），在每次代码推送到 `main` 分支或手动触发 `workflow_dispatch` 时，会自动在 `macos-latest` 环境执行以下步骤：

1. 安装 `xcodegen` 并生成 `Easycontrol.xcodeproj`。
2. 转换生成 1024×1024 应用图标并执行无签名归档编译（`CODE_SIGNING_ALLOWED=NO`）。
3. 将 `Easycontrol.app` 打包为 `Easycontrol-unsigned.ipa` 并上传为 Workflow Artifact（`Easycontrol-unsigned-ipa`）。

下载到本地后，使用 **iLoader**（或 AltStore / Sideloadly / TrollStore 等工具）对 `Easycontrol-unsigned.ipa` 进行签名即可安装到 iOS 设备运行。
