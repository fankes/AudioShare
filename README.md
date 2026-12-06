# AudioShare

将 Mac 的系统音频通过 USB 或 ADB over Wi-Fi 传输到 Android，在手机扬声器或耳机上播放。

AudioShare 正在使用 Swift、SwiftUI 和 AppKit 重写为 macOS 原生菜单栏应用，无需 Flutter 环境。

## 功能

- 菜单栏入口，点击即可展开面板，无常驻 Dock 图标。
- 每 3 秒自动更新 USB / 已连接无线 ADB 设备列表，连接故障时立即刷新，也支持手动刷新。显示未授权和离线状态。
- 将 Mac 系统音频共享给一个 Android 设备，支持开始、取消和停止；点击其他设备的“共享”可自动结束旧会话并切换。
- 使用 ScreenCaptureKit 采集系统音频，通过 ADB 隧道发送 48 kHz 双声道 PCM16。
- 独立 Android 接收端，无需安装 APK，无需 root。
- 跟随系统、浅色和深色外观，自动保存偏好。

## 使用

需要 macOS 15+、Android 6+，以及 Mac 上已安装的 Android SDK Platform-Tools（ADB）。应用会在 Homebrew 和 Android SDK 常见路径查找 `adb`，也可在设置中手动选择。

1. 在 Android 上启用 USB 调试，连接 Mac，并在手机上允许调试授权。无线连接需先自行完成 ADB 配对/连接。
2. 打开 AudioShare，点击菜单栏扬声器图标，刷新设备列表。
3. 点击设备旁的“共享”。首次使用时，在 macOS 的“屏幕与系统音频录制”中允许 AudioShare，再重试。
4. 在 Mac 播放音频，声音会经 Android 的媒体输出播放。点击“停止”结束共享。

未共享设备的“共享”按钮始终可用，点击时会重新检查目标的 ADB 状态；目标可用后才结束旧会话并连接新设备。目标检查失败时保留旧共享；旧会话清理失败则终止切换，新连接失败则保持未共享，不自动回连或重试。连续点击多个设备时仅保留最新切换目标，全程最多共享到一台设备。

应用不采集麦克风、不发送屏幕图像；Mac 本机仍会播放声音。Android 使用媒体音量，应用不会自动改变两端音量。当前不支持多设备同时播放、自动重连或应用内无线配对。

接收端通过 `app_process` 临时运行，停止时关闭连接并移除本次会话的隧道和文件；设备异常断开时显示简短提示，手动刷新后清除（自动更新保留提示）；切换时清理失败会显示简短提示，详细诊断仅记录到系统日志，不在界面展示底层错误。

## 构建与运行

需要 macOS 15+、Swift 6.2+、Xcode / Command Line Tools、JDK 21，以及 Android SDK Platform 36 和 Build-Tools 36.0.0。Java / Android SDK 只用于构建接收端，打包后的应用运行时不需要它们。

脚本通过 `ANDROID_HOME`、`ANDROID_SDK_ROOT` 或 `~/Library/Android/sdk` 查找 SDK，可用 `ANDROID_API` / `ANDROID_BUILD_TOOLS` 覆盖默认版本。

在仓库根目录执行：

```bash
./Scripts/build.sh
```

首次构建前，使用 `security find-identity -v -p codesigning` 查看本机开发证书，将选定证书的 SHA-1 指纹保存为根目录 `.codesign-identity` 的单行内容（此文件不提交），也可通过 `CODESIGN_IDENTITY` 环境变量指定。

构建完成后，在 Finder 中打开 `dist/AudioShare.app`，点击菜单栏的扬声器图标展开面板。构建脚本默认生成本机架构的 Release 应用，使用配置的开发证书签名，未经公证。缺少签名配置时会报错，不回退到 ad-hoc 签名。保持签名团队、应用标识和运行路径一致，有助于系统在重新构建后识别录制授权；首次从 ad-hoc 切换到开发证书后，可能需要重新授权。

构建 Debug 应用：

```bash
./Scripts/build.sh debug
```

## 开发

项目使用 Swift Package Manager，无第三方 Swift 依赖。

```bash
swift build
```

安装 SwiftFormat、SwiftLint 和 ShellCheck 后，可执行以下检查：

```bash
swiftformat --lint Package.swift Sources
```

```bash
swiftlint lint --strict
```

```bash
shellcheck Scripts/*.sh
```

```bash
swift test
```

```bash
./Scripts/test_receiver.sh
```

协议测试与本地回环测试不代表手机已发声；首次系统授权和最终播放效果需要真机验收。

可选真机接收端集成测试会推送临时 JAR、建立专属 ADB reverse，并发送静音 PCM；它不采集 Mac 音频，也不修改设备音量。先运行 `Scripts/build_receiver.sh`，再将 `AUDIOSHARE_TEST_DEVICE` 设置为目标 ADB 序列号、`AUDIOSHARE_RECEIVER_JAR` 设置为生成的 JAR 绝对路径，运行 `swift test --filter ReceiverIntegrationTests`。未设置设备时此测试自动跳过。

### 目录结构

```text
AudioShare/
├── Package.swift               SwiftPM 构建配置
├── Sources/AudioShare/
│   ├── App/                    应用生命周期、状态与菜单栏控制
│   ├── Core/                   ADB、系统音频、传输与共享会话
│   └── Features/
│       ├── MenuBar/            弹出面板
│       ├── Devices/            设备页面
│       └── Settings/           设置页面
├── AndroidReceiver/            独立 Java 音频接收端与协议测试
├── Tests/                      Swift 行为测试
├── Resources/                  应用配置
├── Scripts/                    构建与打包脚本
└── legacy/                     旧版项目，实现参考
```

## 项目来源

本项目源自 [ysbing/AudioShare](https://github.com/ysbing/AudioShare)，感谢原作者及贡献者。

原 Flutter 版本已归档至 [`legacy/`](legacy/)，仅作实现参考，不参与当前原生应用的构建与打包。旧版使用说明见 [`legacy/README.md`](legacy/README.md) 和[简体中文文档](legacy/docs/README.zh-CN.md)。原生重写版本与旧版发布包不同，目前仍处于开发阶段。

原生工程组织与菜单栏交互参考 [MihomoBar](https://github.com/ariakeumi/MihomoBar)。

## 许可证

本项目采用 [LGPL-3.0-or-later](LICENSE) 许可证，配套 GPLv3 许可文本见 [COPYING](COPYING)。第三方组件保留各自的许可证。
