# 安全与隐私说明 (SECURITY.md)

## 1. 本地优先与零外传原则

LayLoc 严格遵循本地优先（Local-First）安全规范：
- **不上传真实位置**：`CoreLocationObserver` 采集的实测坐标与基准真实位置仅保留在内存和沙盒内部，绝不上传任何远程服务器。
- **不上传收藏与历史**：收藏地点、分组备注、定位历史、轨迹历史均以原子写入方式保存在 `Application Support/LayLoc/`，启用 `FileProtectionType.completeUntilFirstUserAuthentication`，并显式标记 `isExcludedFromBackup = true`（不随 iCloud 备份外流）。
- **零广告 / 零埋点 / 零未授权外部服务**：未集成任何广告 SDK、统计 SDK，不连接 `Reukix` 或任何原作者私人服务器。

## 2. 凭据与认证安全底线

- **零硬编码私钥或 Token**：源码与仓库中不存在任何 `.p7b`、`.pk8`、`.p12`、`.pem` 私钥或硬编码认证凭据（已纳入 `.gitignore` 并由 `audit_project.py` 每次自动化扫描验证）。
- **禁止伪造或窃取 MFi 凭据**：本工程不伪造 MFi 证书链，不从第三方 IPA 提取他人私钥。用户自备的合法授权 `.p7b`/`.pk8` 仅在校验后存入 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）。
- **伴侣桥接鉴权**：`Tools/LayLocBridge` 默认仅监听 `127.0.0.1` 回环地址，所有控制端点（`/v1/status`、`/v1/location/set`、`/v1/location/clear`、`/v1/route/gpx`、`/ws/stream`）强制校验高熵随机生成的 Bearer Token（恒定时间比较 `secrets.compare_digest`）。

## 3. 日志自动脱敏

- `LayLoc/Diagnostics/StructuredLogger.swift`（通过 `PrivacyGuard.redactSensitiveText`）与 `Tools/ProtocolPoC/layloc_poc/gpx_and_route.py`（通过 `RedactingLogger.redact`）会在写入日志及导出分享前自动抹除 PEM 私钥块与 Bearer Token。

## 4. 合规地图与使用边界

- MapKit 与可选 WGS-84 瓦片服务遵守各自服务条款及适用地域法规，中国大陆 GCJ-02 纠偏严格限定于中国大陆多边形区域。
- 本软件仅用于合法软件开发调试、地理围栏 QA、自动化测试与协议研究，严禁用于欺骗第三方平台风控或违反法律法规之场景。
