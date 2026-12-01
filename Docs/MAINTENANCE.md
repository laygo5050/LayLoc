# 后续维护与扩展指南 (MAINTENANCE.md)

## 1. 替换或新增定位引擎

LayLoc 的核心可扩展点为 `LayLoc/LocationEngine/LocationSimulationEngine.swift`。新增引擎仅需 3 步：
1. 在 `EngineKind` 中新增枚举项。
2. 在 `LayLoc/LocationEngine/Engines/` 下新建实现 `LocationSimulationEngine` 协议的类，完整实现 `start(target:)`、`update(target:)`、`stopAndRestore(fallbackRealLocation:)` 与 `runSelfTest()`。
3. 在 `AppContainer.swift` 将新引擎实例注入 `LocationEngineRegistry`，无需修改任何 UI 页面代码。

## 2. 协议与跨平台 PoC 同步维护

- `LayLoc/Protocol/`（ObjC + Swift）与 `Tools/ProtocolPoC/` 共享一致的 iAP2 帧格式、MFi-v3 ASN.1 DER 约束和 NMEA-0183 生成规则。
- 修改任意编码细节后，务必同步更新两处并执行 `Build/verify_windows.ps1` 与 `Build/build_ios.sh` 验证回归。

## 3. 工程生成与发版流程

1. 所有源码或资源目录增删后，更新 `project.yml` 并执行 `python Build/generate_xcodeproj.py`（或在 macOS 执行 `xcodegen generate`）。
2. 确保 `Tools/LayLocAudit/audit_project.py` 对 `zh-Hans` / `en` 本地化 Key、Swift 显式导入和隐私规则返回 `passed: true`。
3. 在 macOS Runner 上执行 `./Build/build_ios.sh` 获取最新测试日志与未签名 IPA，切勿将未签名 IPA 标注为可直接安装。
