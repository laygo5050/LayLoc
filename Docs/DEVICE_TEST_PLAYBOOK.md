# 真机最小化测试与日志采集剧本 (DEVICE_TEST_PLAYBOOK.md)

当您具备 macOS + Xcode 与已开启「开发者模式」的物理 iPhone / iPad 时，可按以下最小步骤完成真机验证并导出日志供后续分析：

## 步骤 1：在 macOS 编译并安装至真机
```bash
git clone <your-layloc-repo> && cd LayLoc
xcodegen generate
open LayLoc.xcodeproj
```
在 Xcode 中为 `LayLoc` target 选择您的 Apple Developer Team，连接 iPhone/iPad 后按下 `⌘R` 编译安装。

## 步骤 2：启动宿主伴侣桥接（如测试 Developer Host Bridge 引擎）
```bash
python3 -m pip install -r Tools/LayLocBridge/requirements.txt pymobiledevice3
python3 -m Tools.LayLocBridge.cli probe-devices
python3 -m Tools.LayLocBridge.cli serve --host 0.0.0.0 --port 18492
```
记下终端输出的 Bearer Token 与 Mac 局域网 IP（或通过 USB 隧道转发 `18492`）。

## 步骤 3：核心场景实测清单（按顺序勾选）
1. **首次启动与权限拒绝**：点击“不允许”定位 → 检查「调试诊断」是否正确提示 `LL-PERM-001`；随后到系统设置改为“始终”+“精确位置”，确认页面即时更新。
2. **定点模拟与实测核对**：在「定位首页」选点并启动模拟 → 打开「调试诊断」确认 `CoreLocation 实测` 误差 `< 5 m` 且来源标识与引擎匹配。
3. **连续切换位置**：运行中连续点击 3 个不同测试点，确认目标实时刷新。
4. **轨迹暂停/恢复与摇杆**：运行轨迹中途暂停 10 秒再恢复；切换摇杆验证航向与累计距离。
5. **锁屏 / 前后台切换 / 低电量模式**：锁屏 2 分钟并切至后台再返回，确认后台快照与状态无崩溃；开启低电量模式观察设置页状态更新。
6. **停止并恢复真实定位**：点击「停止并恢复」，在「调试诊断」确认坐标切回真实位置、来源标识恢复 `false`。
7. **MFi-v3 凭据测试（仅限持有官方授权凭据者）**：在「设置 → 授权 MFi-v3 凭据保险库」导入 `certificate.p7b` 与 `identity.pk8` 后切换至 MFi 虚拟外设引擎验证。

## 步骤 4：导出真机日志用于自动分析
在 App **「调试诊断」** 页右上角点击 **导出脱敏日志**（生成 `LayLoc_Diagnostics_*.txt`），同时在 macOS 终端收集 Xcode test 日志（`./Build/build_ios.sh` 输出在 `build-output/logs/`），合并提交分析即可。
