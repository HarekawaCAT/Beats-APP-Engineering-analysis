# Beats App (com.apple.bnd v2.10.1 / 24100) — ANC 控制机制逆向报告

分析对象：`D:\Huawei Share\Huawei Share\com.apple.bnd.apk`
SHA256：`D30FA57F58B628D1D952299D1A695CCA312E75B397FB2775993FB113BACFCC49`
大小：104,000,523 字节（99.18 MB）

---

## 0. 结论摘要

**Beats Solo Pro 的 ANC 控制不走 AirPods 那套经典蓝牙 AAP（L2CAP PSM 0x1001），而是走 "B2P" 协议，载体是 BLE GATT。**

这有两个直接后果：

1. 之前那套 `MagicAAP` 社区驱动（内核级 L2CAP）对 Beats **原理上就不适用** —— 它不是缺陷，是走错了协议栈。
2. **BLE GATT 是用户态可访问的**（Windows 提供 `Windows.Devices.Bluetooth.GenericAttributeProfile`），所以理论上 **不需要任何内核驱动** 就能在 Windows 上实现 Beats 的 ANC 控制 —— 前提是拿到 B2P 的帧定义。

---

## 1. 三种协议与产品映射

APK 声明支持三种传输协议（`assets/supported_protocols.json`）：

```json
["BCD", "B2P", "BTP"]
```

对应三个 native 库：`libBcdAdapter.so` / `libB2pAdapter.so` / `libBtpAdapter.so`

选路逻辑（`com/apple/vienna/v4/coreutil/model/data/Product.java:41-47`）：

```java
public final BeatsBase.e d() {
    int i10 = this.mProductProtocol;          // 来自 assets/products_offline.json 的 protocol_id
    if (i10 != 2) return i10 != 4 ? BeatsBase.e.BCD : BeatsBase.e.B2P;
    return BeatsBase.e.BTP;
}
```

即：

| protocol_id | 适配器 | 传输 | 典型产品 |
|---|---|---|---|
| 2 | `BtpAdapter` | 经典蓝牙 | Beats Pill⁺ (9728) |
| 4 | **`B2pAdapter`** | **BLE GATT** | **Beats Solo Pro (8204)**、Fit Pro、Studio Pro、Solo 4、Powerbeats Pro |
| 其它 (3) | `BcdAdapter` | 经典蓝牙（BIXAND） | Solo³、Studio³、Powerbeats³、Beats Flex |

**Beats Solo Pro：`product_id = 8204`，`protocol_id = 4` → B2P。**

能力声明（`assets/products_descriptor.json`）：

```
id=8204   features=7   ANC-related=['ANC', 'Transparency']
```

即 Solo Pro 支持 **ANC + Transparency**，**不支持 Adaptive**（对比 8221 Powerbeats Pro 有 17 项、含 GAPARequired / ButtonModeAssistantANC）。

---

## 2. 传输层：BLE GATT

GATT 客户端实现：`b5/f.java`（混淆包名，但字段常量完整）

| 角色 | UUID |
|---|---|
| 服务 | `78dfa50a-fca4-98b8-c24a-9d5e0b651547`（默认）<br>`4715650b-5e9d-4ac2-b898-a4fc0aa5df78`（`f2956i` 为真时） |
| 特征值 | `94110001-6d9b-4225-a4f1-6a4a7f01b0de` |
| CCCD | `00002902-0000-1000-8000-00805f9b34fb` |

- 特征值被设为 **INDICATION**（`ENABLE_INDICATION_VALUE`），不是 notification — 见 `b5/f.java:233/238`
- 连接使用 `connectGatt(..., transport=1)` = `TRANSPORT_LE`

### 写入格式（`b5/f.java:274-306`）

```java
byte[] bArrP = ha.e.P(new byte[]{1}, bArr);   // 帧前加 1 字节 0x01
bluetoothGatt.writeCharacteristic(characteristic, bArrP, 2);
```

**GATT 载荷 = `0x01` ‖ B2P 帧**

写入类型参数为 `2`（Android 常量 `WRITE_TYPE_SIGNED`）—— 这一点需要实测确认，若确为签名写，则链路必须已绑定并具备签名密钥。

