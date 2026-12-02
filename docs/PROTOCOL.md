# vivo / iQOO TWS Bluetooth Control Protocol (GAIA over RFCOMM)

This document summarizes the BR/EDR RFCOMM + Qualcomm GAIA v1/v2 control protocol shared across **vivo TWS** and **iQOO TWS** wireless earbuds (including Qualcomm QCC platforms such as TWS 2 / TWS 3 / TWS 3 Pro / TWS 4 and BES platforms such as TWS 5 / TWS 5 Hi-Fi / TWS 5 Pro that retain the same GAIA framing in firmware).

---

## 1. Transport Layer (BR/EDR RFCOMM)

### 1.1 Device Discovery
Paired devices can be identified via SDP Service UUIDs or device name heuristics:
- **Primary vivo Service UUIDs**:
  - `00000837-D102-11E1-9B23-00025B00A5A5` (`GAIA_NEO`)
  - `A5A5005B-0200-239B-E111-02D137080000` (`GAIA_NEO_COMPAT`, reversed byte order)
  - `8486EB04-D102-11E1-9B23-00025B00A5A5` (vivo TWS marker UUID)
  - `8486EB03-D102-11E1-9B23-00025B00A5A5` (vivo TWS marker UUID)
- **Fallback RFCOMM UUIDs** (in priority order):
  1. `00000837-D102-11E1-9B23-00025B00A5A5` (`GAIA_NEO`)
  2. `A5A5005B-0200-239B-E111-02D137080000` (`GAIA_NEO_COMPAT`)
  3. `00001101-0000-1000-8000-00805F9B34FB` (Standard `SPP`)
  4. `00001107-D102-11E1-9B23-00025B00A5A5` (`GAIA_LEGACY`)

On macOS (`IOBluetooth`), query `IOBluetoothDevice.getServiceRecord(for:)` in the order above and extract the RFCOMM Channel ID (e.g. CID `11` on TWS 3 Pro) via `getRFCOMMChannelID(_:)`.

---

## 2. Frame Format (Big-Endian)

All multi-byte integer fields use **Big-Endian** byte order.

| Offset | Size | Field | Description |
|---|---|---|---|
| `0` | 1 | `SOF` | Fixed start-of-frame marker `0xFF` |
| `1` | 1 | `Version` | Protocol version (`0x01` before handshake; use returned version afterwards, e.g. `0x03`) |
| `2` | 1 | `Flags` | Bitmask: `bit0 (0x01)` = trailing 1-byte XOR checksum; `bit1 (0x02)` = 2-byte extended payload length |
| `3` | 1 (or 2) | `PayloadLen` | Payload byte count `N` (excludes the 8-byte header) |
| `4..5` | 2 | `VendorID` | `0x000A` = Qualcomm GAIA Core; `0x001B` = vivo Vendor Commands |
| `6..7` | 2 | `CommandWord` | `bit15 (0x8000)` = ACK/response flag; `bits 0..14` = 15-bit Command ID |
| `8..8+N-1` | `N` | `Payload` | Command payload; for ACK frames, `Payload[0]` is status (`0x00` = success) and data starts at `Payload[1]` |
| `8+N` (opt) | 1 | `Checksum` | Present if `Flags & 0x01 != 0`; byte-wise XOR of all preceding bytes in the frame |

### Stream Decoding
Because RFCOMM delivers an unframed byte stream, frames must be parsed incrementally:
1. Discard bytes until `SOF == 0xFF`.
2. Read `Version`, `Flags`, and 1-byte (or 2-byte if `Flags & 0x02 != 0`) `PayloadLen`.
3. Compute `totalLen = 8 + PayloadLen + (lenExt ? 1 : 0) + (hasChecksum ? 1 : 0)`.
4. Collect remaining bytes, verify XOR checksum if enabled, then split `VendorID`, `CommandWord`, and `Payload`.

---

## 3. Command Reference

### 3.1 Handshake — Get API Version (`0x000A : 0x0300`)
- **Request**: `FF 01 00 00 00 0A 03 00`
- **Response (`0x8300`)**: `Payload[0] == 0x00`, `Payload[1]` = negotiated GAIA version (e.g. `0x03`).

### 3.2 Noise Control — Query (`0x001B : 0x0230`) & Set (`0x001B : 0x0130`)

