"""CLI entrypoint for LayLoc Developer Companion Bridge."""

from __future__ import annotations

import argparse
import json
import secrets
from pathlib import Path

import uvicorn

from Tools.ProtocolPoC.layloc_poc.gpx_and_route import RoutePoint, export_gpx

from .bridge_backend import auto_select_backend
from .bridge_server import create_app


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="layloc-bridge", description="LayLoc Developer Companion Bridge")
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Start localhost REST + WebSocket bridge")
    serve_p.add_argument("--host", default="127.0.0.1")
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
        token = args.token or secrets.token_urlsafe(24)
        print(f"[LayLocBridge] Ephemeral Bearer Token: {token}")
        app = create_app(backend=auto_select_backend(prefer_dry_run=args.dry_run), auth_token=token)
        uvicorn.run(app, host=args.host, port=args.port, log_level="info")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
