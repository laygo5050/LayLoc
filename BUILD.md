# 构建、签名与自动化验证说明 (BUILD.md)

## 1. 环境分工与客观条件说明

| 环境 | 可执行任务 | 不可执行任务 |
| :--- | :--- | :--- |
| **Windows 11 (当前主机)** | 协议 PoC 运行、`LayLocBridge` 服务运行、静态代码与本地化/安全审计、`LayLoc.xcodeproj` 生成、`pytest` 自动化测试、`release/` 源码与桥接打包 | 原生 iOS `arm64` 编译、`xcodebuild test`、IPA 打包 |
| **macOS + Xcode 15/16 或 GitHub Actions `macos-15`** | 完整 Debug / Release 编译、iOS Simulator `XCTest` 运行、未签名 IPA 打包（`release/LayLoc-unsigned.ipa`）与真机调试签名安装 | 若无授权 MFi 凭据，`MFiVirtualAccessoryEngine` 仍不可通过系统 `0xAA04` 鉴权 |

> **重要声明**：未签名的 `LayLoc-unsigned.ipa` **不能直接安装**到非越狱 iPhone/iPad，必须先使用个人/企业/开发者 Apple 签名证书（Xcode Automatic Signing 或合法自签工具）完成签名。

---

## 2. Windows 11 一键验证与打包

```powershell
powershell -ExecutionPolicy Bypass -File Build/verify_windows.ps1
```

该脚本自动执行：
1. 工具链检查（`git`, `python`, `pytest`）
2. 从 `project.yml` 与源码树重新生成确定性 `LayLoc.xcodeproj`
3. 运行 `Tools/LayLocAudit/audit_project.py` 并输出 `release/reports/audit_report.json`
4. 运行 `python -m pytest -v Tests/WindowsVerification` 并输出 `release/reports/pytest_report.txt`
5. 生成诚实标注的 UI 设计预览图（`release/ui_previews/`）
6. 打包 `release/LayLoc-source-v1.0.0.zip`、`release/LayLocBridge-v1.0.0.zip`、`release/SHA256SUMS.txt` 与 `release/RELEASE_MANIFEST.json`

---

## 3. macOS 一键构建、测试与未签名 IPA 打包

在具备 Xcode 15.4+ 的 macOS 机器上执行：

```bash
chmod +x Build/build_ios.sh
./Build/build_ios.sh
```

脚本步骤：
1. 校验 `xcodebuild`、`swift` 版本，日志写入 `build-output/logs/`
2. 调用 `xcodegen generate`（若未安装 XcodeGen 则回退 `python3 Build/generate_xcodeproj.py`）
3. 执行静态项目审计
4. 编译 Debug 并于 iOS Simulator 上运行 `LayLocUnitTests`
5. 执行 `xcodebuild build -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO`
6. 生成明确标注未签名的 `release/LayLoc-unsigned.ipa` 及 `.sha256` 校验文件

如需真机调试安装：打开 `LayLoc.xcodeproj`，在 `LayLoc` target 的 **Signing & Capabilities** 中选择您的 Apple Developer Team，连接已开启 **开发者模式** 的 iPhone/iPad 后点击 Run (`⌘R`)。

---

## 4. 启动官方开发者伴侣桥接 (`LayLocBridge`)

```bash
python -m pip install -r Tools/LayLocBridge/requirements.txt
# 若需连接实体 iPhone 进行官方 DVT 开发者定位模拟：
python -m pip install pymobiledevice3

# 探测已连接设备
python -m Tools.LayLocBridge.cli probe-devices

# 启动本地 REST/WebSocket 桥接（自动生成一次性高熵 Bearer Token）
python -m Tools.LayLocBridge.cli serve
```

在 iOS 端 LayLoc「设置中心」填入桥接地址与终端打印的 Bearer Token 后，即可通过合法开发者模式通道完成定位测试。
