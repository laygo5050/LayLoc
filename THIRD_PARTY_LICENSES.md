# 第三方开源许可与致谢 (Third-Party Licenses & Attributions)

LayLoc 遵守原始参考项目及所有引用开源技术的许可证要求，不引入任何闭源广告 SDK、埋点 SDK 或来源不明的二进制库。

## 1. 上游参考项目

| 项目 | 作者 | 许可证 | 用途说明 |
| :--- | :--- | :--- | :--- |
| [Reukix/Reloc](https://github.com/Reukix/Reloc) | Reukix | **GNU Affero General Public License v3.0 (`AGPL-3.0-only`)** | iAP2 / MFi-v3 / NMEA-0183 协议栈、CoreAccessories 虚拟外设架构研究及衍生参考。LayLoc 整体以 `AGPL-3.0-only` 开源发布，完整协议文本见 [LICENSE](./LICENSE)。 |
| [jkcoxson/idevice](https://github.com/jkcoxson/idevice) | Jackson Coxson | **MIT** | 纯 Rust 实现的 Lockdown / `CoreDeviceProxy` / RSD / DVT `LocationSimulation` 协议客户端（静态编译于 `Rust/LayLocDeviceTunnel/`，用于配合 LocalDevVPN 本机回环免电脑定位）。 |

## 2. iOS 原生系统框架（Apple SDK）

LayLoc iOS 客户端仅链接 Apple 官方系统框架（动态系统框架，非私有二进制静态打包）：
- `Foundation.framework`
- `UIKit.framework`
- `SwiftUI.framework`
- `MapKit.framework`
- `CoreLocation.framework`
- `Security.framework`
- `AppIntents.framework`
- `OSLog`

注：仅当用户在可选“MFi 虚拟外设引擎”中显式启用时，才在运行时通过 `dlopen` 探测系统 `CoreAccessories.framework`；未提供合法授权 MFi-v3 凭据时不会执行任何未授权认证或伪造操作。

## 3. 可选桌面伴侣桥接（`Tools/LayLocBridge/`）与测试工具

| 组件 | 许可证 | 用途 |
| :--- | :--- | :--- |
| FastAPI | MIT | 本地开发伴侣 REST/WebSocket 服务（`127.0.0.1`） |
| Uvicorn | BSD-3-Clause | ASGI 本地服务运行器 |
| Pydantic | MIT | 请求/响应与坐标严格校验 |
| cryptography | Apache-2.0 / BSD-3-Clause | 仅用于 PoC 单元测试中的 ASN.1 / ECDSA P-256 验证与临时测试密钥生成 |
| pytest | MIT | Windows 自动化协议、算法与伴侣桥接验证 |
| Pillow | HPND / MIT-CMU | 仅用于生成 AppIcon PNG 与诚实标注的 UI 设计预览图 |
| pymobiledevice3 *(可选)* | GPL-3.0 | 如用户连接已开启“开发者模式”的真机，可选通过 Apple 官方 DVT 开发者定位模拟接口下发坐标（未静态打包，由用户环境按需安装） |

## 4. 地图与地理编码服务声明

- 默认地图使用 Apple `MapKit`，遵守 Apple Maps 使用条款。
- 可选原生 WGS-84 瓦片地图（OpenStreetMap `tile.openstreetmap.org` / Esri World Imagery）保留合法版权归属（`© OpenStreetMap contributors` / `© Esri`），且受地域法规及服务限流策略约束。
- 中国大陆 GCJ-02 ↔ WGS-84 纠偏严格限定于中国大陆多边形区域，港澳台及海外地区保持零偏移。