### 读取格式（`b5/f.java:106/123`）

```java
eVar.d(ha.e.L(value, 1, value.length));   // 去掉首字节后交给上层
```

即通知回来的数据同样剥掉第 1 个字节，剩余部分是 B2P 帧。

### 分发到 native

`B2pAdapter` 有两条入口：
- `b2pOnGattReceivedBytes(long, byte[])` — GATT 路径
- `b2pReceivedBytes(long, byte[], int)` — 流式（经典）路径

说明 B2P 帧格式在两种载体上是同一套，只是封装不同。

---

## 3. ANC 相关的 B2P 命令（从 `libB2pAdapter.so` 字符串提取）

```
B2P_CMD_LISTENING_MODE_LEVEL_GET
B2P_CMD_LISTENING_MODE_LEVEL_SET
B2P_CMD_LISTENING_MODE_LEVEL_NOTIFY
B2P_RSP_LISTENING_MODE_LEVEL_GET / _SET / _NOTIFY

B2P_CMD_LISTENING_MODE_ROTATION_GET
B2P_CMD_LISTENING_MODE_ROTATION_SET
B2P_RSP_LISTENING_MODE_ROTATION_GET / _SET

B2P_CMD_ONE_BUD_ANC_MODE_GET
B2P_CMD_ONE_BUD_ANC_MODE_SET
B2P_RSP_ONE_BUD_ANC_MODE_GET / _SET
```

模式枚举字符串（`.data.rel.ro` 字符串表）：

```
NATURAL listening mode        ← "关闭"（自然声）
ANC listening mode
TRANSPARENCY listening mode
UNKNOWN listening mode
invalid listening mode %d
```

其它相关命令（同库）：`B2P_CMD_BUTTON_MODE_GET/SET`、`B2P_CMD_DEVICE_CAPABILITIES_GET`、
`B2P_CMD_AUTH`、`B2P_CMD_BUD_LOCATION_*`、`B2P_CMD_BATT_*`、`B2P_CMD_DFU_*`。

私有源码路径（调试字符串）：`/Library/Caches/com.apple.xbs/Sources/B2PAnd/B2PAnd-9/make/jni/b2p.c`

---

## 4. Java 侧调用链

```
UI (Compose) 
  → m6.a.c 枚举（AncOff / AncTransp / AdvancedAncOffTransp / AdvancedAncFullOptions / AncOn …）
  → BeatsBase.c 接口方法（混淆名，如 H0(int)）
  → B2pAdapter.b2pSetListeningMode(long handle, int mode)      ← B2pAdapter.java:330
     B2pAdapter.b2pSetListeningModeRotation(long, int)         ← :196
     B2pAdapter.b2pSetOneBudAncMode(long, boolean)             ← :490
  → libB2pAdapter.so（native）
  → B2P_CMD_LISTENING_MODE_LEVEL_SET
  → GATT 写入 (0x01 ‖ frame) 到特征值 94110001-...
```

`m6.a.c` 枚举（`m6/a.java:165-170`）是「按键循环里允许出现哪些模式」的组合模型，与 `B2P_CMD_LISTENING_MODE_ROTATION_*` 一一对应：

```
AncOff, AncTransp, AncOn(?),
AdvancedAncOnOff, AdvancedAncOnTransp,
AdvancedAncOffTransp, AdvancedAncFullOptions
```

其中 `AdvancedAncFullOptions` = ANC/Transparency/Off 全开；`AdvancedAncOffTransp` = 仅 Off+Transparency。

---

## 5. 与 AirPods AAP 的对比

| 维度 | AirPods (AAP) | Beats Solo Pro (B2P) |
|---|---|---|
| 传输 | 经典蓝牙 L2CAP PSM `0x1001` | **BLE GATT** |
| 加密 | 明文（握手后） | 疑似签名写（待验证） |
| 帧头 | `04 00 04 00` + opcode + id | `0x01` 封装前缀 + B2P 帧 |
| 噪声控制 ID | `0x0D`（listening mode） | `B2P_CMD_LISTENING_MODE_LEVEL_SET`（数值未知） |
| 模式取值 | Off=01 / ANC=02 / Transp=03 / Adaptive=04 | NATURAL / ANC / TRANSPARENCY（数值未知） |
| Windows 用户态可达 | ❌ 需内核驱动 | ✅ 理论可达 |

