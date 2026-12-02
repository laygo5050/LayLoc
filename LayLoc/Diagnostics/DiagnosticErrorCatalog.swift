// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation

public enum DiagnosticErrorCatalog {
    public static func permissionDenied() -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-PERM-001",
            category: .permission,
            title: "Location Permission Denied / 定位权限被拒绝",
            detail: "LayLoc cannot monitor CoreLocation telemetry or retain background location execution without permission.",
            probableCauses: [
                "User tapped 'Don't Allow' on initial prompt.",
                "Global Location Services is disabled in iOS Settings.",
            ],
            remediationSteps: [
                "Open iOS Settings -> Privacy & Security -> Location Services -> LayLoc.",
                "Select 'Always' (recommended for background) or 'While Using the App' and enable Precise Location.",
            ]
        )
    }

    public static func missingMFiCredentials() -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-MFI-001",
            category: .credential,
            title: "Missing Authorized MFi-v3 Credentials / 缺少合法 MFi-v3 凭据",
            detail: "The MFi Virtual Accessory Engine requires user-imported authorized PKCS#7 (.p7b) and PKCS#8 (.pk8) credentials stored in Keychain.",
            probableCauses: [
                "Open-source builds intentionally omit proprietary Apple MFi credentials.",
                "No valid .p7b/.pk8 pair has been imported in Settings -> MFi Credential Vault.",
            ],
            remediationSteps: [
                "Switch to 'Developer Host Bridge' engine (recommended for authorized QA without MFi hardware).",
                "Or import your organization's Apple-authorized MFi-v3 certificate.p7b & identity.pk8 in Settings.",
            ]
        )
    }

    public static func mfiAuthRejected() -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-MFI-002",
            category: .credential,
            title: "iAP2 MFi Authentication Rejected (0xAA04) / 外设鉴权被系统拒绝",
            detail: "accessoryd rejected the certificate chain or challenge signature during iAP2 0xAA02/0xAA04.",
            probableCauses: [
                "Certificate is self-signed or expired rather than issued under Apple's MFi CA.",
                "Private key scalar does not match the leaf certificate.",
            ],
            remediationSteps: [
                "Verify certificate validity and chain completeness.",
                "Use Developer Host Bridge engine for non-MFi authorized testing.",
            ]
        )
    }

    public static func virtualTransportUnavailable(detail: String) -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-TRANS-001",
            category: .transport,
            title: "CoreAccessories Transport Unavailable / 虚拟外设通道不可用",
            detail: detail,
            probableCauses: [
                "Running on iOS Simulator where CoreAccessories.framework / accessoryd is absent.",
                "Apple changed private ACCTransportClient ABI on this iOS release.",
            ],
            remediationSteps: [
                "Switch engine to 'Developer Host Bridge' or 'CoreLocation GPX Test Engine'.",
            ]
        )
    }

    public static func bridgeUnreachable(detail: String) -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-BRIDGE-001",
            category: .bridge,
            title: "Developer Bridge Unreachable / 开发者伴侣桥接未连接",
            detail: detail,
            probableCauses: [
                "Tools/LayLocBridge daemon is not running on the paired host.",
                "Incorrect URL or mismatched Bearer token.",
                "iOS device Developer Mode is disabled or USB/Wi-Fi pairing is broken.",
            ],
            remediationSteps: [
                "Run `python -m Tools.LayLocBridge.cli serve` on the host workstation.",
                "Copy the printed Bearer token into Settings -> Developer Bridge.",
                "Confirm iOS Developer Mode is ON and device is trusted.",
            ]
        )
    }

    public static func bridgeNoDeviceAttached() -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-BRIDGE-002",
            category: .bridge,
            title: "Bridge Running in Dry-Run Mode (No iOS Device Attached) / 桥接未检测到真机",
            detail: "LayLocBridge responded cleanly, but reports `device_attached: false`.",
            probableCauses: [
                "No physical iPhone/iPad is connected via USB/Wi-Fi usbmux.",
                "pymobiledevice3 is not installed on the companion host.",
            ],
            remediationSteps: [
                "Connect an authorized Developer-Mode iPhone via USB and trust the host.",
                "Ensure `pymobiledevice3` is installed in the host Python environment.",
            ]
        )
    }

    public static func localTunnelMissingPairing() -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-TUNNEL-001",
            category: .credential,
            title: "Missing Device Pairing File / 缺少本机配对文件",
            detail: "On-device LocalDevVPN location simulation requires your iPhone's .mobiledevicepairing file imported once.",
            probableCauses: [
                "No .mobiledevicepairing / .plist pairing file has been imported yet.",
            ],
            remediationSteps: [
                "Tap Pair at the top and import your .mobiledevicepairing file from Files or AirDrop.",
                "Ensure LocalDevVPN / StosVPN is turned ON in iOS VPN Settings.",
            ]
        )
    }

    public static func localTunnelFailed(detail: String) -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-TUNNEL-002",
            category: .bridge,
            title: "On-Device Tunnel Error / 本机隧道连接失败",
            detail: detail,
            probableCauses: [
                "LocalDevVPN / StosVPN is currently OFF or paused.",
                "iOS Developer Mode is disabled, or pairing file does not match this device.",
            ],
            remediationSteps: [
                "Open LocalDevVPN / StosVPN and ensure the VPN status icon is active.",
                "Confirm iOS Settings -> Privacy & Security -> Developer Mode is ON.",
                "Re-import the latest .mobiledevicepairing file generated from your PC/Mac.",
            ]
        )
    }

    public static func localTunnelError(code: String?, detail: String) -> StructuredSimulationError {
        switch (code ?? "").uppercased() {
        case "VPN_OFF":
            return StructuredSimulationError(
                code: "LL-TUNNEL-VPN",
                category: .bridge,
                title: "LocalDevVPN / Wi-Fi Unreachable / 未连接 LocalDevVPN 或 Wi-Fi",
                detail: detail,
                probableCauses: [
                    "LocalDevVPN is disconnected or subnet is not 10.7.0.2/30 -> 10.7.0.1/32.",
                    "Wi-Fi is turned off (iOS remotepairingd requires an active Wi-Fi interface).",
                    "Custom loopback host IP in Pairing does not match LocalDevVPN Device IP.",
                ],
                remediationSteps: [
                    "打开 LocalDevVPN 确认 Connected（10.7.0.2/30 与 10.7.0.1/32）并保持 Wi-Fi 已连接",
                    "检查「配对电脑」中的地址为 10.7.0.1 后重试",
                ]
            )
        case "DVT_UNAVAILABLE", "DVT_FAILED", "RSD_FAILED":
            return StructuredSimulationError(
                code: "LL-TUNNEL-DDI",
                category: .systemPolicy,
                title: "Developer Disk Image Not Ready / 开发者镜像未挂载",
                detail: detail,
                probableCauses: [
                    "iPhone rebooted and cleared the mounted Personalized Developer Disk Image.",
                    "iOS Developer Mode is turned off.",
                ],
                remediationSteps: [
                    "手机重启后需连接电脑重新挂载一次 Personalized DDI",
                    "确认「设置 → 隐私与安全性 → 开发者模式」已开启",
                ]
            )
        case "RP_PAIR_VERIFY_FAILED", "RP_HANDSHAKE_FAILED", "INVALID_PAIRING":
            return StructuredSimulationError(
                code: "LL-TUNNEL-PAIR",
                category: .credential,
                title: "Remote Pairing File Rejected / 配对文件校验失败",
                detail: detail,
                probableCauses: [
                    ".rppairing credential was reset, revoked, or generated for another device.",
                ],
                remediationSteps: [
                    "在电脑上保持手机解锁重新生成 .rppairing 文件并重新导入",
                ]
            )
        case "TIMEOUT":
            return StructuredSimulationError(
                code: "LL-TUNNEL-TIME",
                category: .transport,
                title: "Tunnel Handshake Timed Out / 本机隧道握手超时",
                detail: detail,
                probableCauses: [
                    "LocalDevVPN virtual interface stalled across background/network switch.",
                    "remotepairingd ephemeral port shifted before Bonjour refreshed.",
                ],
                remediationSteps: [
                    "在 LocalDevVPN 中先 Disconnect 再重新 Connect",
                    "确认 Wi-Fi 畅通后点击重试",
                ]
            )
        case "SERVICE_UNAVAILABLE":
            return StructuredSimulationError(
                code: "LL-TUNNEL-RP",
                category: .configuration,
                title: "iOS 26.4+/27 Requires .rppairing / 请导入 .rppairing 文件",
                detail: detail,
                probableCauses: [
                    "Legacy Lockdown port 62078 is blocked over LocalDevVPN on iOS 26.4+ / 27.",
                ],
                remediationSteps: [
                    "导入由 idevice_pair 生成的 .rppairing 配对文件",
                ]
            )
        default:
            return localTunnelFailed(detail: detail)
        }
    }

    public static func distanceScreeningSuspected(deltaMeters: Double) -> StructuredSimulationError {
        StructuredSimulationError(
            code: "LL-SYS-001",
            category: .systemPolicy,
            title: "System Cache / Screening Drift Detected / 检测到系统定位回弹或偏差",
            detail: String(format: "Measured CoreLocation differs from target by %.0f m.", deltaMeters),
            probableCauses: [
                "Target is >15 km away and locationd CLNmeaScreener detected nearby Wi-Fi/Cell signals.",
                "iOS cached previous GNSS/Wi-Fi fix or Developer simulation cleared.",
            ],
            remediationSteps: [
                "Use Developer Host Bridge for cross-city QA testing without CLNmeaScreener interference.",
                "Verify Precise Location is ON in iOS Settings.",
            ]
        )
    }
}
