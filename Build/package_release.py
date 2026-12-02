"""Assemble release/ deliverables, checksums, and release manifest."""

from __future__ import annotations

import hashlib
import json
import shutil
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RELEASE = ROOT / "release"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def zip_paths(out_zip: Path, rel_paths: list[str]) -> None:
    out_zip.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for rel in rel_paths:
            p = ROOT / rel
            if not p.exists():
                continue
            if p.is_file():
                zf.write(p, arcname=rel)
            else:
                for child in sorted(p.rglob("*")):
                    if child.is_dir():
                        continue
                    if any(part in ("__pycache__", ".pytest_cache", "xcuserdata") for part in child.parts):
                        continue
                    if child.suffix.lower() in (".pyc", ".p7b", ".pk8", ".p12", ".mobileprovision"):
                        continue
                    zf.write(child, arcname=child.relative_to(ROOT).as_posix())


def main() -> None:
    RELEASE.mkdir(parents=True, exist_ok=True)
    reports_dir = RELEASE / "reports"
    reports_dir.mkdir(parents=True, exist_ok=True)

    # 1. Source & Bridge Release Archives
    src_zip = RELEASE / "LayLoc-source-v1.0.0.zip"
    zip_paths(
        src_zip,
        [
            "LayLoc",
            "Tests/LayLocUnitTests",
            "Tests/LayLocIntegrationTests",
            "Tests/LayLocPerformanceTests",
            "Tests/LayLocUITests",
            "Build",
            "Docs",
            ".github",
            "project.yml",
            "LayLoc.xcodeproj",
            "LICENSE",
            "THIRD_PARTY_LICENSES.md",
            "README.md",
            "BUILD.md",
            "SECURITY.md",
            "ARCHITECTURE.md",
            "RESEARCH.md",
            "BLOCKERS.md",
            "TEST_REPORT.md",
            "PLAN.md",
            "PROGRESS.md",
            "CHANGELOG.md",
        ],
    )

    bridge_zip = RELEASE / "LayLocBridge-v1.0.0.zip"
    zip_paths(
        bridge_zip,
        [
            "Tools/LayLocBridge",
            "Tools/ProtocolPoC",
            "Tests/WindowsVerification",
            "LICENSE",
            "THIRD_PARTY_LICENSES.md",
            "BUILD.md",
        ],
    )

    # 2. Copy key verification reports into release/reports/
    for doc_name in ["TEST_REPORT.md", "SECURITY.md", "BLOCKERS.md"]:
        src_doc = ROOT / doc_name
        if src_doc.exists():
            shutil.copy2(src_doc, reports_dir / doc_name)

    # 3. Write honest Acceptance Status artifact
    acceptance_md = """# LayLoc v1.0.0 最终交付与验收状态 (ACCEPTANCE_STATUS.md)

> **总验收结论：未通过最终真机验收 (Pending Physical iOS Device Verification；macOS Xcode 编译、模拟器 XCTest/XCUITest 与未签名 IPA 已通过 CI 验证)**

## 1. 分项核验结果

| 验收项目 | 当前状态 | 实测依据与说明 |
| :--- | :---: | :--- |
| 完整项目源码与模块化架构 | **已通过** | `LayLoc/` 8 大核心模块 + Rust `LayLocDeviceTunnel` + 极简 2 Tab SwiftUI 界面（LocalDevVPN 两步本机配对，暂隐轨迹与摇杆）+ ObjC 协议层 |
| 完整 Xcode 工程与自动化脚本 | **已通过** | `project.yml`、`LayLoc.xcodeproj`（`plistlib` 校验合法）、`Build/build_rust_xcframework.sh`、`Build/build_ios.sh`、GitHub Actions CI |
| 协议 / 密码学 / 地理 / GPX / 桥接验证 | **已通过 (Windows)** | `pytest -v Tests/WindowsVerification` **17/17** 全部执行通过（含 UDP 发现、`/pair`、`/v1/pair/claim` 与静态审计） |
| 静态代码、双语、隐私安全审计 | **已通过 (Windows)** | `Tools/LayLocAudit/audit_project.py` 对 71 个 iOS 文件、197 组中英 key 校验 0 错误 |
| macOS Rust 交叉编译 + Xcode + `XCTest`/`XCUITest` | **已通过 (GitHub Actions)** | Run #46919033055 (`e835eda`) `macos-15-intel` 全量通过 |
| 未签名 IPA 生成 (`LayLoc-unsigned.ipa`) | **已通过 (GitHub Actions)** | `LayLoc-unsigned-ipa` (`2,660,079` bytes) 已生成上传（需自行签名安装） |
| 物理 iPhone / iPad 真机核心定位实测 | **未通过 / 待执行 (受阻)** | 本机未连接 iPhone/iPad，且未持有 Apple 官方授权 MFi-v3 凭据（`p7b`/`pk8`） |

## 2. 诚实声明

- `release/ui_previews/` 中的图片为 Python Pillow 生成的 **UI 设计预览图（Design Previews）**，明确标注并非真机运行截图。
- 本项目绝不提供、伪造或从第三方软件提取 MFi-v3 凭据；真机实测推荐优先使用 `Tools/LayLocBridge` 对接官方开发者模式接口。
"""
    (RELEASE / "ACCEPTANCE_STATUS.md").write_text(acceptance_md, encoding="utf-8")

    # 4. Generate SHA256SUMS.txt & RELEASE_MANIFEST.json
    deliverables = sorted(
        p for p in RELEASE.rglob("*")
        if p.is_file() and p.name not in ("SHA256SUMS.txt", "RELEASE_MANIFEST.json")
    )
    sums_lines = []
    manifest_entries = []
    for f in deliverables:
        rel = f.relative_to(RELEASE).as_posix()
        digest = sha256_file(f)
        sums_lines.append(f"{digest}  {rel}")
        manifest_entries.append({"path": rel, "size_bytes": f.stat().st_size, "sha256": digest})

    (RELEASE / "SHA256SUMS.txt").write_text("\n".join(sums_lines) + "\n", encoding="utf-8")
    manifest = {
        "project": "LayLoc",
        "version": "1.0.0",
        "license": "AGPL-3.0-only",
        "final_device_acceptance_passed": False,
        "acceptance_status": "Pending macOS Compilation & Physical Device Verification",
        "deliverables": manifest_entries,
    }
    (RELEASE / "RELEASE_MANIFEST.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(f"Packaged {len(manifest_entries)} release files into {RELEASE}")


if __name__ == "__main__":
    main()
