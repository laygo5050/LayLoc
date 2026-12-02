"""LAN IPv4 discovery and UDP broadcast responder for LayLocBridge."""

from __future__ import annotations

import json
import socket
import threading
from typing import Callable, Optional

DEFAULT_DISCOVERY_PORT = 18493
DISCOVERY_MAGIC = b"LAYLOC_DISCOVER"


def _ip_priority(ip: str) -> tuple[int, str]:
    """Rank LAN IPv4 addresses so physical Wi-Fi / iPhone Hotspot outrank virtual NICs."""
    if ip.startswith("172.20.10."):
        # Personal Hotspot subnet
        return (0, ip)
    if ip.startswith("192.168.1.") or ip.startswith("192.168.0.") or ip.startswith("192.168.31.") or ip.startswith("192.168.50."):
        return (1, ip)
    if ip.startswith("192.168."):
        return (2, ip)
    if ip.startswith("10."):
        return (3, ip)
    if ip.startswith("172."):
        return (4, ip)
    return (5, ip)


def _is_usable_lan_ipv4(ip: str) -> bool:
    if not ip or ip.startswith("127.") or ip.startswith("169.254.") or ip == "0.0.0.0":
        return False
    parts = ip.split(".")
    if len(parts) != 4:
        return False
    try:
        nums = [int(p) for p in parts]
    except ValueError:
        return False
    return all(0 <= n <= 255 for n in nums)


def collect_lan_ipv4_addresses() -> list[str]:
    """Return deduplicated usable local IPv4 addresses sorted with most likely LAN first."""
    candidates: list[str] = []
    default_ip: Optional[str] = None

    for probe_target in (("192.168.1.254", 1), ("10.255.255.255", 1)):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.connect(probe_target)
            ip = sock.getsockname()[0]
            if _is_usable_lan_ipv4(ip) and default_ip is None:
                default_ip = ip
            if _is_usable_lan_ipv4(ip) and ip not in candidates:
                candidates.append(ip)
        except OSError:
            pass
        finally:
            sock.close()

    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if _is_usable_lan_ipv4(ip) and ip not in candidates:
                candidates.append(ip)
    except OSError:
        pass

    candidates.sort(key=_ip_priority)
    if default_ip and default_ip in candidates:
        candidates.remove(default_ip)
        candidates.insert(0, default_ip)
    return candidates


class BridgeDiscoveryResponder:
    """UDP discovery responder answering `LAYLOC_DISCOVER` probes from the LayLoc iOS app."""

    def __init__(
        self,
        http_port: int = 18492,
        discovery_port: int = DEFAULT_DISCOVERY_PORT,
        is_pairing_open: Optional[Callable[[], bool]] = None,
        bind_host: str = "0.0.0.0",
    ) -> None:
        self.http_port = http_port
        self.discovery_port = discovery_port
        self._is_pairing_open = is_pairing_open or (lambda: True)
        self.bind_host = bind_host
        self._stop_event = threading.Event()
        self._sock: Optional[socket.socket] = None
        self._thread: Optional[threading.Thread] = None
        self.bound_port: Optional[int] = None

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        except OSError:
            pass
        sock.settimeout(0.3)
        sock.bind((self.bind_host, self.discovery_port))
        self.bound_port = sock.getsockname()[1]
        self._sock = sock
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._serve_loop, name="LayLocDiscovery", daemon=True)
        self._thread.start()

    def _serve_loop(self) -> None:
        assert self._sock is not None
        while not self._stop_event.is_set():
            try:
                data, addr = self._sock.recvfrom(1024)
            except socket.timeout:
                continue
            except OSError:
                break
            if not data.startswith(DISCOVERY_MAGIC):
                continue
            ips = collect_lan_ipv4_addresses() or ["127.0.0.1"]
            payload = {
                "service": "LayLocBridge",
                "host_name": socket.gethostname(),
                "port": self.http_port,
                "urls": [f"http://{ip}:{self.http_port}" for ip in ips],
                "pairing_open": bool(self._is_pairing_open()),
            }
            try:
                self._sock.sendto(json.dumps(payload, ensure_ascii=False).encode("utf-8"), addr)
            except OSError:
                continue

    def stop(self) -> None:
        self._stop_event.set()
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None
        if self._thread is not None:
            self._thread.join(timeout=1.5)
            self._thread = None
