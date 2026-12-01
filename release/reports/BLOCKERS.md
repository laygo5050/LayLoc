# 当前阻塞项说明 (BLOCKERS.md)

本项目严格遵守“不伪造凭据、不绕过系统授权、不用 Mock 冒充真机测试”的研发原则。以下为经实机/本机环境核查确认的**客观外部阻塞项**：

---

## 阻塞项 1：当前主力开发机为 Windows 11，缺少 macOS 与 Xcode 编译工具链

- **实测依据**：在本机（`Microsoft Windows NT 10.0.26300.0`）检查 `swift`、`swiftc`、`xcodebuild`、`xcodegen`，均不存在；仅安装有 `git`、`python 3.14.5`、`node`、`ssh`。
- **影响范围**：
  - 无法在本地 Windows 主机直接编译生成 `arm64` iOS 二进制产物（`.app` / `.ipa`）。
  - 无法在本地直接启动 iOS Simulator 并运行 `xcodebuild test`（`XCTest` / `XCUITest`）。
- **已采取的自主工程对策**：
  1. 已将所有底层协议（iAP2 帧编解码、ASN.1/DER、PKCS#7/PKCS#8 ECDSA P-256 签名验签、NMEA-0183 报文生成、GCJ-02/WGS-84 坐标纠偏、GPX 1.0/1.1 解析与轨迹回放、虚拟摇杆运动学、安全脱敏日志）以可执行 Python PoC 形式实现并在 Windows 上通过 `pytest` 实测验证。
  2. 已编写完整静态审计工具 `Tools/LayLocAudit/audit_project.py`，对 Swift/ObjC 语法括号平衡、ObjC Bridging Header 一致性、`Info.plist` / `project.pbxproj` 格式、中英本地化 Key 100% 一致性及隐私安全规则进行自动化校验。
  3. 已提供一键 macOS 构建脚本 `Build/build_ios.sh` 与 GitHub Actions `macos-15` CI 流水线（`.github/workflows/ios-ci.yml`），可在任意 macOS + Xcode 环境或 GitHub Actions Runner 中自动完成 Debug/Release 编译、`XCTest` 测试与未签名 IPA 打包。
- **解除条件**：在本地 Mac 或授权的远程 macOS Runner / GitHub Actions 上执行 `Build/build_ios.sh`。

---

## 阻塞项 2：当前工作环境未连接已授权的物理 iPhone / iPad 设备

- **实测依据**：通过 `Get-PnpDevice -PresentOnly` 扫描本机 USB/PnP 设备，未检测到任何 Apple Mobile Device / iPhone / iPad。
- **影响范围**：
  - 无法直接执行真机签名安装、锁屏保活测试、前后台切换测试及真实 `CoreLocation` (`CLLocation.sourceInformation`) 实测数据采集。
  - `CoreAccessories.framework` 属于真机动态系统框架（iOS Simulator 上无对应 `accessoryd` 守护进程或行为不同），仅能在真机上验证。
- **已采取的自主工程对策**：
  - 整理了最小化、可直接执行的真机测试剧本 [Docs/DEVICE_TEST_PLAYBOOK.md](./Docs/DEVICE_TEST_PLAYBOOK.md)，包含开发者模式开启、`LayLocBridge` 伴侣桥接联动及日志导出分析步骤。
  - 同步在 `release/ACCEPTANCE_STATUS.md` 中明确标注当前状态为 **未通过最终真机验收**。
- **解除条件**：用户连接已信任且开启“开发者模式”的测试 iPhone/iPad，并在 macOS 上完成签名安装与剧本测试。

---

## 阻塞项 3：缺少合法授权的 Apple MFi-v3 认证凭据（`certificate.p7b` 与 `identity.pk8`）

- **实测依据**：
  - 原始仓库 `Reukix/Reloc` 中 `Reloc/Resources/MFi/` 目录仅包含占位文件 `.gitkeep`（0 字节），未公开 `certificate.p7b` 和 `identity.pk8`。
  - 原作者在 Issue #3 和 Issue #53 中明确说明源码仓库故意不包含 MFi-v3 凭据，且开发者需向 Apple MFi 计划申请。
- **法律与安全边界**：
  - 严禁伪造自签证书作为 MFi-v3 生产凭据（iOS `accessoryd` 会校验 Apple MFi CA 证书链，自签证书会在 `0xAA04` 阶段被直接拒绝）。
  - 严禁从第三方预编译 IPA 中提取他人的私钥/证书并硬编码到本项目中。
- **影响范围**：
  - 未导入合法 MFi-v3 凭据时，LayLoc 的“MFi 虚拟外设引擎”无法在真机上通过 `0xAA02`/`0xAA05` 系统外设鉴权，将诚实返回明确错误 `missingAuthorizedMFiCredentials` 并给出解决建议。
- **合法替代与并行推进方案**：
  - LayLoc 采用可替换多引擎架构，除 MFi 虚拟外设引擎外，还完整实现了：
    1. **Developer Host Bridge 引擎**（配合 `Tools/LayLocBridge` 调用 Apple 官方开发者定位模拟接口 `pymobiledevice3 dvt` / `xcrun devicectl` / `simctl` — 合法、无需 MFi 凭据、明确展示 `isSimulatedBySoftware = true`）。
    2. **CoreLocation GPX 测试引擎**（面向 Xcode / Simulator 自动化测试）。
    3. **外部合法 MFi 外设监测引擎**（兼容通过 Apple 官方认证的实体外设 GPS）。
- **解除条件**：持有 Apple 官方 MFi Program 合法授权的 `certificate.p7b` 与 `identity.pk8` 后，在 App「设置 → MFi 凭据保险库」中导入（自动校验并安全存入 iOS Keychain）。
