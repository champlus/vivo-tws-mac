<div align="center">

# vivo TWS for macOS

**Native macOS Desktop Widget & Menu Bar Controller for vivo / iQOO TWS Earbuds**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%2F%20Sequoia)-000000?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Arch](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-Universal-007AFF?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20WidgetKit-F05138?logo=swift&logoColor=white)](https://github.com/champlus/vivo-tws-mac)
[![License](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

English | [简体中文](README_ZH.md)

<br />

<img src="docs/assets/preview.png" alt="vivo TWS macOS Native Desktop Widget Preview (Light & Dark Mode)" width="660" />

</div>

---

## Why This Exists

vivo & iQOO wireless earbuds work seamlessly on macOS for audio, but there is **no official macOS app** to check real-time earbud battery or switch between **Active Noise Cancellation (ANC)**, **Transparency**, and **Off** — forcing you to reach for your phone or pinch the stem blindly.

**vivo TWS for macOS** brings a first-party **Apple Batteries × Control Center** experience to your Mac desktop and menu bar, communicating directly with your earbuds over native macOS `IOBluetooth` RFCOMM + Qualcomm GAIA protocol with **zero background polling** and **~0.0% idle CPU**.

---

## Features

- **Native macOS WidgetKit Desktop Widgets (`Small 2×2` & `Medium 4×2`)**
  - Designed in Apple's native macOS Sequoia aesthetic: iconic **Batteries Ring**, **SF Pro Rounded** tabular battery readout, and **Control Center AirPods** SF Symbols.
  - Full support for **Light Mode**, **Dark Mode**, and macOS **Desktop Monochrome / Vibrant glass mode** when windows are focused.
  - One-click **ANC / Transparency / Off** switching directly from your desktop without opening windows or stealing focus (`LSUIElement`).
- **Ultra-Minimal Menu Bar Popover**
  - Compact Apple Control Center style popover (`224pt`) for quick mode switching, fine-grained **ANC depth** (Deep / Standard / Low / Smart) and **Transparency effect** (Standard / Clear / Vocal), plus optional **Launch at Login** and **Persistent Real-Time Sync**.
- **Universal vivo / iQOO TWS Compatibility**
  - Automatically discovers paired vivo / iQOO earbuds via SDP (`GAIA_NEO`, `SPP`, `GAIA Legacy`) and adapts to **2-byte / 3-byte / 7-byte** `0x0130` noise-control payloads across generations.
- **Multipoint & Battery Friendly**
  - Pure event-driven `IOBluetooth` callbacks (zero polling, `0.0%` idle CPU).
  - Releases the RFCOMM channel after 20s idle by default so your Mac and Android/iPhone never fight over the earbuds' multipoint control channel.
  - Built-in silent backoff reconnect & sleep/wake recovery handles macOS `IOBluetooth` cached RFCOMM quirks automatically.
- **Zero-Xcode Build**
  - Compiles directly with `swiftc` from Apple Command Line Tools (`./build-mac.sh`), producing a Universal Binary (`arm64` + `x86_64`) in seconds.

---

## Supported Devices

All vivo / iQOO TWS models using the classic Bluetooth **RFCOMM + GAIA (`Vendor 0x001B`)** control protocol are supported via adaptive payload length detection:

| Series | Representative Models | Battery & Status | ANC / Transparency / Off | Notes |
|---|---|---|---|---|
| **vivo TWS 3 Series** | vivo TWS 3, **vivo TWS 3 Pro** | ✅ Verified | ✅ Verified | 3-byte `0x0130` payload |
| **vivo TWS 4 Series** | vivo TWS 4, vivo TWS 4 Hi-Fi | ✅ Supported | ✅ Supported | Adaptive 3/7-byte `0x0130`, parses Adaptive (`mode=4`) |
| **vivo TWS 5 Series** | vivo TWS 5, TWS 5 Hi-Fi, TWS 5 Pro | ✅ Supported | ✅ Supported | BES firmware retains GAIA RFCOMM (`0x0130`/`0x0230`) |
| **vivo TWS 2 Series** | vivo TWS 2 | ✅ Supported | ✅ Supported | Auto-adapts to 2-byte `0x0130` payload |
| **iQOO TWS Series** | iQOO TWS 1, 1 Pro, 2 | ✅ Supported | ✅ Supported | Shared vivo GAIA UUIDs & command set |
| **Non-ANC Models** | vivo TWS Air, TWS Neo, TWS 1 | ✅ Supported | — | Battery & connection state only |

> Tested live on **vivo TWS 3 Pro** (`QCC5171`) on macOS 15 Sequoia (Apple Silicon). PRs & test reports for additional models are welcome!

---

## Installation

### Option 1: Download Prebuilt Universal App (Recommended)

1. Download **`VivoTWS-macOS-universal.zip`** from the [Releases](https://github.com/champlus/vivo-tws-mac/releases) page.
2. Unzip and move **`VivoTWS.app`** into `/Applications/`.
3. Because the release is ad-hoc signed without an Apple Developer ID, clear the quarantine attribute once in Terminal:
   ```bash
   xattr -cr /Applications/VivoTWS.app
   ```
4. Launch **`VivoTWS.app`** once (an earbud icon will appear in your menu bar) and grant Bluetooth permission if prompted.
5. Right-click your macOS desktop → **Edit Widgets…** → search **`vivo TWS`** → drag the Small or Medium widget onto your desktop.

### Option 2: Build from Source (No Xcode Required)

Requires macOS 14.0+ and Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/champlus/vivo-tws-mac.git
cd vivo-tws-mac

# Build & install native architecture to /Applications/VivoTWS.app
./build-mac.sh --install

# Or build a Universal Binary (arm64 + x86_64)
./build-mac.sh --universal --install
```

---

## Usage Tips

- **Launch at Login (Recommended)**: Open the menu bar earbud icon → click the gear (`⚙`) → enable **Launch at Login**. The app uses `0.0%` CPU when idle and automatically updates your desktop widget whenever your earbuds connect or disconnect.
- **Persistent Real-Time Sync**: Off by default (on-demand + 20s keep-warm) so your phone and Mac share multipoint smoothly. Enable it in `⚙` if you also want physical stem pinches on the earbuds to update your Mac desktop widget in real time.
- **Click the Battery Ring**: Clicking the battery ring on either the desktop widget or menu bar popover silently triggers an immediate Bluetooth status sync.

---

## Architecture & Protocol

```text
HostApp/
├── VivoTWSApp.swift            # LSUIElement menu bar app, URL scheme (vivotws://), LaunchAgent helper
└── TwsBluetoothManager.swift   # IOBluetooth RFCOMM + GAIA state machine, adaptive payload, watchdog & backoff
WidgetExtension/
└── VivoTWSWidget.swift         # Native WidgetKit Small (2×2) & Medium (4×2) desktop widgets
Shared/
├── GaiaProtocol.swift          # Big-Endian Qualcomm GAIA v1/v2 frame encoder & streaming decoder
└── TwsState.swift              # Shared Codable state & sandbox-safe state store
docs/
└── PROTOCOL.md                 # Full vivo / iQOO TWS RFCOMM + GAIA protocol specification
```

Interested in the reverse-engineered Bluetooth protocol (UUIDs, framing, `0x0130`/`0x0230`/`0x0207`/`0x020D` commands, and macOS `IOBluetooth` + WidgetKit CLI caveats)? Read **[docs/PROTOCOL.md](docs/PROTOCOL.md)**.

---

## Disclaimer

This is an independent open-source project and is not affiliated with, endorsed by, or sponsored by vivo Mobile Communication Co., Ltd. or Apple Inc. All product names and trademarks belong to their respective owners.

## License

Released under the [MIT License](LICENSE).
