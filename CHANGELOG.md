# 版本变更记录 (CHANGELOG.md)

## [1.0.0] - 2026-12-02

### 极简界面精简与 LocalDevVPN 配对重构（GitHub Actions `Run #46919033055`）
- **隐藏轨迹模块与虚拟摇杆**：`RootNavigationView` 精简为 2 Tab（「定位 / 设置」，隐藏「路线」Tab）及 `FavoritesView` 隐藏轨迹历史分段；`LocationHomeView` 隐藏虚拟摇杆入口与浮动摇杆面板（保留底层 `TrajectoryPlaybackEngine` 与 `JoystickController` 代码及单元测试不变，后续可随时恢复）。
- **简洁两步本机配对 (`PairingSheet`)**：聚焦核心免电脑流程，移除电脑桥接/扫码/局域网发现/手动令牌杂项，重构为「1. 导入配对文件（`.rppairing` / `.mobiledevicepairing`）」+「2. 开启并测试 LocalDevVPN 连接（含折叠高级回环 IP 设置）」。
- **双端全绿 CI**：更新 `LayLocUITests` 覆盖 2 Tab 主导航、隐藏摇杆校验与新版 `PairingSheet` 交互，在 [Run #46919033055](https://github.com/laygo5050/LayLoc/actions/runs/46919033055)（Commit `e835eda`）实现 Windows（17/17 `pytest` + 71 文件 197 组双语静态审计）与 `macos-15-intel`（Rust XCFramework + `LayLocUnitTests` + `LayLocUITests` + `LayLoc-unsigned-ipa` `2,660,079` bytes）全绿通过。

### 方案 1：LocalDevVPN 免电脑本机单机定位（嵌入式 Rust `idevice 0.1.68` DVT 隧道，GitHub Actions `Run #46792138800`）
- **嵌入式 Rust 设备隧道库 (`Rust/LayLocDeviceTunnel/`)**：集成 `idevice 0.1.68`（`CoreDeviceProxy` 软件隧道 + `RsdHandshake` + DVT `LocationSimulationClient` 5 秒保活 + iOS 16 `simulatelocation` 兼容），新增 `Build/build_rust_xcframework.sh` 编译生成 `aarch64-apple-ios` + 模拟器通用 `LayLocDeviceTunnel.xcframework`。
- **免电脑单机引擎 (`LocalTunnelDVTEngine`)**：设为默认首选引擎，支持导入一次 `.mobiledevicepairing` / `.mobilepair` / `.plist` 配对文件写入 Keychain，开启 LocalDevVPN / StosVPN（`10.7.0.1`）即可脱离电脑全球定位；`Info.plist` 注册配对文件关联类型支持从「文件 / 隔空投送 / 微信」直接导入。
- **双端全绿 CI**：在 [Run #46792138800](https://github.com/laygo5050/LayLoc/actions/runs/46792138800)（Commit `83d7a18`）实现 Windows（17/17 `pytest` + 71 文件静态审计）与 `macos-15-intel`（Rust XCFramework 交叉编译 + `LayLocUnitTests` 含 Swift→Rust FFI 联调测试 + `LayLocUITests` + `LayLoc-unsigned-ipa` `2,406,676` bytes）全绿通过。

### 局域网自动发现、内置扫一扫与 `/pair` 网页二维码配对升级（GitHub Actions `Run #46783974927`）
- **免复制一键配对**：新增电脑端 `BridgeDiscoveryResponder`（UDP 18493 广播发现 + 多网卡真实 Wi-Fi/热点优先排序）、`POST /v1/pair/claim` 一键配对端点与 `GET /pair` 本地高对比度 SVG 二维码网页（`start_bridge.bat` 启动后自动弹出浏览器并自动补装缺失依赖）。
- **iOS 内置扫码与发现**：新增 `BridgeDiscoveryService.swift`（UDP 广播搜索同一网络下电脑）、`QRScannerView.swift`（原生 `AVFoundation` 扫码）、`Info.plist` 相机与本地网络权限声明；分离“网络配对成功”与“USB/`tunneld` 就绪”校验状态，无需先插线即可完成配对。
- **iOS 17+/18+ `tunneld` 适配**：`PyMobileDevice3Backend` 优先通过 `python -m pymobiledevice3` 调用并自动探测 `127.0.0.1:49151` `tunneld` 与 `--tunnel ""`。
- **双端全绿 CI**：在 [Run #46783974927](https://github.com/laygo5050/LayLoc/actions/runs/46783974927)（Commit `83187b0`）实现 Windows（17/17 `pytest` + 70 文件静态审计）与 `macos-15-intel`（`XCTest` + `XCUITest` + `LayLoc-unsigned-ipa` `934,655` bytes）一次全绿通过。

### 极简「安装 -> 配对 -> 定位」体验升级与全绿 CI 交付（GitHub Actions `Run #46779713216`）
- **极简 3 Tab 界面**：整合主导航为「定位 / 路线 / 设置」，首页收敛为单一配对状态胶囊与“一键开始/停止定位”主按钮；收藏/历史、引擎切换、诊断日志与 MFi 凭据保险库收纳至「设置」二级页面。
- **QR 扫码与 `layloc://pair` 一键配对**：升级 `Tools/LayLocBridge/cli.py`（启动打印局域网二维码及 Deep Link，提供 Windows `start_bridge.bat`）与 App 端 Keychain Token 持久化、`PairingSheet` 剪贴板/扫码自动识别配对。
- **双端全绿 CI**：修复 `cli.py` `uvicorn` 延迟导入并统一安装 `Tools/LayLocBridge/requirements.txt`，在 [Run #46779713216](https://github.com/laygo5050/LayLoc/actions/runs/46779713216)（Commit `278df01`）实现 Windows（15/15 `pytest` + 68 文件静态审计）与 `macos-15-intel`（`XCTest` + 3 Tab `XCUITest` + `LayLoc-unsigned-ipa` `862,455` bytes）全绿通过。

### CI 基线验证（GitHub Actions `Run #46689654811`）
- 修复 `MFiVirtualAccessoryEngine` `@MainActor` 并发隔离、`RouteStorageSecurityTests` 暂停速度断言、`LocationEngineLifecycleTests` 弱引用释放范围以及 `Info.plist`/`PrivacyGuard` 局域网桥接支持。
- 在 GitHub Actions `macos-15-intel` + `windows-latest` 全绿通过：`LayLocUnitTests` + `LayLocUITests` 模拟器测试通过，产出 `LayLoc-unsigned-ipa`（`828,406` bytes）与 `xcode-build-logs`。

### Phase 1 - 技术研究与立项
- 初始化 LayLoc Git 仓库与安全 `.gitignore`（排除凭据与临时构建产物）。
- 完整克隆并分析 `Reukix/Reloc`（v1.0.0 至 v1.0.7，14 次提交与 56 条 GitHub Issues/PR）。
- 完成技术架构演进取证：对比 v1.0.0–v1.0.2（Remote Pairing + Lockdown TLS）与 v1.0.3–v1.0.7（`CoreAccessories` 本机虚拟外设），输出 [RESEARCH.md](./RESEARCH.md)。
- 明确记录 Windows 开发机、无真机连接与 MFi-v3 凭据缺失三项客观阻塞条件于 [BLOCKERS.md](./BLOCKERS.md)。
- 继承并遵守 `AGPL-3.0-only` 开源许可证，创建 [LICENSE](./LICENSE) 与 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。

### Phase 6 - 回归验证、文档完备与 Release 打包
- 完成 `BUILD.md`、`SECURITY.md`、`TEST_REPORT.md`、`README.md` 及 `Docs/` 全部 4 份维护与真机操作文档。
- 新增 `Build/generate_ui_previews.py`（诚实标注设计预览）与 `Build/package_release.py`（自动生成源码包、桥接包、`ACCEPTANCE_STATUS.md`、`RELEASE_MANIFEST.json` 与 `SHA256SUMS.txt`）。
- 完成所有文件定稿后的全量 `Build/verify_windows.ps1` 回归验证，14 项 `pytest` 用例与 67 文件静态审计全部通过。

### Phase 5 - Xcode 工程、自动化测试与 CI/CD
- 创建 `project.yml` 与确定性工程生成器 `Build/generate_xcodeproj.py`，生成完整 `LayLoc.xcodeproj`（App + `LayLocUnitTests` + `LayLocUITests`）。
- 编写覆盖坐标变换、iAP2/NMEA、GPX/轨迹/摇杆、存储/备份/脱敏、多引擎生命周期/内存泄漏、性能吞吐及 5 页 UI 自动化的 `XCTest`/`XCUITest` 测试套件。
- 升级 `Tools/LayLocAudit/audit_project.py` 并修复审查发现的 `Combine`/`CoreLocation`/`SwiftUI`/`UIKit` 隐式导入隐患；67 个 iOS 文件静态审计 0 错误通过。
- 新增 macOS 一键构建脚本 `Build/build_ios.sh`、Windows 验证打包脚本 `Build/verify_windows.ps1` 与 GitHub Actions `ios-ci.yml`。

### Phase 4 - SwiftUI 现代化界面与资源
- 实现响应式 `RootNavigationView`（iPhone 5 Tab + iPad `NavigationSplitView` 侧边栏）与 `DesignSystem`。
- 完成 5 大核心页面：`LocationHomeView`、`TrajectoryView`、`FavoritesView`、`DiagnosticsView`、`SettingsView` 及摇杆/手绘/坐标/收藏/文档选择辅助视图。
- 完成 `Info.plist`、生成 `AppIcon.png`（1024×1024）与全量中英双语 `Localizable.strings`。

### Phase 3 - 模块化 iOS 核心工程
- 实现 `LayLoc/Protocol`（ObjC DER/PKCS#7/PKCS#8、ECDSA P-256 签名、`LLIAP2Wire`、`LLStreamSocket`、`LLVirtualAccessoryTransport` 与 Swift `IAP2LinkSession`、`NMEA0183Generator`、`DeveloperBridgeClient`）。
- 实现 `LayLoc/LocationEngine` 可替换多引擎架构（`DeveloperHostBridgeEngine`、`CoreLocationGPXEngine`、`MFiVirtualAccessoryEngine`、`ExternalMFiMonitorEngine`）、`CoreLocationObserver`、`BackgroundSessionManager` 与 `LocationEngineCoordinator`。
- 实现 `LayLoc/Map`、`LayLoc/Route`、`LayLoc/Storage`、`LayLoc/Diagnostics`、`LayLoc/Security` 与 `LayLoc/App`。
- 实现可运行协议 PoC（`Tools/ProtocolPoC/layloc_poc`）：iAP2 帧编解码与状态机对等端、MFi-v3 DER/PKCS#7/PKCS#8 ECDSA P-256 签名验签、NMEA-0183 + EGM96、中国大陆多边形 GCJ-02/WGS-84、GPX 1.0/1.1、轨迹回放、360° 摇杆运动学、备份与日志脱敏。
- 实现官方开发者伴侣桥接服务（`Tools/LayLocBridge`）：本地 FastAPI + WebSocket，带随机 Bearer Token 鉴权，支持 `pymobiledevice3` DVT、`xcrun simctl` 与诚实标注 `device_attached: false` 的 dry-run 验证后端。
- 完成 [ARCHITECTURE.md](./ARCHITECTURE.md) 架构设计文档，`Tests/WindowsVerification` 13 项自动化测试全部通过。
