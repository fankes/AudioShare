# AudioShare

将 Mac 的系统音频通过 USB 或 ADB over Wi-Fi 传输到 Android，在手机扬声器或耳机上播放。

AudioShare 正在使用 Swift、SwiftUI 和 AppKit 重写为 macOS 原生菜单栏应用，无需 Flutter 环境。

> 当前为早期开发版本，仅提供菜单栏界面与设置骨架，尚不支持音频传输。

## 功能

- 菜单栏入口，点击即可展开面板，无常驻 Dock 图标。
- 设备与设置页面。
- 跟随系统、浅色和深色外观，自动保存偏好。

后续将接入 ADB 设备连接、系统音频采集和 Android 端播放。

## 构建与运行

需要 macOS 15+、Swift 6.2+ 及 Xcode / Command Line Tools。

在仓库根目录执行：

```bash
./Scripts/build.sh
```

构建完成后，在 Finder 中打开 `dist/AudioShare.app`，点击菜单栏的扬声器图标展开面板。构建脚本默认生成本机架构的 Release 应用，使用本地 ad-hoc 签名，未经公证。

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
shellcheck Scripts/build.sh
```

### 目录结构

```text
AudioShare/
├── Package.swift               SwiftPM 构建配置
├── Sources/AudioShare/
│   ├── App/                    应用生命周期、状态与菜单栏控制
│   └── Features/
│       ├── MenuBar/            弹出面板
│       ├── Devices/            设备页面
│       └── Settings/           设置页面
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
