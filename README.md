# LayLoc — 模块化 iOS 定位模拟与开发者测试套件

> 基于 [Reukix/Reloc](https://github.com/Reukix/Reloc) 深度协议研究重新架构，遵守 **GNU AGPL-3.0-only** 开源协议。仅用于合法软件开发调试、地理围栏 QA 与自动化测试。

---

## 核心特性

1. **可替换多引擎定位架构 (`LocationEngine`)**
   - **Developer Host Bridge 引擎**：配合 `Tools/LayLocBridge` 调用 Apple 官方开发者定位模拟接口（`pymobiledevice3 dvt` / `xcrun simctl`），无需 MFi 凭据、无 15 km `CLNmeaScreener` 阻断，清晰显示 `isSimulatedBySoftware = true`。
   - **CoreLocation GPX 测试引擎**：导出标准 GPX 1.1 并在应用/Xcode 测试沙盒内进行确定性验证。
   - **MFi-v3 虚拟外设引擎**：严格实现 `CoreAccessories` (`LLVirtualAccessoryTransport`) + `iAP2` (`LLIAP2Wire` / `IAP2LinkSession`) + `MFi-v3` (`LLMFiSigner` ECDSA P-256) + `NMEA-0183`（`$GPGGA` / `$GPRMC` + EGM96 + 优雅降级恢复）。**绝不内置或伪造私钥，需用户合法导入自有授权凭据。**
   - **实体 MFi 外设监测引擎**：观测合规硬件外设 GPS（`isProducedByAccessory = true`）。
2. **现代化 5 页原生 SwiftUI 界面**
   - **定位首页**：Apple MapKit / OSM WGS-84 切换、视野搜索、手动经纬度/海拔与 GCJ-02 转换、真实与模拟定位对比、内置 360° 虚拟摇杆。
   - **轨迹模拟**：路网贴合（`MKDirections`）、单指手绘轨迹、GPX 1.0/1.1 导入导出、单次/循环/往返、实时调速与 ETA、固定测试数据可重复回放。
   - **收藏管理**：分组收藏、搜索编辑、位置/轨迹历史记录、本地 JSON 备份与去重恢复。
   - **调试诊断**：展示软件/iOS 版本、设备型号、权限状态、引擎状态、目标与实测误差、系统来源标识、结构化错误建议与自动脱敏日志导出。
   - **设置中心**：引擎切换、伴侣桥接测试、Keychain MFi 凭据保险库、中英双语、浅色/深色主题与隐私声明。
3. **跨平台可执行 PoC 与伴侣桥接 (`Tools/`)**
   - `Tools/ProtocolPoC`：可在 Windows/macOS/Linux 运行验证的 iAP2、MFi-v3、NMEA-0183、地理纠偏与轨迹 PoC。
   - `Tools/LayLocBridge`：绑定 `127.0.0.1` 的 FastAPI + WebSocket 开发者桥接守护进程与 CLI。

---

## 当前交付与验收状态

> **诚实说明**：本项目已在 **Windows 11** 完成全量协议/桥接/静态审计测试（`pytest` 14/14 通过），并在 **GitHub Actions (`macos-15-intel`, [Run #46689654811](https://github.com/laygo5050/LayLoc/actions/runs/46689654811))** 完成 Xcode Debug/Release 编译、`LayLocUnitTests` + `LayLocUITests` iOS 模拟器全量通过以及未签名 `LayLoc-unsigned.ipa`（`828,406` bytes）打包；因当前无已连接的物理 iPhone/iPad 及 Apple 官方 MFi-v3 授权凭据，**物理真机定位验收尚未执行（状态标注为 Pending）**。详见 [BLOCKERS.md](./BLOCKERS.md) 与 [release/ACCEPTANCE_STATUS.md](./release/ACCEPTANCE_STATUS.md)。

---

## 文档导航

- [PLAN.md](./PLAN.md) — 总体研发计划
- [RESEARCH.md](./RESEARCH.md) — `Reukix/Reloc` 深度技术研究报告
- [ARCHITECTURE.md](./ARCHITECTURE.md) — 系统架构与调用链
- [BUILD.md](./BUILD.md) — Windows 验证与 macOS 编译打包指南
- [TEST_REPORT.md](./TEST_REPORT.md) — 实测结果、缺陷台账与待执行真机清单
- [BLOCKERS.md](./BLOCKERS.md) — 客观阻塞项与合法替代方案
- [SECURITY.md](./SECURITY.md) — 隐私与安全声明
- [Docs/USER_GUIDE.md](./Docs/USER_GUIDE.md) — 使用说明
- [Docs/DEVICE_TEST_PLAYBOOK.md](./Docs/DEVICE_TEST_PLAYBOOK.md) — 真机最小化验证剧本
- [Docs/KNOWN_ISSUES_COMPATIBILITY.md](./Docs/KNOWN_ISSUES_COMPATIBILITY.md) — 已知问题与 iOS 兼容性说明
- [Docs/MAINTENANCE.md](./Docs/MAINTENANCE.md) — 后续维护与引擎扩展指南
