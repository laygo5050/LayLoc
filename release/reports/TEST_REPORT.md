# 自动化测试与静态检查报告 (TEST_REPORT.md)

> **报告诚实声明**：本报告严格区分 **在 Windows 11 宿主上实际执行并观察到的测试结果** 与 **已编写就绪但因缺少 macOS/Xcode/物理真机而尚未执行的 Xcode/真机测试**。绝不用 Mock 数据冒充真机测试结果。

---

## 1. Windows 11 实际执行通过的自动化测试 (`pytest -v Tests/WindowsVerification`)

- **执行环境**：Windows 11 (`10.0.26300.0`) · Python `3.14.5` · `pytest 9.1.1`
- **最新运行结果**：由 `Build/verify_windows.ps1` 全量执行并固化到 `release/reports/pytest_report.txt` 与 `release/reports/audit_report.json`（**17/17 PASSED**）。

### 覆盖矩阵（17 项实测用例）

| 测试文件 | 用例名 | 验证内容 | 状态 |
| :--- | :--- | :--- | :---: |
| `test_protocol_poc.py` | `test_iap2_packet_roundtrip_and_checksum_validation` | `FF 5A` 帧编解码、头部/负载二补码校验和篡改拒绝 | PASSED |
| `test_protocol_poc.py` | `test_iap2_message_assembler_handles_fragmentation_and_coalescing` | `40 40` 控制消息拆包与粘包重组 | PASSED |
| `test_protocol_poc.py` | `test_mfi_signer_pkcs7_pkcs8_and_ecdsa_p256` | PKCS#7 提取、PKCS#8 P-256 验签、错钥拒绝、64B `r\|\|s` 签名 | PASSED |
| `test_protocol_poc.py` | `test_full_loopback_iap2_mfi_nmea_session` | `FF 55 02 00 EE 10` → SYN → `0xAA00..0xAA05` → `0x1D00..0x1D02` → `0xFFFA` → `0xFFFB` → `RST` 完整状态机 | PASSED |
| `test_protocol_poc.py` | `test_loopback_peer_rejects_bad_signature_with_0xAA04` | 错误签名触发 `0xAA04 AuthenticationFailed` | PASSED |
| `test_protocol_poc.py` | `test_nmea_sentences_and_void_restoration` | `$GPGGA`/`$GPRMC` XOR 校验、EGM96、Void 恢复报文 | PASSED |
| `test_geo_route_storage.py` | `test_gcj02_wgs84_mainland_vs_exclusions_and_overseas` | 中国大陆互转精度 `< 0.05m`；香港/澳门/台北/东京/旧金山零偏移 | PASSED |
| `test_geo_route_storage.py` | `test_geodesic_haversine_and_bearing` | Haversine 测距、方位角、折线长度 | PASSED |
| `test_geo_route_storage.py` | `test_gpx_export_and_parse_roundtrip` | GPX 1.1 导出与解析往返一致性 | PASSED |
| `test_geo_route_storage.py` | `test_trajectory_once_loop_roundtrip_pause_cancel_and_determinism` | 单次/循环/往返、暂停冻结、取消、ETA 与确定性回放 | PASSED |
| `test_geo_route_storage.py` | `test_joystick_360_kinematics_and_distance` | 360° 矢量推进、速度调节、暂停、停止与累计里程 | PASSED |
| `test_geo_route_storage.py` | `test_backup_dedupe_and_log_redaction` | JSON 备份去重合并与 PEM/Token 日志自动脱敏 | PASSED |
| `test_companion_bridge.py` | `test_pairing_uri_builder` | `layloc://pair` 一键配对深链与局域网 IP/Token 编码构造 | PASSED |
| `test_companion_bridge.py` | `test_one_tap_pair_claim_and_qr_page` | `POST /v1/pair/claim` 免复制领令牌、开关窗鉴权及 `/pair` SVG 二维码网页 | PASSED |
| `test_companion_bridge.py` | `test_udp_discovery_responder` | `BridgeDiscoveryResponder` UDP `LAYLOC_DISCOVER` 局域网广播发现响应 | PASSED |
| `test_companion_bridge.py` | `test_bridge_auth_and_location_lifecycle` | FastAPI 401 鉴权、422 越界拦截、`device_attached=false` 诚实标注、GPX 端点与 WebSocket 流 | PASSED |
| `test_static_project_audit.py` | `test_full_ios_project_static_audit_passes` | 71 个 iOS 文件括号平衡、Swift 显式导入、`pbxproj` 注册、`Info.plist`、197 组中英 Key 100% 一致性及隐私安全扫描 | PASSED |

---

## 2. 研发过程中实际发现并修复的缺陷记录（闭环台账）

1. **缺陷 #1：Bad-signature 测试夹具误用了两份不同密钥的证书**
   - **现象**：Phase 2 首次运行 `pytest` 时，`test_loopback_peer_rejects_bad_signature_with_0xAA04` 在 `MFiSignerPoC.from_der` 抛出 `Private key must match exactly one non-CA P-256 leaf certificate`。
   - **根因**：测试构造错误签名器时分别两次调用了 `generate_ephemeral_test_credentials()`，导致 `wrong_p7b` 与 `wrong_pk8` 不配对。
   - **修复与验证**：改为单次解包 `wrong_p7b, wrong_pk8 = generate_ephemeral_test_credentials()` 后复测，13/13 全部通过。
