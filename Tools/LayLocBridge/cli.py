"""CLI entrypoint for LayLoc Developer Companion Bridge."""

from __future__ import annotations

import argparse
import json
import secrets
import socket
from pathlib import Path
from urllib.parse import urlencode

from Tools.ProtocolPoC.layloc_poc.gpx_and_route import RoutePoint, export_gpx

from .bridge_backend import auto_select_backend
from .bridge_server import create_app


def detect_lan_ip() -> str:
    """Best-effort local LAN IPv4 detection without making outbound connections."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("10.255.255.255", 1))
        ip = sock.getsockname()[0]
        if ip and not ip.startswith("127."):
            return ip
    except OSError:
        pass
    finally:
        sock.close()
    try:
        host_ip = socket.gethostbyname(socket.gethostname())
        if host_ip and not host_ip.startswith("127."):
            return host_ip
    except OSError:
        pass
    return "127.0.0.1"


def build_pairing_uri(host: str, port: int, token: str) -> str:
    effective_host = detect_lan_ip() if host in ("0.0.0.0", "::", "") else host
    base_url = f"http://{effective_host}:{port}"
    return "layloc://pair?" + urlencode({"url": base_url, "token": token})


def print_pairing_banner(host: str, port: int, token: str) -> None:
    uri = build_pairing_uri(host, port, token)
    effective_host = detect_lan_ip() if host in ("0.0.0.0", "::", "") else host
    print("\n" + "=" * 60)
    print("  LayLoc 伴侣桥接已就绪 (LayLocBridge Ready)")
    print("=" * 60)
    print(f"  局域网地址 : http://{effective_host}:{port}")
    print(f"  配对令牌   : {token}")
    print(f"  一键配对码 : {uri}")
    try:
        import qrcode

        qr = qrcode.QRCode(border=1)
        qr.add_data(uri)
        qr.make(fit=True)
        print("\n  用 iPhone 相机扫码配对 / Scan with iPhone Camera:")
        qr.print_ascii(invert=True)
    except Exception:
        print("  (提示: 复制上方一键配对码到手机 LayLoc 点「粘贴配对码」即可)")
    print("=" * 60 + "\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="layloc-bridge", description="LayLoc Developer Companion Bridge")
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Start REST + WebSocket bridge with QR pairing")
    serve_p.add_argument("--host", default="0.0.0.0")
    serve_p.add_argument("--port", type=int, default=18492)
    serve_p.add_argument("--token", default=None, help="Optional bearer token (ephemeral random token generated if omitted)")
    serve_p.add_argument("--dry-run", action="store_true")

    sub.add_parser("probe-devices", help="Detect connected iOS developer devices or simulator")

    set_p = sub.add_parser("set", help="Set simulated location on connected device")
    set_p.add_argument("latitude", type=float)
    set_p.add_argument("longitude", type=float)
    set_p.add_argument("--altitude", type=float, default=10.0)
    set_p.add_argument("--dry-run", action="store_true")

    clear_p = sub.add_parser("clear", help="Clear simulated location and restore real GPS")
    clear_p.add_argument("--dry-run", action="store_true")

    gpx_p = sub.add_parser("export-gpx", help="Generate a standard GPX 1.1 file for Xcode/Simulator")
    gpx_p.add_argument("--name", default="LayLocPoint")
    gpx_p.add_argument("--lat", type=float, required=True)
    gpx_p.add_argument("--lon", type=float, required=True)
    gpx_p.add_argument("--alt", type=float, default=10.0)
    gpx_p.add_argument("--out", required=True)

    args = parser.parse_args(argv)
    if args.command == "probe-devices":
        backend = auto_select_backend(prefer_dry_run=False)
        print(json.dumps(backend.probe().__dict__, indent=2, ensure_ascii=False))
        return 0

    if args.command == "set":
        backend = auto_select_backend(prefer_dry_run=args.dry_run)
        print(json.dumps(backend.set_location(args.latitude, args.longitude, args.altitude).__dict__, indent=2, ensure_ascii=False))
        return 0

    if args.command == "clear":
        backend = auto_select_backend(prefer_dry_run=args.dry_run)
        print(json.dumps(backend.clear_location().__dict__, indent=2, ensure_ascii=False))
        return 0

    if args.command == "export-gpx":
        xml_str = export_gpx(args.name, [RoutePoint(args.lat, args.lon, args.alt, args.name)])
        Path(args.out).write_text(xml_str, encoding="utf-8")
        print(f"Wrote GPX 1.1 to {args.out}")
        return 0

    if args.command == "serve":
        import uvicorn

        token = args.token or secrets.token_urlsafe(24)
        print_pairing_banner(args.host, args.port, token)
        app = create_app(backend=auto_select_backend(prefer_dry_run=args.dry_run), auth_token=token)
        uvicorn.run(app, host=args.host, port=args.port, log_level="info")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
