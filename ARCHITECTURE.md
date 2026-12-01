# LayLoc 系统技术架构文档 (ARCHITECTURE.md)

## 1. 总体分层与可替换引擎架构

LayLoc 采用严格的**分层解耦 + 依赖倒置**设计，确保业务界面（SwiftUI）、轨迹/地图/存储与底层定位注入引擎彻底分离。未来任意 iOS 版本对某种定位路径（如私有框架或宿主协议）发生变化时，仅需实现或替换单个 `LocationSimulationEngine` 插件即可。

```mermaid
flowchart TD
    UI["SwiftUI Presentation Layer<br/>(5 Tabs / iPad SplitView)"] --> Coord["LocationEngineCoordinator<br/>(State Machine & Recovery)"]
    App["App Lifecycle & AppIntents"] --> Coord
    Route["Route & Joystick<br/>(TrajectoryPlaybackEngine / JoystickController / GPXCodec)"] --> Coord
    Map["Map Services<br/>(InteractiveMapView / CoordinateTransform / GeodesicMath)"] --> UI
    Storage["Storage Layer<br/>(Favorites / History / BackupManager)"] --> UI
    Diagnostics["Diagnostics & Redaction<br/>(DiagnosticSnapshot / StructuredLogger / ErrorCatalog)"] --> Coord
    Security["Security & Permissions<br/>(PermissionManager / KeychainVault / MFiCredentialProvider / PrivacyGuard)"] --> Coord

    Coord --> Registry["LocationEngineRegistry<br/>(Pluggable Protocol: LocationSimulationEngine)"]
    Registry --> E1["DeveloperHostBridgeEngine<br/>(REST + WebSocket -> Tools/LayLocBridge)"]
    Registry --> E2["CoreLocationGPXEngine<br/>(GPX 1.1 + App-Scoped QA Replay)"]
    Registry --> E3["MFiVirtualAccessoryEngine<br/>(CoreAccessories + iAP2 + MFi-v3 + NMEA-0183)"]
    Registry --> E4["ExternalMFiMonitorEngine<br/>(Physical MFi GNSS Observer)"]

    E1 --> Host["Tools/LayLocBridge<br/>(pymobiledevice3 DVT / xcrun simctl / dry-run)"]
    E3 --> Proto["LayLoc/Protocol<br/>(LLVirtualAccessoryTransport / LLIAP2Wire / LLMFiSigner / NMEA0183)"]
```

---

## 2. 模块职责边界