---

## 6. 尚未解决 / 下一步

**未知：B2P 帧的字节级格式（opcode 数值、长度字段、payload 布局）。**

已知它不在一张静态对照表里（`.data.rel.ro` 只有字符串表），需要反汇编 `.text`（80,176 字节）：

1. 定位 `Java_com_apple_beats_adapters_B2pAdapter_b2pSetListeningMode` 导出符号（`.dynstr` 中存在）
2. 从该函数追到 `B2P_CMD_LISTENING_MODE_LEVEL_SET` 的封包函数
3. 读出 opcode 立即数与 payload 写入序列

工具建议：Ghidra（ARM64）或 `capstone`（需自己准备 Python 轮子，pip 在本机被 TLS 拦）。

**实测验证路径（不需要反汇编也能试）：**
- 用任意 Windows BLE 工具（如 `Bluetooth LE Explorer`）连上 Solo Pro
- 订阅服务 `78dfa50a-…` 的特征值 `94110001-…`
- 抓一次手机 App 改 ANC 时的 GATT 流量（Android HCI snoop log），即可直接看到完整帧

**最优路径**：Android 开发者选项开「蓝牙 HCI 监听日志」→ 用手机 App 切一次 ANC → 取 `btsnoop_hci.log` → Wireshark 直接读出 `0x01 ‖ frame` 的完整字节。这比反汇编快得多。

---

## 7. 附：分析过程留痕

| 步骤 | 命令/工具 | 产物 |
|---|---|---|
| 结构扫描 | `scan.py` | 2336 entries，单 dex 3.8MB，4 组 ABI |
| 资产解析 | `assets_detail.py` | protocol/product 映射表 |
| 反编译 | jadx 1.5.7（`JADX_CONFIG_DIR` 指向工作区） | 3297 个 .java |
| 字符串挖掘 | `analyze2.py` | 命令名、UUID、枚举 |
| 段表解析 | `parse_tables.py` | `.data.rel.ro` 字符串表、错误码表 |

工作目录：`E:\DeepseekWorkspace\beats-apk\`

---

## 8. 补充：opcode 表（ARM64 反汇编实证，capstone 5.0.9）

反汇编 `libB2pAdapter.so`（`.text` 80,176 字节 / 20,044 条指令），从各 JNI 函数的
`mov w1, #imm` 立即数中提取命令码。签名统一为
`b2p_send_command(handle /*x0*/, opcode /*w1*/, payload /*x2*/, len /*w3*/)`。

### ANC / 噪声控制

| 功能 | opcode | payload | 来源函数 |
|---|---|---|---|
| **读当前降噪模式** | **`0x0158`** | 1 字节（`0x01` 或 `0x02`，两段读） | `b2pGetListeningMode` @0xc4c0 |
| **设降噪模式** | **`0x015A`** | **2 字节：`[mode, 0x64]`** | `b2pSetListeningMode` @0xc434 |
| 读按键循环配置 | `0x018A` | 0 字节 | `b2pGetListeningModeRotation` @0xcc1c |
| 设按键循环配置 | `0x018C` | 1 字节 | `b2pSetListeningModeRotation` @0xcba4 |
| 读单耳 ANC | `0x047C` | 0 字节 | `b2pGetOneBudAncMode` @0xd3d4 |
| 设单耳 ANC | `0x047E`（推定，0x47C+2） | 1 字节 | `b2pSetOneBudAncMode` @0xd354 |
| 读按键模式 | `0x046A` | 0 字节 | `b2pGetButtonMode` @0xca4c |
| 设按键模式 | `0x0468` | 4 字节 | `b2pSetButtonMode` @0xc9e4 |

### `b2pSetListeningMode` 的完整机器码（决定性证据）

