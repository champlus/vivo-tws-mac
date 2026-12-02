<div align="center">

# vivo TWS for macOS

为 **vivo / iQOO TWS** 耳机打造的 macOS 原生桌面小组件与极简菜单栏控制工具，通过蓝牙 RFCOMM 实时读取电量并一键切换 **降噪 / 通透 / 关闭**。

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Universal](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-Universal-007AFF?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

[English](README.md) | 简体中文

<img src="docs/assets/preview.png" alt="vivo TWS macOS 小组件预览" width="600" />

</div>

## 特性

- **苹果原生视觉**：小号（2×2）与中号（4×2）WidgetKit 桌面卡片 + 极简菜单栏弹窗，支持浅色、深色及桌面失焦单色玻璃态。
- **全系 vivo / iQOO 耳机自适应**：自动适配 2 / 3 / 7 字节 GAIA `0x0130` 降噪指令，支持 **vivo TWS 2 / 3 / 3 Pro / 4 / 4 Hi-Fi / 5 / 5 Hi-Fi / 5 Pro** 与 **iQOO TWS 1 / 2**（TWS 3 Pro 已实测；无降噪机型仅显示电量与连接状态）。
- **轻量省电、双设备友好**：纯 `IOBluetooth` 事件驱动（空闲 CPU `0.0%`），默认空闲 20 秒释放 RFCOMM 通道，不与手机抢连；支持在菜单栏齿轮中开启「登录时自动启动」与「常驻实时同步」。
- **无需 Xcode**：仅用系统自带 Command Line Tools（`swiftc`）即可一行编译。

## 安装

### 直接下载
1. 前往 [Releases](https://github.com/champlus/vivo-tws-mac/releases) 下载 **`VivoTWS-macOS-universal.zip`**，解压后拖入 `/Applications/`。
2. 首次运行前在终端解除隔离标记并打开：
   ```bash
   xattr -cr /Applications/VivoTWS.app && open /Applications/VivoTWS.app
   ```
3. 桌面右键 → **编辑小组件…** → 搜索 **`vivo TWS`** 添加到桌面。

### 源码编译
```bash
git clone https://github.com/champlus/vivo-tws-mac.git && cd vivo-tws-mac
./build-mac.sh --install             # 编译当前架构并安装
./build-mac.sh --universal --install # 编译 Apple Silicon + Intel 通用版
```

## 协议文档与许可

完整蓝牙 RFCOMM + GAIA 协议分析见 [docs/PROTOCOL.md](docs/PROTOCOL.md)。  
独立开源项目（与 vivo / Apple 无官方关联），基于 [MIT License](LICENSE) 开源。
