# 已知问题与 iOS 兼容性说明 (KNOWN_ISSUES_COMPATIBILITY.md)

## 1. 系统版本与设备兼容性

| 平台 | 支持范围 | 说明 |
| :--- | :--- | :--- |
| **iPhone (iOS)** | **iOS 16.0+** | 支持深色/浅色模式、Dynamic Type、AppIntents 快捷指令与现代 SwiftUI 布局；不兼容 iOS 15 及以下（Issue #6 / #45 已证实缺少部分 API）。 |
| **iPad (iPadOS)** | **iPadOS 16.0+** | 原生适配 `NavigationSplitView` 侧边栏与横竖屏切换。 |
| **iOS Simulator** | 支持 UI / 单元测试 / `CoreLocationGPXEngine` / `LayLocBridge (simctl)` | Simulator 不包含真机 `CoreAccessories.framework` 与 `accessoryd`，选择 MFi 虚拟外设引擎时会诚实提示 `LL-TRANS-001`。 |

## 2. 技术方案客观限制

1. **MFi-v3 虚拟外设引擎限制**
   - **硬性凭据要求**：必须由用户导入 Apple MFi Program 官方签发的 `certificate.p7b` 与 `identity.pk8`；开源版本不包含且严禁伪造凭据。
   - **>15 km 远距离 `CLNmeaScreener` 筛查**：根据上游 Reloc Issues #23 / #47 / #50 / #51 取证，系统 `locationd` 会通过附近 Wi-Fi BSSID 与基站瓦片校验外设 NMEA。超过 15 km 跨城测试如受网络/缓存筛查干扰，推荐使用 **Developer Host Bridge 引擎**（官方 DVT 接口无 15 km 限制）。
   - **私有框架风险**：`CoreAccessories.framework` 属于苹果非公开系统框架，未来 iOS 大版本可能变更 `ACCTransportClient` ABI（LayLoc 已通过 `NSMethodSignature` 前置探测防止崩溃并安全降级）。
2. **后台保活边界**
   - 非越狱 iOS 不允许第三方 App 永久后台驻留，高内存负载下系统 Jetsam 仍可能回收后台进程。LayLoc 通过自动保存 `InterruptedSessionSnapshot` 在重新打开时协助恢复上下文。
3. **中国大陆 MapKit 地图行为**
   - 原生 `MapKit` 在中国大陆自动使用合规 GCJ-02 底图；LayLoc 内置多边形双向转换，但在切换 `WGS-84 (OSM)` 瓦片视图时受限于网络访问环境与 OSM 服务限流策略。
