# LayLoc 总体研发计划 (PLAN.md)

## 1. 项目定位

**LayLoc** 是一款面向合法软件开发、定位功能测试、地理围栏验证及 UI 自动化测试的 iPhone / iPad 定位模拟软件（支持 iOS / iPadOS 16.0+），采用 **Swift + SwiftUI + Objective-C** 构建，并配套跨平台开发者伴侣桥接工具（`Tools/LayLocBridge/`）与全流程自动化审计/测试体系。

## 2. 核心设计目标

1. **真实核心验证优先**：先通过可运行 PoC 与自动化测试验证 iAP2 帧协议、MFi-v3 ASN.1/ECDSA P-256 签名链、NMEA-0183 报文与宿主开发者桥接通道，不以“纯 UI 演示”充数。
2. **可替换定位引擎架构**：业务界面与底层引擎彻底解耦，通过统一 `LocationSimulationEngine` 协议支持四类引擎按运行环境动态切换：
   - **Developer Host Bridge Engine**（Apple 官方开发者定位模拟接口，配套 `Tools/LayLocBridge`，零伪造凭据、明确标注需配对宿主与 `isSimulatedBySoftware = true`）
   - **CoreLocation GPX / Xcode Test Engine**（生成标准 GPX 1.1 并支持 App 作用域确定性回放验证，明确标注非全局系统注入）
   - **MFi-v3 Virtual Accessory Engine**（严格对齐 `CoreAccessories` + iAP2 + MFi-v3 + NMEA-0183，**强制要求用户自行导入合法授权 `certificate.p7b` + `identity.pk8`**，缺失时清晰报错并阻断）
   - **External MFi Hardware Monitor Engine**（监测合法认证实体 MFi 外设 GPS，确认 `isProducedByAccessory = true`）
3. **产品级原生 SwiftUI 界面**：重新设计 5 大核心页面（定位首页、轨迹模拟、收藏管理、调试诊断、设置中心），支持 iPhone + iPad 自适应布局、浅色/深色模式、简体中文/英文、Dynamic Type 与无障碍标签。
4. **本地优先与安全零妥协**：零广告、零埋点、零远程回传、零私钥硬编码、日志自动脱敏、AGPL-3.0 完整合规。
5. **绝对诚实与可追溯**：严格区分“Windows 已实际运行通过的测试”、“已编写待 macOS/Xcode 执行的 XCTest/XCUITest”和“因缺少 Mac/真机/MFi 凭据而阻塞的真机验收”。

## 3. 阶段里程碑

| 阶段 | 内容 | 验收门禁 | 状态 |
| :--- | :--- | :--- | :--- |
| **Phase 1** | 完整克隆并研究 `Reukix/Reloc` 全版本源码、Git 历史与 Issues；完成 `RESEARCH.md`、`PLAN.md`、`BLOCKERS.md` | 研究结论有代码行级证据与 Git 提交记录支撑 | 已完成 |
| **Phase 2** | 构建可执行协议 PoC（iAP2 + MFi-v3 + NMEA-0183 + Geo + GPX/轨迹/摇杆）与开发者伴侣桥接 `LayLocBridge` 并通过 `pytest` | Windows 实测全部单元测试/集成测试通过 | 已完成 |
| **Phase 3** | 开发模块化原生 iOS 核心（`Protocol` / `LocationEngine` / `Map` / `Route` / `Storage` / `Diagnostics` / `Security` / `App`） | 全部模块接口对齐、零占位空壳 | 已完成 |
| **Phase 4** | 重新设计并实现 5 大 SwiftUI 页面及中英本地化/图标资源 | UI 完整、无障碍与双语 key 100% 对齐 | 已完成 |
| **Phase 5** | 构建 `project.yml`、确定性 `.xcodeproj` 生成器、XCTest/XCUITest 全量测试、静态审计器、macOS 构建脚本与 GitHub Actions CI | `plistlib` 解析通过、静态审计 0 错误 | 已完成 |
| **Phase 6** | 回归测试、修复闭环、生成 UI 预览、打包 `release/` 交付物、完整收尾文档 | 所有可在本机执行的测试 100% 通过；阻塞项诚实标注 | 已完成（真机验收受阻塞标注） |
