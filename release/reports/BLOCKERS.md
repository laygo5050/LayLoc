# 当前阻塞项说明 (BLOCKERS.md)

本项目严格遵守“不伪造凭据、不绕过系统授权、不用 Mock 冒充真机测试”的研发原则。以下为经实机/本机环境核查确认的**客观外部阻塞项**：

---

## 已解除项目 1：macOS 与 Xcode 编译及 iOS Simulator 自动化测试（已通过 GitHub Actions 云端解除）

- **解除依据**：通过 GitHub Actions [Run #46689654811](https://github.com/laygo5050/LayLoc/actions/runs/46689654811)（Commit `6133129`），在 `macos-15-intel` 环境完成了完整 `xcodegen generate`、Debug 编译、`LayLocUnitTests` + `LayLocUITests` 模拟器全量通过、Release `iphoneos` 真机包编译，并生成可下载的 `LayLoc-unsigned-ipa`（`828,406` bytes）。
- **本地 Windows 限制保留说明**：本机仍为 Windows 11，本地不可直接跑 `xcodebuild`，但 CI 流水线已完全可用。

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
