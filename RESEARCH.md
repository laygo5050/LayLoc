# Reukix/Reloc 深度技术研究报告 (RESEARCH.md)

> **研究范围**：`https://github.com/Reukix/Reloc` 完整 Git 历史（`main` 分支 14 个提交、8 个 Release Tag `v1.0.0`–`v1.0.7`）、全部公开 Swift/Objective-C 源码（82 个文件）、构建配置（`project.yml` / `Info.plist`）以及 GitHub Issues #1–#56。
> **研究目的**：彻底理解 iOS 外设级定位（iAP2 / MFi-v3 / NMEA-0183 / CoreAccessories）及开发者定位模拟的真实技术原理、调用链、凭据依赖、系统限制与合法边界，为 LayLoc 的可替换架构设计与工程实现提供依据。

---

## 1. 仓库元数据与历史演进路线

- **上游仓库**：`Reukix/Reloc`（许可证：`GNU Affero General Public License v3.0 / AGPL-3.0-only`）
- **开发状态**：作者于 `0c96a84`（2026-11-30）宣布停止更新与维护（Stop Updating & Maintenance）。
- **分支与标签**：仅 `main` 分支，共 8 个版本标签：`v1.0.0`、`v1.0.1`、`v1.0.2`、`v1.0.3`、`v1.0.4`、`v1.0.5`、`v1.0.6`、`v1.0.7`。

### 关键架构分水岭（`v1.0.0–v1.0.2` vs `v1.0.3–v1.0.7`）

通过 `git diff v1.0.2 v1.0.3` 可以确认，Reloc 经历过一次**彻底的底层传输层重构**：

1. **第一代架构（`v1.0.0` – `v1.0.2`）：Remote Pairing + Lockdown TLS 回环**
   - 依赖 Rust 编译产物 `Vendor/RelocDeviceBridge.xcframework`（`Rust/RelocDeviceBridge/src/lib.rs`）及 ObjC 类 `RLLockdownClient`、`RLPairingRecord`、`RLTLSSocket`。
   - 必须依赖外部 VPN 回环工具（`LocalDevVPN` 分配 `10.7.0.1`）与电脑导出的设备配对记录（`.plist` / `.rppairing`）。
   - 连接流程：`RemotePairing`（端口 `49152`）→ TLS 双向认证（证书固定）→ 连接系统服务 `com.apple.carkit.service.shim.remote` → 在该信道上跑 iAP2 / MFi-v3 / NMEA-0183。
   - **已知痛点**（见 Issue #4、#7、#9、#13）：蜂窝网络下回环失效、端口/服务发现异常、需要额外电脑配对与占用 VPN 槽位。

2. **第二代架构（`v1.0.3` – `v1.0.7`）：纯本机 `CoreAccessories` 虚拟外设**
   - 在提交 `4c82a17`（`v1.0.3`）彻底删除了 `Rust/RelocDeviceBridge`、`Vendor/RelocDeviceBridge.xcframework`、`RLLockdownClient`、`RLPairingRecord`、`RLTLSSocket`、`DevicePairingCoordinator`、`RemotePairingDiscovery`。
   - 新增 `RLVirtualAccessoryTransport.h/.m` 与 `RLStreamSocket.h/.m`，直接在 App 进程内通过 `dlopen` 加载私有系统框架 `/System/Library/PrivateFrameworks/CoreAccessories.framework/CoreAccessories` 并调用 `ACCTransportClient`。
   - **关键演进（`v1.0.4` – `v1.0.7`）**：
     - `v1.0.4`（`2d375a9`）：放开 `TARGETED_DEVICE_FAMILY: "1,2"` 支持 iPadOS。
     - `v1.0.5`（`448b569`）：**移除静默音频保活（`AVAudioSession`）**，改用纯原生定位后台模式（`UIBackgroundModes: location` + iOS 17+ `CLBackgroundActivitySession`）；新增贴路轨迹模拟、Apple `AppIntents` 快捷指令、最低支持降至 iOS 16.0。
     - `v1.0.6`（`8946413`）：新增手绘轨迹、360° 虚拟摇杆、GPX 1.0/1.1 导入导出、JSON 备份、防回弹代理规则文档（仅屏蔽 `gs-loc.apple.com` 与 `gs-loc-cn.apple.com`）。
     - `v1.0.7`（`31d43fb`）：新增 `NMEATelemetrySynthesizer`（EGM96 粗网格大地水准面差距双线性插值、卫星数 8–12 与 HDOP 0.5–0.9 平滑游走、静止微漂移）、停止前先发 HDOP 35.0 降级报文再发 Void NMEA + `RST` 包、文档分享选择器修复。

