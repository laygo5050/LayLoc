"""CLI entrypoint for LayLoc Developer Companion Bridge."""

from __future__ import annotations

import argparse
import json
import secrets
import threading
import webbrowser
from pathlib import Path
from urllib.parse import urlencode

from Tools.ProtocolPoC.layloc_poc.gpx_and_route import RoutePoint, export_gpx

from .bridge_backend import auto_select_backend
from .bridge_server import create_app
from .discovery import BridgeDiscoveryResponder, DEFAULT_DISCOVERY_PORT, collect_lan_ipv4_addresses


def detect_lan_ip() -> str:
    """Best-effort local LAN IPv4 detection without making outbound connections."""
    ips = collect_lan_ipv4_addresses()
    return ips[0] if ips else "127.0.0.1"


def build_pairing_uri(host: str, port: int, token: str) -> str:
    effective_host = detect_lan_ip() if host in ("0.0.0.0", "::", "") else host
    base_url = f"http://{effective_host}:{port}"
    return "layloc://pair?" + urlencode({"url": base_url, "token": token})


def print_pairing_banner(host: str, port: int, token: str) -> None:
    uri = build_pairing_uri(host, port, token)
    effective_host = detect_lan_ip() if host in ("0.0.0.0", "::", "") else host
    all_ips = collect_lan_ipv4_addresses()
    print("\n" + "=" * 60)
    print("  LayLoc 伴侣桥接已就绪 (LayLocBridge Ready)")
    print("=" * 60)
    print(f"  局域网地址 : http://{effective_host}:{port}")
    if len(all_ips) > 1:
        print(f"  可选网卡IP : {', '.join(all_ips)}")
    print(f"  浏览器配对页: http://127.0.0.1:{port}/pair")
    print(f"  配对令牌   : {token}")
    print(f"  一键配对码 : {uri}")
    try:
        import qrcode

        qr = qrcode.QRCode(border=1)
        qr.add_data(uri)
        qr.make(fit=True)
        print("\n  用 LayLoc App「扫一扫配对」或点「自动发现电脑」:")
        qr.print_ascii(invert=True)
    except Exception:
        print("  (提示: 打开上方浏览器配对页扫码，或复制一键配对码)")
    print("=" * 60 + "\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="layloc-bridge", description="LayLoc Developer Companion Bridge")
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Start REST + WebSocket bridge with QR & LAN auto-discovery")
    serve_p.add_argument("--host", default="0.0.0.0")
    serve_p.add_argument("--port", type=int, default=18492)
    serve_p.add_argument("--discovery-port", type=int, default=DEFAULT_DISCOVERY_PORT)
    serve_p.add_argument("--token", default=None, help="Optional bearer token (ephemeral random token generated if omitted)")
    serve_p.add_argument("--dry-run", action="store_true")
    serve_p.add_argument("--no-open-pair", action="store_true", help="Disable unauthenticated /v1/pair/claim one-tap discovery window")
    serve_p.add_argument("--no-browser", action="store_true", help="Do not auto-open browser QR pairing page")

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
        app = create_app(
            backend=auto_select_backend(prefer_dry_run=args.dry_run),
            auth_token=token,
            pairing_open_seconds=0 if args.no_open_pair else 600,
            advertised_port=args.port,
        )
        print_pairing_banner(args.host, args.port, token)
        responder = BridgeDiscoveryResponder(
            http_port=args.port,
            discovery_port=args.discovery_port,
            is_pairing_open=app.state.is_pairing_open,
        )
        try:
            responder.start()
        except OSError as exc:
            print(f"  [!] 局域网自动发现广播未开启 ({exc})，仍可直接使用扫码或粘贴配对。")

        if not args.no_browser:
            pair_url = f"http://127.0.0.1:{args.port}/pair"
            threading.Timer(1.0, lambda: webbrowser.open(pair_url)).start()

        try:
            uvicorn.run(app, host=args.host, port=args.port, log_level="info")
        finally:
            responder.stop()
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
