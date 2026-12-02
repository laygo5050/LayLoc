"""Pluggable host backends for Apple Developer Location Simulation.

Strictly uses sanctioned developer tools (`pymobiledevice3`, `xcrun simctl`/`devicectl`)
when available, or explicitly reports `device_attached: false` in verification dry-run mode.
"""

from __future__ import annotations

import importlib.util
import json
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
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
        return importlib.util.find_spec("pymobiledevice3") is not None or shutil.which("pymobiledevice3") is not None

    @staticmethod
    def _cli_prefix() -> list[str]:
        if importlib.util.find_spec("pymobiledevice3") is not None:
            return [sys.executable, "-m", "pymobiledevice3"]
        return ["pymobiledevice3"]

    @staticmethod
    def _probe_tunneld() -> tuple[bool, int]:
        try:
            with urllib.request.urlopen("http://127.0.0.1:49151", timeout=0.6) as resp:
                if resp.status == 200:
                    data = json.loads(resp.read().decode("utf-8"))
                    if isinstance(data, dict):
                        return (len(data) > 0, len(data))
                    if isinstance(data, list):
                        return (len(data) > 0, len(data))
                    return (True, 1)
        except (urllib.error.URLError, ValueError, OSError):
            pass
        return (False, 0)

    def _base_cmd(self, use_tunnel: bool = False) -> list[str]:
        cmd = self._cli_prefix() + ["developer", "dvt", "simulate-location"]
        if use_tunnel:
            cmd.extend(["--tunnel", ""])
        elif self._udid:
            cmd.extend(["--udid", self._udid])
        return cmd

    def probe(self) -> BridgeBackendStatus:
        attached = False
        detail = "pymobiledevice3 not found (run: pip install pymobiledevice3)"
        if self.is_available():
            tunnel_ok, tunnel_count = self._probe_tunneld()
            usbmux_attached = False
            try:
                proc = subprocess.run(
                    self._cli_prefix() + ["usbmux", "list"],
                    capture_output=True,
                    text=True,
                    timeout=8,
                )
                usbmux_attached = proc.returncode == 0 and ("UniqueDeviceID" in proc.stdout or "Identifier" in proc.stdout)
            except (OSError, subprocess.SubprocessError):
                usbmux_attached = False

            attached = tunnel_ok or usbmux_attached
            if tunnel_ok:
                detail = f"iOS tunneld ready ({tunnel_count} tunnel(s)) + Developer DVT simulation ready"
            elif usbmux_attached:
                detail = "USB device detected via usbmux (for iOS 17+/18+, also run: pymobiledevice3 remote tunneld)"
            else:
                detail = "pymobiledevice3 ready; connect iPhone via USB (and run tunneld for iOS 17+/18+)"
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

    def _run_sim_cmd(self, tail_args: list[str]) -> subprocess.CompletedProcess[str]:
        tunnel_ok, _ = self._probe_tunneld()
        attempts: list[list[str]] = []
        if tunnel_ok:
            attempts.append(self._base_cmd(use_tunnel=True) + tail_args)
        attempts.append(self._base_cmd(use_tunnel=False) + tail_args)

        last_proc: Optional[subprocess.CompletedProcess[str]] = None
        for cmd in attempts:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
            last_proc = proc
            if proc.returncode == 0:
                return proc
        assert last_proc is not None
        return last_proc

    def set_location(self, latitude: float, longitude: float, altitude: float = 10.0) -> BridgeBackendStatus:
        proc = self._run_sim_cmd(["set", "--", f"{latitude:.7f}", f"{longitude:.7f}"])
        if proc.returncode != 0:
            raise RuntimeError(f"pymobiledevice3 set failed: {proc.stderr.strip() or proc.stdout.strip()}")
        self._active = True
        self._lat = latitude
        self._lon = longitude
        self._alt = altitude
        return self.probe()

    def clear_location(self) -> BridgeBackendStatus:
        proc = self._run_sim_cmd(["clear"])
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
