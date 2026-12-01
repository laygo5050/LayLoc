# 版本变更记录 (CHANGELOG.md)

## [1.0.0-dev] - 2026-12-01

### Phase 1 - 技术研究与立项
- 初始化 LayLoc Git 仓库与安全 `.gitignore`（排除凭据与临时构建产物）。
- 完整克隆并分析 `Reukix/Reloc`（v1.0.0 至 v1.0.7，14 次提交与 56 条 GitHub Issues/PR）。
- 完成技术架构演进取证：对比 v1.0.0–v1.0.2（Remote Pairing + Lockdown TLS）与 v1.0.3–v1.0.7（`CoreAccessories` 本机虚拟外设），输出 [RESEARCH.md](./RESEARCH.md)。
- 明确记录 Windows 开发机、无真机连接与 MFi-v3 凭据缺失三项客观阻塞条件于 [BLOCKERS.md](./BLOCKERS.md)。
- 继承并遵守 `AGPL-3.0-only` 开源许可证，创建 [LICENSE](./LICENSE) 与 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。
