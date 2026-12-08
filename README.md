# AudioShare

English | [简体中文](README-zh-CN.md)

Stream your Mac's system audio to an Android phone for playback over USB or wireless ADB.

AudioShare is a native macOS menu bar app. No app needs to be installed on the phone, and no root access is required.

## Features

- **Lightweight and always available**: operate from the menu bar icon without occupying Dock space.
- **Automatic device discovery**: automatically refresh connected USB and wireless ADB devices, with one-click switching.
- **No install, no root**: the phone side runs temporarily and is cleaned up automatically after sharing stops, leaving no residue.
- **Adjustable playback buffer**: strike a balance between low latency and smoothness; changes take effect on the next sharing session.
- **Appearance support**: light, dark, and follow-system appearance.

## Usage

**Prerequisites**: macOS 15+, Android 6+, and ADB (Android SDK Platform-Tools) installed on the Mac. The app automatically locates `adb` in common Homebrew and Android SDK paths, or you can specify it manually in settings.

1. Enable **USB debugging** on the Android phone and connect it to the Mac, then allow debugging in the phone's prompt. (For wireless use, complete ADB wireless pairing and connection first.)
2. Open AudioShare, click the speaker icon in the menu bar, and wait for or manually refresh the device list.
3. Click **Share** next to the target device. On first use, follow the prompts to enable AudioShare in macOS "System Settings → Privacy & Security → Screen & System Audio Recording", then retry.
4. Play audio on the Mac, and the sound will come out of the phone's speaker or headphones. Click **Stop** when done.

**Notes**

- **Privacy and volume**: only system audio is transmitted; there is no screen recording and the microphone is not used. While sharing, the Mac still plays sound normally; the phone uses media volume, and the two volumes do not affect each other.
- **Device switching**: only one device can be shared to at a time; clicking "Share" on another device automatically switches to it.
- **Current limitations**: simultaneous playback to multiple devices, automatic reconnection on disconnect, and in-app wireless pairing are not yet supported.

### Adjusting the playback buffer

In settings you can adjust the **playback buffer** (40–500 ms, default 160 ms):

- Increase it when audio stutters or cuts out;
- Decrease it to lower latency (setting it too low on an unstable connection can cause stuttering).

Changes take effect on the next sharing session. Note that this value is only the phone-side playback buffer; perceived latency is also affected by the connection method and the Bluetooth headphone's own latency.

To troubleshoot stuttering or latency issues, run the following command in a terminal to view real-time logs:

```bash
log stream --style compact --predicate 'subsystem == "io.github.fankes.AudioShare" AND category == "Latency"'
```

## Building from source

**Requirements**: macOS 15+, Swift 6.2+, Xcode (or Command Line Tools), JDK 21, and Android SDK (Platform 36 and Build-Tools 36.0.0). Java and the Android SDK are only needed at build time; the packaged app does not depend on them at runtime.

1. **Configure signing**: run `security find-identity -v -p codesigning` to list local development certificates, write the SHA-1 fingerprint of the chosen certificate to a `.codesign-identity` file in the repository root (this file is not committed to Git), or specify it via the `CODESIGN_IDENTITY` environment variable.
2. **Build**:

```bash
# Build the Release version
./Scripts/build.sh

# Build the Debug version
./Scripts/build.sh debug
```

The build script automatically locates the SDK from `ANDROID_HOME`, `ANDROID_SDK_ROOT`, or `~/Library/Android/sdk`, and you can override the default versions via `ANDROID_API` and `ANDROID_BUILD_TOOLS`.

Once built, open `dist/AudioShare.app` to use it. *(Note: rebuilding with the same development certificate and run path avoids having to re-grant screen recording permission each time.)*

## Development and testing

The project uses Swift Package Manager with no third-party Swift dependencies.

```bash
# Build and test
swift build
swift test
./Scripts/test_receiver.sh

# Lint (requires SwiftFormat, SwiftLint, and ShellCheck)
swiftformat Package.swift Sources Tests --lint
swiftlint lint --strict
shellcheck Scripts/*.sh
```

**Device integration tests (optional)**: first run `./Scripts/build_receiver.sh` to generate the receiver JAR, then configure environment variables and run:

```bash
AUDIOSHARE_TEST_DEVICE=<ADB_DEVICE_SERIAL> \
AUDIOSHARE_RECEIVER_JAR=<ABSOLUTE_PATH_TO_GENERATED_JAR> \
swift test --filter ReceiverIntegrationTests
```

### Directory structure

```text
AudioShare/
├── Package.swift               SwiftPM build configuration
├── Sources/AudioShare/
│   ├── App/                    App lifecycle, state, and menu bar control
│   ├── Core/                   ADB, system audio, transport, and sharing sessions
│   └── Features/
│       ├── MenuBar/            Popover panel
│       ├── Devices/            Devices page
│       └── Settings/           Settings page
├── AndroidReceiver/            Standalone Java audio receiver and protocol tests
├── Tests/                      Swift behavior tests
├── Resources/                  App configuration
└── Scripts/                    Build and packaging scripts
```

## Acknowledgements

This project originates from [ysbing/AudioShare](https://github.com/ysbing/AudioShare); the original project's copyright belongs to its author and contributors.

The native project structure and menu bar interaction were inspired by [MihomoBar](https://github.com/ariakeumi/MihomoBar).

## License

This project is licensed under [LGPL-3.0-or-later](LICENSE), with the accompanying GPLv3 text in [COPYING](COPYING). Third-party components retain their respective licenses.