#### Query Current Mode
- **Request**: `FF 01 00 00 00 1B 02 30`
- **Response (`0x8230`)**:
  - `Payload[0]`: status (`0x00` = OK)
  - `Payload[1]`: `noiseMode`
    - `0` = **Active Noise Cancellation (ANC / 降噪)**
    - `1` = **Off (关闭)**
    - `2` = **Transparency (通透)**
    - `4` = **Adaptive / Auto (自适应)** *(newer models such as TWS 4 / TWS 5)*
  - `Payload[2]`: `ancLevel`
    - `0` = Standard (常规)
    - `1` = Low (轻度)
    - `2` = Deep (深度)
    - `3` = Smart Dynamic (智能动态)
  - `Payload[3]` *(3-byte & 7-byte models)*: `transparentEffect`
    - `1` = Standard (标准通透)
    - `2` = Vocal Enhance (人声增强)
    - `3` = Clear (清晰通透)
  - `Payload[4..7]` *(7-byte newer models)*: extended firmware noise-control parameters.

#### Switch Mode (Adaptive Multi-Generation Payload)
- **Request**: `Vendor = 0x001B`, `Cmd = 0x0130`
- Different vivo / iQOO TWS generations expect **2, 3, or 7 bytes** of payload:
  - **2 bytes** (older models e.g. TWS 2): `[noiseMode, ancLevel]`
  - **3 bytes** (TWS 3 / TWS 3 Pro / iQOO TWS 1): `[noiseMode, ancLevel, transparentEffect]`
  - **7 bytes** (newer adaptive models e.g. TWS 4 / TWS 5): `[noiseMode, ancLevel, transparentEffect, ...trailingBytes]`
- **Best practice (implemented in `VivoTWS`)**: Cache the exact raw bytes returned by `0x8230` (excluding `Payload[0]`), overwrite bytes `0..2` as needed, and preserve any trailing bytes verbatim.
- **Wear-required rejection**: If the ACK returns `Payload[1] == 0x03 && Payload[2] == 0x00`, the earbuds rejected the mode change because neither earbud is worn in-ear.

### 3.3 Battery, Wear State & Unsolicited Events (`Vendor = 0x001B`)

| Feature | Command ID | Request (`ver=1`) | ACK Data (`Payload[0] == 0x00`) |
|---|---|---|---|
| Query Battery | `0x0207` | `FF 01 00 00 00 1B 02 07` | `[1]=Left (int8, -1=unknown)`, `[2]=Right`, `[3]=Case`, `[4]=chargeMask` |
| Query Wear State | `0x020D` | `FF 01 00 00 00 1B 02 0D` | `[1]=mask` (`0x04`=Left in-ear, `0x08`=Right in-ear) |
| Query Firmware | `0x0209` | `FF 01 00 00 00 1B 02 09` | Left / Right / Case firmware version bytes |
| Query Platform | `0x021B` | `FF 01 00 00 00 1B 02 1B` | Length-prefixed chipset & project ID string |
| Event Notify | `0x4003` | *(earbud → host)* | Reply with ACK `0xC003`, payload `[0x00]` |

---

## 4. macOS `IOBluetooth` Implementation Notes

1. **Cached RFCOMM Channel Pitfall**: After an earbud reconnects, `IOBluetoothDevice.openRFCOMMChannelAsync` may silently reuse an existing cached channel (`Corresponding RFCOMM Channel found`) without firing `rfcommChannelOpenComplete`. Always attach `setDelegate(self)`, check `channel.isOpen()` directly, and guard opening with a watchdog timer.
2. **Multipoint Reconnect Busy Window (`0x391` / Error 913)**: Right after ACL reconnect, earbuds (or a paired phone holding GAIA) may reject RFCOMM opens for 10–20 seconds. Use silent exponential backoff for passive reconnect sync and release the RFCOMM channel after ~20s idle so multipoint devices do not contend.
3. **WidgetKit Extension Entry Point without Xcode**: When compiling a macOS `.appex` directly with `swiftc`, pass `-Xlinker -e -Xlinker _NSExtensionMain` so `ExtensionFoundation` initializes before `WidgetBundle.main()` runs; otherwise `chronod` fails descriptor discovery with `NSCocoaErrorDomain Code=4099`.