---

## 2. 核心技术栈与完整调用链解析

### 2.1 运行时传输层：`CoreAccessories` + `AF_UNIX socketpair`（`RLVirtualAccessoryTransport.m`）

```text
AccessoryLocationSession (Swift)
  └─ IAP2Link (Swift stop-and-wait ARQ)
       └─ RLStreamSocket (ObjC poll() + wakePipe FD)
            ▲  AF_UNIX SOCK_STREAM socketpair (pair[0] <-> pair[1])
            ▼
       RLVirtualAccessoryTransport (ObjC)
         ├─ dlopen("/System/Library/PrivateFrameworks/CoreAccessories.framework/CoreAccessories")
         ├─ NSClassFromString(@"ACCTransportClient") -> +sharedClient
         ├─ 运行时 NSMethodSignature 校验 6 个 selector ABI
         ├─ createConnectionWithType:0 (Virtual) andIdentifier:UUID
         ├─ createEndpointWithTransportType:5 (Generic) andProtocol:4 (iAP2)
         ├─ publishConnectionWithUUID:
         └─ 收发桥接：
              App写出 -> pair[0] -> recv(pair[1]) -> processIncomingData:forEndpointWithUUID: -> accessoryd
              accessoryd回调 -> andDataOutHandler -> send(pair[1]) -> pair[0] -> RLStreamSocket读取
```

- **链路探测握手**：创建 endpoint 后，首先连续发送最多 3 次 6 字节探测帧 `FF 55 02 00 EE 10`，等待系统 `accessoryd` 原样回显（echo）以确认虚拟 iAP2 通道已打通。
- **生命周期序列化**：所有 `createConnection` / `createEndpoint` / `publishConnection` / `destroyEndpoint` / `destroyConnection` 严格串行调度到同一 `DISPATCH_QUEUE_SERIAL` 队列，避免重连竞争导致 `accessoryd` 状态残留。
- **ABI 安全检查**：通过 `methodSignatureForSelector:` 验证每个私有 selector 返回值与参数类型（`@`, `i`, `B`, `@?`），若系统框架缺失（如 Simulator）或 iOS 升级更改了签名，则抛出 `RLVirtualErrorCodeIncompatible (code=2)` 停止重试。

### 2.2 iAP2 链路层协议（`RLIAP2Wire.m` & `IAP2Link.swift`）

1. **链路帧结构（`FF 5A`）**：
   - `Bytes 0..1`：固定帧头魔数 `0xFF 0x5A`
   - `Bytes 2..3`：大端 16 位包总长（无负载固定 `9`，有负载 `9 + payloadLen + 1`；合法范围 `9..4096`，且不能为 `10`）
   - `Byte 4`：控制标志位：`SYN (0x80)`、`ACK (0x40)`、`EAK (0x20)`、`RST (0x10)`
   - `Byte 5`：发送序号 `sequence`（0..255 循环）
   - `Byte 6`：确认序号 `acknowledgement`
   - `Byte 7`：会话 ID `session`（控制会话 `1`，链路控制 `0`）
   - `Byte 8`：8 字节头部二补码校验和（`sum(bytes[0..8]) & 0xFF == 0`）
   - `Payload + Tail Checksum`：若存在负载，末尾追加 1 字节二补码校验和（`sum(payload + tail) & 0xFF == 0`）
