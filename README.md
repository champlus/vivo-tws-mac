<div align="center">

# vivo TWS for macOS

Native macOS desktop widget & menu bar controller for **vivo / iQOO TWS** earbuds — real-time battery & one-click **ANC / Transparency / Off** over Bluetooth RFCOMM.

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Universal](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-Universal-007AFF?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

English | [简体中文](README_ZH.md)

<img src="docs/assets/preview.png" alt="vivo TWS macOS Widget Preview" width="600" />

</div>

## Highlights

- **Apple Native Style**: Small (2×2) & Medium (4×2) WidgetKit cards + minimal menu bar popover, with Light, Dark, and Desktop Monochrome glass support.
- **Universal vivo / iQOO TWS**: Adapts automatically to 2 / 3 / 7-byte GAIA `0x0130` payloads — supports **vivo TWS 2 / 3 / 3 Pro / 4 / 4 Hi-Fi / 5 / 5 Hi-Fi / 5 Pro** and **iQOO TWS 1 / 2** *(verified on TWS 3 Pro; non-ANC models show battery & connection only)*.
- **Zero Polling & Multipoint Friendly**: Event-driven `IOBluetooth` (`0.0%` idle CPU), auto-releases RFCOMM after 20s idle so your Mac and phone never conflict.
- **No Xcode Needed**: Builds directly with macOS Command Line Tools (`swiftc`).

## Install

### Download Release
1. Download **`VivoTWS-macOS-universal.zip`** from [Releases](https://github.com/champlus/vivo-tws-mac/releases) and move `VivoTWS.app` to `/Applications/`.
2. Clear Gatekeeper quarantine once, then launch the app:
   ```bash
   xattr -cr /Applications/VivoTWS.app && open /Applications/VivoTWS.app
   ```
3. Right-click desktop → **Edit Widgets…** → search **`vivo TWS`**.

### Build from Source
```bash
git clone https://github.com/champlus/vivo-tws-mac.git && cd vivo-tws-mac
./build-mac.sh --install             # native arch
./build-mac.sh --universal --install # Apple Silicon + Intel
```

## Protocol & License

Full Bluetooth RFCOMM + Qualcomm GAIA (`0x001B`) reverse-engineering notes are in [docs/PROTOCOL.md](docs/PROTOCOL.md).  
Independent open-source project (not affiliated with vivo or Apple). Released under the [MIT License](LICENSE).
