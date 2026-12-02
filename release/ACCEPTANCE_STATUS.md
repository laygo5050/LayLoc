# LayLoc v1.0.0 最终交付与验收状态 (ACCEPTANCE_STATUS.md)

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