```asm
0x0c44c  cmp   w3, #3          ; mode 必须 < 3
0x0c454  b.lo  #0xc478
0x0c458  adrp  x1, #0x1f000    ; 错误分支：b2p_printf(..., "invalid listening mode %d")
0x0c46c  bl    #0xa090
0x0c478  mov   x0, x2          ; x0 = handle
0x0c47c  strb  w3, [sp]        ; payload[0] = mode
0x0c480  mov   w8, #0x64
0x0c484  mov   x2, sp          ; x2 = payload
0x0c488  mov   w1, #0x15a      ; *** opcode = 0x15A ***
0x0c48c  mov   w3, #2          ; len = 2
0x0c490  strb  w8, [sp, #1]    ; payload[1] = 0x64 (100)
0x0c494  bl    #0xad24         ; b2p_send_command
```

### 模式取值（`cmp w3, #3` 只允许 0/1/2，配合 `.data.rel.ro` 枚举表）

| 值 | 含义 | 证据 |
|---|---|---|
| `0` | NATURAL（关闭） | +0x270 → "NATURAL listening mode" |
| `1` | ANC | +0x278 → "ANC listening mode" |
| `2` | TRANSPARENCY | +0x280 → "TRANSPARENCY listening mode" |

### 其它已确认 opcode

`battery 0x0430`、`in-ear get 0x014C / set 0x014A`、`name 0x012C`、`product id 0x013A`、
`capabilities 0x0144`、`bud location 0x0478`、`charge state 0x03E6`、`mic mode 0x0150/0x014E`、
`magic number 0x0160`、`serial 0x0114`、`GAPA cert 0x01CE`、`heart rate 0x0364/0x036A`、
`in-case tones 0x050C/0x050A`、`active source 0x01B8`、`end call 0x01AC/0x01AE`、
`call v2 0x01C6/0x01C8`、`transfer 0x0122`、`auth challenge 0x01D2`

### 帧完整性

库内含 `b2p_crc32_calc`（表驱动 CRC-32，表在 `b2p_crc32tab`，1024 字节），
说明 B2P 帧带 CRC-32 校验。CRC 初值为 `0`（`mov w0, wzr`），未做前置取反。

**尚未解析**：外层帧头布局（长度字段位置、CRC 覆盖范围）在
`b2p_link_send_or_queue_packet`（@0x1b1b4，1548 字节）中，需继续反汇编。

---

## 9. 修正：传输载体尚未定死（第 2 节结论需降级）

第 2 节把 B2P 判定为「BLE GATT」证据不足，实测推翻了这一点：

```
Windows: BluetoothLEDevice.FromBluetoothAddressAsync(f4:0e:01:c9:19:67)
  AddressType=Unspecified / Public / Random  ->  全部返回 null
（同时音频端点显示 CAT の Solo Pro 处于活动状态，耳机开着且经典蓝牙已连）
```

同时 APK 里存在**第二条**传输路径：

| 文件 | 内容 | 含义 |
|---|---|---|
| `b5/f.java` | CCCD `0x2902`、`writeCharacteristic`、`b2pOnGattReceivedBytes` | BLE GATT 路径（可能仅用于固件 UARP，见 `FirmwareTransferOverGatt` 能力位） |
| `w2/a.java:10` | `UUID.fromString("00001101-...")` | **经典蓝牙 SPP/RFCOMM 路径** |
| `BeatsBase` | `mSocketRunnable` 字段 | 基类本身跑的是一个 socket 线程 |

`B2pAdapter` 同时提供 `b2pReceivedBytes(long, byte[], int)`（流式）和
`b2pOnGattReceivedBytes(long, byte[])`（GATT）两种入口 —— 说明 B2P 帧格式与载体解耦，
**Solo Pro 很可能走 RFCOMM/SPP，GATT 只是备用/固件通道**。

### 定论实验（任一即可）

1. 断开耳机与 Windows 的蓝牙音频连接，保持耳机开机，再试
   `FromBluetoothAddressAsync` —— 若变 non-null，则 BLE 路径存在，只是不能在经典连接时并发。
2. 直接用 Winsock `AF_BTH` + `BTHPROTO_RFCOMM` 连 SPP 服务 `00001101-...`
   —— Windows 原生支持，同样**不需要驱动**。

注意：即使结论是 RFCOMM，**「用户态、零驱动」这个判断依然成立**，
只是 API 从 WinRT GATT 换成 Winsock `AF_BTH`。