| 模块目录 | 核心类型 | 职责 |
| :--- | :--- | :--- |
| `LayLoc/App` | `LayLocApp`, `AppContainer`, `LayLocAppIntents` | 应用入口、DI 容器组装、`ScenePhase` 生命周期、Deep Link/GPX 接收、`AppIntents` |
| `LayLoc/UI` | `RootNavigationView`, 5 大页面 + Sheets + `DesignSystem` | iPhone `TabView` / iPad `NavigationSplitView` 界面、状态展示、无障碍交互 |
| `LayLoc/LocationEngine` | `LocationSimulationEngine`, `LocationEngineCoordinator`, `CoreLocationObserver`, `BackgroundSessionManager` | 插件注册表、启动/更新/停止恢复闭环、CoreLocation 实测对比、后台会话及断连退避自愈 |
| `LayLoc/Protocol` | `LLASN1DER`, `LLMFiSigner`, `LLIAP2Wire`, `LLStreamSocket`, `LLVirtualAccessoryTransport`, `IAP2LinkSession`, `NMEA0183Generator`, `DeveloperBridgeClient` | iAP2 帧编解码、ASN.1/ECDSA P-256 签名、NMEA-0183 生成与降级清理、伴侣桥接 HTTP/WS 客户端 |
| `LayLoc/Map` | `CoordinateTransform`, `GeodesicMath`, `MapSearchService`, `MapStyleOption`, `InteractiveMapView` | 中国大陆多边形 GCJ-02 ↔ WGS-84、距离/方位角计算、MapKit/WGS-84 瓦片地图 |
| `LayLoc/Route` | `RouteModels`, `GPXCodec`, `TrajectoryPlaybackEngine`, `JoystickController`, `RoutePlannerService` | 路网/手绘规划、GPX 1.0/1.1 编解码、单次/循环/往返、360° 摇杆运动学 |
| `LayLoc/Storage` | `LocalStorageManager`, `FavoritesRepository`, `HistoryRepository`, `BackupManager` | 本地优先原子 JSON 持久化（排除 iCloud 备份）、分组收藏、历史与备份导出恢复 |
| `LayLoc/Diagnostics` | `DiagnosticModels`, `StructuredLogger`, `DiagnosticErrorCatalog`, `LogExporter` | 15 项诊断快照、自动脱敏环形日志、结构化错误排查建议与日志导出 |
| `LayLoc/Security` | `PermissionManager`, `KeychainVault`, `MFiCredentialProvider`, `PrivacyGuard` | 定位权限状态跟踪、Keychain 安全存储、MFi 凭据校验、本地隐私护栏 |
| `Tools/ProtocolPoC` | `iap2_wire.py`, `mfi_signer.py`, `nmea0183.py`, `geo_math.py`, `gpx_and_route.py` | 可在 Windows/Linux/macOS 独立运行验证的协议与数学 PoC |
| `Tools/LayLocBridge` | `bridge_server.py`, `bridge_backend.py`, `cli.py` | 绑定 `127.0.0.1`、带 Bearer 鉴权的官方开发者伴侣桥接服务 |

---

## 3. 核心调用链：位置模拟、更新与恢复真实定位

```mermaid
sequenceDiagram
    participant User as 用户 (UI)
    participant Coord as LocationEngineCoordinator
    participant Eng as Active LocationSimulationEngine
    participant BG as BackgroundSessionManager
    participant CL as CoreLocationObserver

    User->>Coord: startSimulation(target)
    Coord->>BG: prepareForSession() + beginBackgroundTask
    Coord->>Eng: start(target)
    Eng-->>Coord: state = .running / .active
    Coord->>BG: activateLocationSubscription()
    CL-->>Coord: didUpdateLocations (lat, lon, sourceInformation)
    Coord->>Coord: 计算 target vs measured 误差(米) & 状态判定

    User->>Coord: updateTarget(newTarget) / Trajectory Tick
    Coord->>Eng: update(newTarget)

    User->>Coord: stopAndRestore()
    Coord->>Eng: stopAndRestore() (发送降级/Void NMEA + RST 或 clear DVT)
    Coord->>BG: stop() (释放后台定位断言 & 隐藏指示器)
    Coord->>CL: 持续观察直到恢复真实定位或明确提示刷新
```

---

## 4. 线程安全与资源管理设计

1. **MainActor UI 隔离**：`LocationEngineCoordinator`、`CoreLocationObserver`、`BackgroundSessionManager` 均运行在 `@MainActor`，避免跨线程发布 SwiftUI 状态引发竞态。
2. **协议与串口隔离**：`IAP2LinkSession` 与 `LLVirtualAccessoryTransport` 使用独立串行队列 (`DISPATCH_QUEUE_SERIAL`) 与 `NSLock`/`NSCondition`，防止重连时新旧 endpoint 冲突。
3. **无静默音频功耗控制**：后台保活仅使用 iOS 原生 `UIBackgroundModes: location` + 条件化 `CLBackgroundActivitySession`（iOS 17+），并通过事件驱动 `poll()` 与低功耗退避策略避免高频唤醒。
4. **本地优先与敏感信息隔离**：所有收藏、历史、日志仅存本地沙盒；MFi 凭据只存 Keychain；`StructuredLogger` 与 `RedactingLogger` 在落盘和导出前强制正则抹除 PEM 私钥块与 Bearer Token。
