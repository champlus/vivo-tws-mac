<div align="center">

# vivo TWS for macOS

**为 vivo / iQOO TWS 耳机打造的 macOS 原生桌面小组件与菜单栏控制工具**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%2F%20Sequoia)-000000?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Arch](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-Universal-007AFF?logo=apple&logoColor=white)](https://github.com/champlus/vivo-tws-mac/releases)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20WidgetKit-F05138?logo=swift&logoColor=white)](https://github.com/champlus/vivo-tws-mac)
[![License](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

[English](README.md) | 简体中文

<br />

<img src="docs/assets/preview.png" alt="vivo TWS macOS 原生桌面小组件预览（浅色 & 深色模式）" width="660" />

</div>

---

## 项目简介

vivo / iQOO 蓝牙耳机在 Mac 上可以正常听歌，但一直**没有官方 macOS 客户端**，看不了实时电量，也无法在电脑上直接切换**降噪 / 通透 / 关闭**。

**vivo TWS for macOS** 基于逆向整理的经典蓝牙 RFCOMM + GAIA 控制协议，用原生 SwiftUI + WidgetKit + `IOBluetooth` 打造了接近苹果第一方「电池 × 控制中心」体验的桌面小组件与极简菜单栏工具：

- **纯苹果原生视觉**：macOS 电池圆环 + **SF Pro Rounded** 大号电量 + 控制中心 AirPods 同款 SF Symbols，完整适配浅色、深色以及桌面失焦后的单色玻璃态。
- **桌面一键切换**：支持小号（2×2）与中号（4×2）桌面小组件，点击即可静默切换 **降噪 / 通透 / 关闭**，不弹窗、不抢焦点、不占 Dock。
- **极简菜单栏控制**：224pt 紧凑型控制中心弹窗，支持降噪深度（深度 / 常规 / 轻度 / 智能）与通透模式（标准 / 清晰 / 人声）细档位切换。
- **自适应全系 vivo / iQOO 耳机**：自动匹配 `GAIA_NEO` / `SPP` / `GAIA Legacy` 服务通道，并按耳机实际返回的 `0x0230` 字节长度自适应 **2 / 3 / 7 字节** `0x0130` 降噪指令，兼容 TWS 2 / 3 / 4 / 5 及 iQOO TWS 系列。
- **轻量、省电、双设备友好**：纯蓝牙事件驱动（无轮询，空闲 CPU `0.0%`）；默认空闲 20 秒自动释放 RFCOMM 通道，不与手机双设备抢连；内置重连退避重试与休眠唤醒恢复机制。
- **无需安装完整 Xcode**：仅需 macOS Command Line Tools 即可一行脚本编译出 Apple Silicon + Intel 通用二进制（Universal Binary）。

---

## 支持型号

凡采用经典蓝牙 **RFCOMM + GAIA (`Vendor = 0x001B`)** 协议的 vivo / iQOO 耳机均可自动识别并自适应协议长度：

| 系列 | 代表型号 | 电量与状态 | 降噪 / 通透 / 关闭 | 说明 |
|---|---|---|---|---|
| **vivo TWS 3 系列** | vivo TWS 3、**vivo TWS 3 Pro** | ✅ 已实机验证 | ✅ 已实机验证 | 3 字节 `0x0130` 指令 |
| **vivo TWS 4 系列** | vivo TWS 4、vivo TWS 4 Hi-Fi | ✅ 支持 | ✅ 支持 | 自适应 3/7 字节，兼容自适应模式 |
| **vivo TWS 5 系列** | vivo TWS 5、TWS 5 Hi-Fi、TWS 5 Pro | ✅ 支持 | ✅ 支持 | 恒玄固件沿用同一套 GAIA RFCOMM 协议 |
| **vivo TWS 2 系列** | vivo TWS 2 | ✅ 支持 | ✅ 支持 | 自动降级适配 2 字节 `0x0130` |
| **iQOO TWS 系列** | iQOO TWS 1、1 Pro、2 | ✅ 支持 | ✅ 支持 | 共用 vivo GAIA UUID 与指令集 |
| **无降噪款** | vivo TWS Air、TWS Neo、TWS 1 | ✅ 支持 | — | 仅支持连接状态与电量读取 |

> 已在 Apple Silicon Mac（macOS 15 Sequoia）+ **vivo TWS 3 Pro** 上完整实测通过，欢迎其他型号用户提交反馈或 PR。

---

## 安装方式

### 方式一：直接下载预编译版本（推荐）

1. 前往 [Releases](https://github.com/champlus/vivo-tws-mac/releases) 下载 **`VivoTWS-macOS-universal.zip`**。
2. 解压后将 **`VivoTWS.app`** 拖入 `/Applications/`（应用程序）文件夹。
3. 由于个人开源构建未使用付费 Apple 开发者签名，首次打开前在终端执行一次解除隔离标记：
   ```bash
   xattr -cr /Applications/VivoTWS.app
   ```
4. 打开 **`VivoTWS.app`**（顶部菜单栏会出现耳机图标），如有提示请允许蓝牙权限。
5. 在桌面右键 → **编辑小组件…** → 搜索 **`vivo TWS`** → 将小号或中号小组件拖到桌面即可。

### 方式二：源码编译（无需安装 Xcode）

仅需 macOS 14.0+ 和系统自带的 Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/champlus/vivo-tws-mac.git
cd vivo-tws-mac

# 编译当前架构并自动安装、注册 WidgetKit 小组件
./build-mac.sh --install

# 或编译 Apple Silicon + Intel 通用二进制（Universal Binary）
./build-mac.sh --universal --install
```

---

## 使用说明

- **推荐开启「登录时自动启动」**：点击菜单栏耳机图标 → 左下角齿轮 `⚙` → 勾选「登录时自动启动」。空闲 CPU 为 `0.0%`，耳机每次连接/断开 Mac 都会自动刷新桌面小组件。
- **「常驻实时同步」开关**：默认关闭（按需连接 + 20 秒空闲自动释放通道），适合同时连手机和 Mac 的双设备场景；若希望捏耳机柄切换模式时 Mac 桌面小组件也即时同步，可在 `⚙` 菜单中开启。
- **点击电池圆环**：无论在桌面小组件还是菜单栏弹窗里，点击左侧电池环都会静默重新同步一次耳机状态。

---

## 协议文档与技术细节

完整的蓝牙 RFCOMM UUID 优先级、GAIA v1/v2 帧结构、`0x0130` / `0x0230` / `0x0207` / `0x020D` 指令详解，以及 macOS `IOBluetooth` 缓存通道坑与无 Xcode 编译 WidgetKit（`-e _NSExtensionMain`）经验，请查看 **[docs/PROTOCOL.md](docs/PROTOCOL.md)**。

---

## 免责声明

本项目为独立开源工具，与维沃移动通信有限公司（vivo）及 Apple Inc. 无任何官方关联。

## 开源协议

基于 [MIT License](LICENSE) 开源。
