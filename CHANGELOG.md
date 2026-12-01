# 版本变更记录 (CHANGELOG.md)

## [1.0.0-dev] - 2026-12-01

### Phase 1 - 技术研究与立项
- 初始化 LayLoc Git 仓库与安全 `.gitignore`（排除凭据与临时构建产物）。
- 完整克隆并分析 `Reukix/Reloc`（v1.0.0 至 v1.0.7，14 次提交与 56 条 GitHub Issues/PR）。
- 完成技术架构演进取证：对比 v1.0.0–v1.0.2（Remote Pairing + Lockdown TLS）与 v1.0.3–v1.0.7（`CoreAccessories` 本机虚拟外设），输出 [RESEARCH.md](./RESEARCH.md)。
- 明确记录 Windows 开发机、无真机连接与 MFi-v3 凭据缺失三项客观阻塞条件于 [BLOCKERS.md](./BLOCKERS.md)。
- 继承并遵守 `AGPL-3.0-only` 开源许可证，创建 [LICENSE](./LICENSE) 与 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。

### Phase 2 - 可行性验证 PoC 与伴侣桥接
- 实现可运行协议 PoC（`Tools/ProtocolPoC/layloc_poc`）：iAP2 帧编解码与状态机对等端、MFi-v3 DER/PKCS#7/PKCS#8 ECDSA P-256 签名验签、NMEA-0183 + EGM96、中国大陆多边形 GCJ-02/WGS-84、GPX 1.0/1.1、轨迹回放、360° 摇杆运动学、备份与日志脱敏。
- 实现官方开发者伴侣桥接服务（`Tools/LayLocBridge`）：本地 FastAPI + WebSocket，带随机 Bearer Token 鉴权，支持 `pymobiledevice3` DVT、`xcrun simctl` 与诚实标注 `device_attached: false` 的 dry-run 验证后端。
- 完成 [ARCHITECTURE.md](./ARCHITECTURE.md) 架构设计文档，`Tests/WindowsVerification` 13 项自动化测试全部通过。
