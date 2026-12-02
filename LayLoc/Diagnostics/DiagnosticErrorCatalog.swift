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