2. **控制消息格式（`40 40`）** 与 **TLV 参数格式**：
   - 控制消息：`0x40 0x40` + `uint16 len` + `uint16 messageID` + 参数列表（可跨包拼接，由 `RLIAP2MessageBuffer` 重组）。
   - 参数 TLV：`uint16 totalLen (= 4 + data.len)` + `uint16 paramID` + `data`。
3. **停止等待握手与状态机（`AccessoryLocationSession.swift`）**：
   - **SYN 参数协商**：发送 `version=1, window=1, maxPacket=4096, retransmit=2000ms, cumAck=22ms, maxRetrans=5, maxCumAck=1` 与 session triplet `(id=1, type=0 Control, version=2)`。
   - **MFi-v3 鉴权交互**：
     - 宿主 `accessoryd` 发 `0xAA00` (`RequestAuthenticationCertificate`) → App 回 `0xAA01`（Param 0 = 完整 DER PKCS#7 SignedData 证书容器）。
     - 宿主发 `0xAA02` (`RequestAuthenticationChallengeResponse`，Param 0 = 32 字节预哈希 SHA-256 挑战) → App 回 `0xAA03`（Param 0 = 64 字节原始 `r || s` ECDSA P-256 签名）。
     - 成功收到 `0xAA05` (`AuthenticationSucceeded`)；失败收到 `0xAA04` (`AuthenticationFailed`，判定为致命错误不再无限重试)。
   - **设备能力识别交互**：
     - 宿主发 `0x1D00` (`StartIdentification`) → App 回 `0x1D01` (`IdentificationInformation`)：声明设备名/型号/序列号、`MessagesSentByAccessory = [0xFFFB]`、`MessagesReceivedFromDevice = [0xFFFA, 0xFFFC]`、`USBHostTransportComponent (param 16)`、`LocationInformationComponent (param 22, 支持 GGA=17 与 RMC=18)`。
     - 宿主确认 `0x1D02` (`IdentificationAccepted`) 或拒绝 `0x1D03`。
   - **定位数据流控**：
     - `locationd` 通过 `accessoryd` 下发 `0xFFFA` (`StartLocationInformation`)，携带需要订阅的 sentence ID（`1 = GPGGA`, `2 = GPRMC`）与最小上报间隔参数（`0x8001` / `0x8002`）。
     - App 通过 `0xFFFB` (`LocationInformation`) 周期推送 NMEA 文本。
     - 当所有定位订阅者关闭时，系统下发 `0xFFFC` (`StopLocationInformation`)。

### 2.3 MFi-v3 密码学签名与缺失凭据分析（`RLASN1DER.m` & `RLMFiSigner.m`）

- **源码验证结果**：`RLASN1DER.m` 与 `RLMFiSigner.m` 提供了完整、纯本地的 ASN.1 DER 解析与签名实现：
  1. 解析 PKCS#7 `SignedData`（OID `1.2.840.113549.1.7.2`）提取所有 X.509 证书。
  2. 解包明文 PKCS#8 `PrivateKeyInfo`，严格校验算法 OID 为 `id-ecPublicKey (1.2.840.10045.2.1)` 且曲线参数为 `prime256v1 / secp256r1 (1.2.840.10045.3.1.7)`，提取 SEC1 32 字节私钥标量 `d`。
  3. 遍历非 CA 叶子证书（排除 `BasicConstraints cA == TRUE`），拼接 `0x04 || X(32) || Y(32) || D(32)` 构成 ANSI X9.63 私钥格式传入 `SecKeyCreateWithData`，用自签自验测试（`kSecKeyAlgorithmECDSASignatureDigestX962SHA256`）证明私钥 `d` 与唯一非 CA 叶子证书公钥匹配。
  4. 收到 `0xAA02` 的 32 字节挑战后直接调用 `SecKeyCreateSignature` 并将 DER `SEQUENCE { INTEGER r, INTEGER s }` 转为固定 64 字节 `r || s`。
