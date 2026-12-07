# AudioShare

把 Mac 的系统声音传到 Android 手机上播放，支持 USB 和无线 ADB 连接。

AudioShare 是一款原生 macOS 菜单栏应用，无需在手机上安装 App，也不需要 root。

## 功能特点

- **轻巧常驻**：点击菜单栏图标即可操作，不占 Dock 空间。
- **自动发现设备**：自动刷新已连接的 USB 和无线 ADB 设备，支持一键切换。
- **免装免 root**：手机端临时运行，停止共享后自动清理，不留残留。
- **实时调缓冲**：可随时调整播放缓冲，在低延迟和流畅度之间找到平衡。
- **外观适配**：支持浅色、深色以及跟随系统外观。

## 使用方法

**准备条件**：macOS 15+、Android 6+，以及在 Mac 上安装好 ADB (Android SDK Platform-Tools)。应用会自动从 Homebrew 和 Android SDK 的常见路径查找 `adb`，也可以在设置中手动指定。

1. 在 Android 手机上开启 **USB 调试** 并连接 Mac，在手机弹窗中允许调试。(如需无线使用，请先自行完成 ADB 无线配对与连接。)
2. 打开 AudioShare，点击菜单栏的扬声器图标，等待或手动刷新设备列表。
3. 点击目标设备旁的 **共享**。首次使用时，按提示在 macOS 的「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中勾选 AudioShare，然后重试。
4. 在 Mac 上播放音频，声音就会从手机扬声器或耳机中传出。用完点击 **停止** 即可。

**使用说明**

- **隐私与音量**：仅传输系统音频，不会录屏，也不会调用麦克风。共享时 Mac 本机仍会正常出声；手机端走媒体音量，两端音量互不影响。
- **设备切换**：同时只支持共享给一台设备，点击其他设备的「共享」会自动切换过去。
- **当前限制**：暂不支持多设备同时播放、断线自动重连，以及应用内无线配对。

### 调整播放缓冲

在设置中可以调整 **播放缓冲** (40–500 ms，默认 160 ms)：

- 声音卡顿或断续时，适当调大；
- 想降低延迟时，可以调小 (连接不稳定时调太低容易卡顿)。

Android 7 及以上支持在播放中实时生效，更早的版本会在下次共享时生效。需要注意的是，这里的数值只是手机端的播放缓冲，实际听感延迟还会受到连接方式和蓝牙耳机本身延迟的影响。如果连接持续卡死，应用会自动断开共享，重新连接即可。

如果需要排查卡顿或延迟问题，可以在终端运行以下命令查看实时日志：

```bash
log stream --style compact --predicate 'subsystem == "io.github.fankes.AudioShare" AND category == "Latency"'
```

## 从源码构建

**环境要求**：macOS 15+、Swift 6.2+、Xcode (或 Command Line Tools)、JDK 21，以及 Android SDK (Platform 36 与 Build-Tools 36.0.0)。Java 和 Android SDK 仅在构建时需要，打包后的应用运行时不依赖它们。

1. **配置签名**：运行 `security find-identity -v -p codesigning` 查看本机开发证书，把选定证书的 SHA-1 指纹写入仓库根目录的 `.codesign-identity` 文件 (该文件不提交到 Git)，或通过 `CODESIGN_IDENTITY` 环境变量指定。
2. **执行构建**：

```bash
# 构建 Release 版本
./Scripts/build.sh

# 构建 Debug 版本
./Scripts/build.sh debug
```

构建脚本会自动从 `ANDROID_HOME`、`ANDROID_SDK_ROOT` 或 `~/Library/Android/sdk` 查找 SDK，也可以通过 `ANDROID_API` 和 `ANDROID_BUILD_TOOLS` 覆盖默认版本。

构建完成后，打开 `dist/AudioShare.app` 即可使用。*(注：使用同一开发证书和运行路径重新构建，可避免每次都重新授予屏幕录制权限。)*

## 开发与测试

项目使用 Swift Package Manager 管理，无第三方 Swift 依赖。

```bash
# 编译与测试
swift build
swift test
./Scripts/test_receiver.sh

# 代码检查 (需安装 SwiftFormat、SwiftLint 和 ShellCheck)
swiftformat --lint Package.swift Sources
swiftlint lint --strict
shellcheck Scripts/*.sh
```

**真机集成测试 (可选)**：先运行 `./Scripts/build_receiver.sh` 生成接收端 JAR，再配置环境变量运行：

```bash
AUDIOSHARE_TEST_DEVICE=<ADB设备序列号> \
AUDIOSHARE_RECEIVER_JAR=<生成的JAR绝对路径> \
swift test --filter ReceiverIntegrationTests
```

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
└── Scripts/                    构建与打包脚本
```

## 致谢

本项目源自 [ysbing/AudioShare](https://github.com/ysbing/AudioShare)，原项目版权归原作者及贡献者所有。

原生工程结构与菜单栏交互参考了 [MihomoBar](https://github.com/ariakeumi/MihomoBar)。

## 许可证

本项目采用 [LGPL-3.0-or-later](LICENSE) 许可证，配套 GPLv3 文本见 [COPYING](COPYING)。第三方组件保留各自原有许可证。