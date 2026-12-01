"""Pluggable host backends for Apple Developer Location Simulation.

Strictly uses sanctioned developer tools (`pymobiledevice3`, `xcrun simctl`/`devicectl`)
when available, or explicitly reports `device_attached: false` in verification dry-run mode.
"""

from __future__ import annotations

import shutil
import subprocess
from dataclasses import dataclass
from typing import Optional, Protocol


@dataclass(frozen=True)
class BridgeBackendStatus:
    backend_name: str
    device_attached: bool
    system_wide_capable: bool
    reported_source_flag: str
    active: bool
    latitude: Optional[float] = None
    longitude: Optional[float] = None
    altitude: Optional[float] = None
    udid: Optional[str] = None
    detail: str = ""


class LocationBridgeBackend(Protocol):
    def probe(self) -> BridgeBackendStatus: ...
    def set_location(self, latitude: float, longitude: float, altitude: float = 10.0) -> BridgeBackendStatus: ...
    def clear_location(self) -> BridgeBackendStatus: ...


class VerificationDryRunBackend:
    """Honest dry-run backend used when no physical iPhone/Xcode Simulator is attached."""

    def __init__(self) -> None:
        self._active = False
        self._lat: Optional[float] = None
        self._lon: Optional[float] = None
        self._alt: Optional[float] = None

    def probe(self) -> BridgeBackendStatus:
        return BridgeBackendStatus(
            backend_name="verification_dry_run",
            device_attached=False,
            system_wide_capable=False,
            reported_source_flag="none (dry-run only — no iOS device attached)",
            active=self._active,
            latitude=self._lat,
            longitude=self._lon,
            altitude=self._alt,
            detail="No physical iPhone/iPad or Xcode Simulator detected; running protocol validation dry-run.",
        )

    def set_location(self, latitude: float, longitude: float, altitude: float = 10.0) -> BridgeBackendStatus:
        self._active = True
        self._lat = latitude
        self._lon = longitude
        self._alt = altitude
        return self.probe()

    def clear_location(self) -> BridgeBackendStatus:
        self._active = False
        self._lat = None
        self._lon = None
        self._alt = None
        return self.probe()


class PyMobileDevice3Backend:
    """Sanctioned Apple Developer Mode DVT location backend via `pymobiledevice3`."""

    def __init__(self, udid: Optional[str] = None) -> None:
        self._udid = udid
        self._active = False
        self._lat: Optional[float] = None
        self._lon: Optional[float] = None
        self._alt: Optional[float] = None

    @staticmethod
    def is_available() -> bool:
        return shutil.which("pymobiledevice3") is not None

    def _base_cmd(self) -> list[str]:
        cmd = ["pymobiledevice3", "developer", "dvt", "simulate-location"]
        if self._udid:
            cmd.extend(["--udid", self._udid])
        return cmd

    def probe(self) -> BridgeBackendStatus:
        attached = False
        detail = "pymobiledevice3 not found"
        if self.is_available():
            proc = subprocess.run(
                ["pymobiledevice3", "usbmux", "list"],
                capture_output=True,
                text=True,
                timeout=8,
            )
            attached = proc.returncode == 0 and ("UniqueDeviceID" in proc.stdout or "Identifier" in proc.stdout)
            detail = "Connected iOS device detected via usbmux" if attached else "pymobiledevice3 installed, no iOS device attached"
        return BridgeBackendStatus(
            backend_name="pymobiledevice3_dvt",
            device_attached=attached,
            system_wide_capable=attached,
            reported_source_flag="isSimulatedBySoftware=true",
            active=self._active,
            latitude=self._lat,
            longitude=self._lon,
            altitude=self._alt,
            udid=self._udid,
            detail=detail,
        )

    def set_location(self, latitude: float, longitude: float, altitude: float = 10.0) -> BridgeBackendStatus:
        cmd = self._base_cmd() + ["set", "--", f"{latitude:.7f}", f"{longitude:.7f}"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
        if proc.returncode != 0:
            raise RuntimeError(f"pymobiledevice3 set failed: {proc.stderr.strip() or proc.stdout.strip()}")
        self._active = True
        self._lat = latitude
        self._lon = longitude
        self._alt = altitude
        return self.probe()

    def clear_location(self) -> BridgeBackendStatus:
        cmd = self._base_cmd() + ["clear"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
        if proc.returncode != 0:
            raise RuntimeError(f"pymobiledevice3 clear failed: {proc.stderr.strip() or proc.stdout.strip()}")
        self._active = False
        self._lat = None
        self._lon = None
        self._alt = None
        return self.probe()


class XcodeSimctlBackend:
    """macOS Xcode Simulator location backend via `xcrun simctl location`."""

    def __init__(self, device_id: str = "booted") -> None:
        self._device_id = device_id
        self._active = False
        self._lat: Optional[float] = None
        self._lon: Optional[float] = None
        self._alt: Optional[float] = None

    @staticmethod
    def is_available() -> bool:
        return shutil.which("xcrun") is not None

    def probe(self) -> BridgeBackendStatus:
        return BridgeBackendStatus(
            backend_name="xcode_simctl",
            device_attached=self.is_available(),
            system_wide_capable=self.is_available(),
            reported_source_flag="isSimulatedBySoftware=true (Simulator)",
            active=self._active,
            latitude=self._lat,
            longitude=self._lon,
            altitude=self._alt,
            udid=self._device_id,
            detail="Xcode simctl backend" if self.is_available() else "xcrun unavailable",
        )

    def set_location(self, latitude: float, longitude: float, altitude: float = 10.0) -> BridgeBackendStatus:
        proc = subprocess.run(
            ["xcrun", "simctl", "location", self._device_id, "set", f"{latitude:.7f},{longitude:.7f}"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"xcrun simctl set failed: {proc.stderr.strip()}")
        self._active = True
        self._lat = latitude
        self._lon = longitude
        self._alt = altitude
        return self.probe()

    def clear_location(self) -> BridgeBackendStatus:
        proc = subprocess.run(
            ["xcrun", "simctl", "location", self._device_id, "clear"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"xcrun simctl clear failed: {proc.stderr.strip()}")
        self._active = False
        self._lat = None
        self._lon = None
        self._alt = None
        return self.probe()


def auto_select_backend(prefer_dry_run: bool = False) -> LocationBridgeBackend:
    if prefer_dry_run:
        return VerificationDryRunBackend()
    if PyMobileDevice3Backend.is_available():
        pmd = PyMobileDevice3Backend()
        if pmd.probe().device_attached:
            return pmd
    if XcodeSimctlBackend.is_available():
        return XcodeSimctlBackend()
    return VerificationDryRunBackend()