- **关于 `Reloc/Resources/MFi/certificate.p7b` 与 `identity.pk8`**：
  - **作用**：`certificate.p7b` 是 Apple MFi 根/中间 CA 签发的设备身份证书链，`identity.pk8` 是对应的 EC P-256 私钥。
  - **必要性**：没有由 Apple MFi CA 链签发的有效证书，iOS `accessoryd` 会在 `0xAA02` 校验阶段返回 `0xAA04 (AuthenticationFailed)`，因此这是**真机虚拟外设方案的硬性授权依赖**。
  - **合法获取渠道**：必须加入 **Apple MFi Program** 并通过 MFi 认证流程获得官方签发硬件协处理器或授权测试凭据。原作者在 Issue #3 / #53 中明确未将此凭据提交至源码仓库。
  - **合规结论**：LayLoc **严禁伪造凭据或从第三方 IPA 提取他人私钥**；工程中将 MFi 凭据设为可外部导入的 Keychain 保险库，并提供完全不依赖 MFi 凭据的官方开发者桥接方案（`Tools/LayLocBridge`）作为合法可验证的主通道之一。

### 2.4 NMEA-0183、CoreLocation 接收、远距离筛查与恢复机制

1. **NMEA-0183 报文与拟真合成**：
   - 生成标准 `$GPGGA`（UTC 时间、WGS-84 度分坐标 `ddmm.mmmm`、fix quality `2` 差分 GPS、卫星数 `8..12`、HDOP `0.5..0.9`、海拔、EGM96 粗网格大地水准面差距 `geoidSeparation`）和 `$GPRMC`（速度节、航向角、日期 `ddmmyy`、模式 `D`）并附带 `*XX` XOR 校验和。
   - 当坐标突跳更新时，先发 1 帧 Void 报文重置 `locationd` 卡尔曼滤波器，再触发 5 Hz 快速获取脉冲（fast burst）加速锁定。
2. **CoreLocation 与系统级定位来源标识**：
   - iOS 15+ `CLLocation.sourceInformation` 暴露两个只读系统标识：
     - `isProducedByAccessory`（MFi/iAP2 外设注入为 `true`）
     - `isSimulatedBySoftware`（Xcode / `SimulateLocation` / `pymobiledevice3 dvt` 开发者模拟为 `true`）
3. **`CLNmeaScreener` 与 >15 km 远距离回弹机制（Issues #23, #47, #50, #51）**：
   - 根据 Reloc Issue #50 作者与实测日志，`locationd` 内部的 `CLNmeaScreener` 会把外设传入的 NMEA 坐标与手机真实扫描到的附近 Wi-Fi BSSID（~15 km 阈值）和蜂窝基站/LAC 瓦片（通过 `gs-loc.apple.com` / `gs-loc-cn.apple.com` 查询）做交叉比对。
   - 若差距 >15 km 且真实 Wi-Fi/蜂窝定位置信度高，`CLNmeaScreener` 会拒收外设 NMEA，导致 `@ClxADL` 航位推算在 10–30 秒内滑行、垂直精度膨胀至 `>= 20 m`，随后回弹到真实 GPS。
4. **优雅停止与真实定位恢复**：
   - 停止前按三步清理：① 发送以缓存真实位置为参考的降级 NMEA（`HDOP = 35.0`, `fixQuality = 1`, `satellites = 4`）；② 发送 Void NMEA（`GGA quality=0`, `RMC status=V`）；③ 发送 iAP2 `RST` 控制帧并销毁 `ACCTransportClient` endpoint/connection，使 `locationd` 立即放弃外设源切回本机定位。
