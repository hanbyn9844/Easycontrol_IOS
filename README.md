# 天鹰云控 (Easycontrol iOS)

基于 Easycontrol Android 版完整移植的 iOS 客户端，支持 **直连协议（默认端口 `35992`）** 与 **无线 ADB（OpCore 改版默认端口 `35991`）** 控制远程安卓设备。

## 功能特性

- **双模式连接**：
  - **直连模式（OpCore，默认端口 `35992`）**：低延迟三通道直连（控制/视频/音频），支持实时帧率与码率配置、单应用投屏、品牌识别、管理通道文件浏览/推送/拉取。
  - **ADB 模式（TCP ADB，默认端口 `35991`）**：内置纯 Swift ADB 协议栈与 RSA-2048 密钥对管理，自动推送并启动 `easycontrol_server.jar`，优先尝试直连服务端口，失败自动回退 ADB 转发。
- **硬件级低延迟编解码**：
  - **VideoToolbox + AVSampleBufferDisplayLayer**：原生硬件解码 H.264 / H.265（HEVC），零拷贝 GPU 渲染。
  - **AudioToolbox + AVAudioEngine**：原生低延迟 AAC 音频解码播放。
- **按需音视频反向转发（直连模式）**：
  - **摄像头按需转发**：被控端打开虚拟相机时自动采集 iPhone 前/后摄 H.264 画面并自适应码率推送。
  - **麦克风按需转发**：被控端录音时自动采集 48kHz PCM16 音频并支持 `[-12dB, +12dB]` 增益调节。
- **丝滑远程交互**：
  - 多点触控精确坐标映射、可拖拽吸附边缘的「更多」悬浮球、可选底部虚拟导航栏（返回/主页/多任务）。
  - 实时剪切板双向同步、ASCII 文本实时输入、旋转屏幕、背光开关、电源键、分离投屏（单应用窗口）、最小化多会话悬浮条。
  - 远程文件管理器：浏览目录、预览/下载保存到 iOS 文件、上传文件到 `/sdcard/Download/Easycontrol/`、删除文件。
- **多语言与工具**：
  - 支持中文 / English 实时切换、查看本机 IPv4/IPv6、自定义与重置 ADB 密钥。

## 云打包与安装（iLoader）

本仓库配置了 GitHub Actions（`.github/workflows/build-ipa.yml`），每次推送到 `main` 分支或手动触发都会自动构建未签名的 `Easycontrol-unsigned.ipa`：

1. 在 GitHub Actions 下载 `Easycontrol-unsigned-ipa` 构建产物。
2. 使用 **iLoader**（或 AltStore / Sideloadly / 巨魔商店）签名并安装到 iOS 设备。

## 更新记录 (Changelog)

### v1.0.1 (2026-11-30)
- 调整默认端口配置：直连协议（OpCore）默认端口更新为 `35992`，OpCore 改版 ADB 默认端口更新为 `35991`。

### v1.0.0 (2026-11-30)
- 完成 Easycontrol Android 核心功能向 iOS（SwiftUI + VideoToolbox + AudioToolbox）的完整移植。
- 支持直连协议与无线 ADB 双模式连接。
- 实现 H.264/H.265 硬件解码、AAC 音频解码、反向摄像头/麦克风按需转发、剪切板同步、远程文件管理与多会话最小化。
- 配置 GitHub Actions 自动构建未签名 IPA 云打包流水线。