2. **缺陷 #2：Windows 文件系统大小写不敏感导致 `.gitignore` 误忽略 `Build/` 目录**
   - **现象**：Phase 4 提交 `Build/generate_assets.py` 时，Git 提示 `Build` 被 `.gitignore` 中的 `build/` 规则忽略。
   - **根因**：Windows NTFS 路径不区分大小写，`build/` 匹配了脚本目录 `Build/`。
   - **修复与验证**：将 `.gitignore` 的构建产物忽略路径修改为 `build-output/`，并同步更新 `Build/build_ios.sh` 与 CI 配置，验证 `Build/` 全部文件正常纳入版本控制。
3. **缺陷 #3：静态审计对 Swift Raw String (`#"..."#`) 产生括号误报**
   - **现象**：Phase 5 初次运行 `audit_project.py` 时，对 `LayLoc/Route/GPXCodec.swift` 报告了 5 条不匹配括号误报。
   - **根因**：`check_balanced_delimiters` 未识别 Swift `#"..."#` 原始字符串边界，导致 XML 内部引号翻转了字符串状态。
   - **修复与验证**：为 `audit_project.py` 实现完整的 `raw_hashes` 计数状态机，复测 0 误报。
4. **缺陷 #4：Swift 多文件使用 `ObservableObject` / `@Published` 或 `CLLocationCoordinate2D` 时缺少显式模块导入**
   - **现象**：静态 import 审计发现 `StructuredLogger.swift`、`BackgroundSessionManager.swift`、`CoreLocationObserver.swift`、`MapSearchService.swift`、`JoystickController.swift`、`PermissionManager.swift`、`FavoritesRepository.swift`、`HistoryRepository.swift` 等 8 个文件未导入 `Combine`，另有 6 个文件缺少显式 `CoreLocation` / `UIKit` / `SwiftUI` 导入。
   - **修复与验证**：全部补全显式 `import` 并将其固化为 `audit_project.py` 强制门禁规则，确保后续变更不会回退。

---

## 3. macOS 云端 Xcode 编译与 iOS Simulator 自动化测试（已实测通过）

- **最新 GitHub Actions 全绿运行记录**：[Run #46919033055](https://github.com/laygo5050/LayLoc/actions/runs/46919033055)（Commit `e835eda`，Runner：`macos-15-intel` + `windows-latest`）
- **实测结果**：
  - **Rust `LayLocDeviceTunnel.xcframework` 交叉编译**：**PASSED (`success`)**（`idevice 0.1.68` 静态库，`aarch64-apple-ios` 真机 + `x86_64-apple-ios` 模拟器）
  - **Debug 编译 + `LayLocUnitTests` + `LayLocUITests`（iOS Simulator）**：**PASSED (`success`)**
    - 覆盖：`CoordinateAndGeodesicTests`、`ProtocolAndNMEATests`（含 `testLocalTunnelNativeRustLibraryLinkedAndRejectsInvalidPairing` 实测 Swift→Rust C-FFI 链接与校验）、`RouteStorageSecurityTests`、`LocationEngineLifecycleTests`、`LayLocPerformanceTests` 与 `LayLocUITests`（验证 2 Tab 主导航、隐藏摇杆及新版导入配对文件 + LocalDevVPN 配对界面）。
  - **Release `iphoneos`（`arm64` 未签名）编译与打包**：**PASSED (`success`)**
  - **产出产物**：`LayLoc-unsigned-ipa`（`2,660,079` bytes）与 `xcode-build-logs`（`34,157` bytes）。
  - **历史全绿记录**：[Run #46792138800](https://github.com/laygo5050/LayLoc/actions/runs/46792138800)（`83d7a18`，`2,406,676` bytes）、[Run #46783974927](https://github.com/laygo5050/LayLoc/actions/runs/46783974927)（`83187b0`，`934,655` bytes）、[Run #46779713216](https://github.com/laygo5050/LayLoc/actions/runs/46779713216)（`278df01`，`862,455` bytes）、[Run #46689654811](https://github.com/laygo5050/LayLoc/actions/runs/46689654811)（`6133129`，`828,406` bytes）。
  - **缺陷 #5（CI 实测闭环）**：在 Commit `6a0fad3` CI 验证时发现 `MFiVirtualAccessoryEngine.swift` 的 `@MainActor` 隔离问题与 `RouteStorageSecurityTests`/`LocationEngineLifecycleTests` 的两处断言缺陷，已分别于 `6a0fad3` 与 `893b65d` 修复；另在 `1387e6f` 修复 `LayLocBridge/cli.py` 顶层 `uvicorn` 延迟导入并统一 CI 依赖清单，经 `278df01` 双端全绿验证通过。

---

## 4. 尚未执行的真机专项测试（Pending Physical iPhone Verification）

以下真机专项场景受限于当前无已连接的物理 iPhone/iPad 及缺少官方 MFi-v3 凭据，**当前状态仍为 Pending**，请按 [Docs/DEVICE_TEST_PLAYBOOK.md](./Docs/DEVICE_TEST_PLAYBOOK.md) 实测：
- 首次授权/拒绝授权/权限动态变更、真机 `CoreLocation` 误差实测、锁屏/前后台切换、低电量模式、真实定位恢复及 MFi 凭据真机鉴权。