5. **后台运行与 iOS 系统边界（Issues #6, #22, #26, #46）**：
   - iOS 非越狱沙盒下**不存在永久驻留后台的能力**。App 依赖 `UIBackgroundModes: location` + iOS 17+ `CLBackgroundActivitySession`（用户拥有 `Always` 权限且关闭指示器时可隐藏蓝条/灵动岛），仍受系统 **Jetsam 内存回收**、**低电量模式**与 **后台权限变更** 制约。
   - **重要兼容性教训**：`v1.0.5` 起最低系统要求为 **iOS 16.0+**（iOS 15 缺少新版 SwiftUI / `AppIntents` / 部分 API，Issue #6/#45 确认旧系统闪退）；绝对不能在后台调用 `stopUpdatingLocation()` 做脉冲重启（会释放唯一后台断言导致立刻被系统挂起），只能微调 `desiredAccuracy` 做无损 nudge；另外，禁止将 `ls.apple.com` 整体屏蔽，否则 Apple MapKit 底图与搜索会瘫痪（Issue #47）。

### 2.5 中国大陆坐标系纠偏（`CoordinateTransform`）

- 采用精确的**中国大陆国界与海岸线多边形** + 港澳、金门、马祖排除多边形：仅当坐标位于中国大陆内部时才执行标准 GCJ-02 ↔ WGS-84 双向变换（逆向 3 步固定点迭代精度可达亚毫米级），港澳台及海外地区（日韩欧美东南亚等）保持严格 WGS-84 零偏移。

---

## 3. 合法非越狱 iOS 定位模拟技术路线横向对比

| 技术方案 | 核心原理与依赖 | 是否需要 MFi 凭据 | 是否需要电脑/配对 | CoreLocation 系统标识 | 适用场景与客观局限 |
| :--- | :--- | :---: | :---: | :--- | :--- |
| **A. Apple 开发者定位模拟接口** (`pymobiledevice3 dvt` / `xcrun devicectl` / `simctl`) | 通过 USB/Wi-Fi 开发者调试通道调用 Apple 官方 DVT `SimulateLocation` 服务 | **否** | 是（需配对宿主与开启开发者模式） | `isSimulatedBySoftware = true`<br>`isProducedByAccessory = false` | **最推荐的合法研发/QA 测试主方案**；系统全局生效，不受 `CLNmeaScreener` 15 km 限制；必须依赖电脑宿主桥接 |
| **B. `CoreAccessories` 本机虚拟外设** (Reloc v1.0.3–v1.0.7 路线) | 进程内 `dlopen(CoreAccessories)` + iAP2 + MFi-v3 + NMEA-0183 | **是（硬性要求合法 p7b/pk8）** | 否（单机运行） | `isProducedByAccessory = true`<br>`isSimulatedBySoftware = false` | 依赖非公开私有框架与官方 MFi-v3 凭据；受 `CLNmeaScreener` >15 km 筛查及 Jetsam 后台限制；Apple 未来 iOS 版本可能变更私有 ABI |
| **C. 合法实体 MFi 外设 GPS** | 通过 Lightning / USB-C / 蓝牙连接获得 Apple MFi 认证的实体 GNSS 接收器 | 内置于外设硬件协处理器 | 否 | `isProducedByAccessory = true` | 合规且稳定，但需实体外设硬件，仅用于真机外设链路验证 |
| **D. Xcode / Simulator GPX 测试注入** | 使用标准 GPX 1.0/1.1 路线文件在 Xcode Debug / Simulator 中回放 | **否** | 是（Xcode） | `isSimulatedBySoftware = true`（Xcode 环境） | 无需真机 MFi，适合 CI 回归与本地 UI/地图/轨迹测试 |

**LayLoc 架构决策**：基于上述研究，LayLoc 不把宝全部押在单一高风险私有通道上，而是将 **LocationEngine 设计为面向协议的可替换插件架构**，同时提供 **Developer Host Bridge 引擎**（配合 `Tools/LayLocBridge` 实现合法无 MFi 依赖的系统级测试模拟）、**CoreLocation GPX 测试引擎**、**MFi-v3 虚拟外设引擎**（严格校验用户自备合法凭据，绝不伪造）和 **实体外设监测引擎**。
