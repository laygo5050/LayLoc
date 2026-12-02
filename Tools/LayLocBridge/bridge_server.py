"""Localhost-only authenticated FastAPI + WebSocket bridge for LayLoc Developer Mode."""

from __future__ import annotations

import html
import io
import secrets
import socket
import time
from dataclasses import asdict
from typing import Optional
from urllib.parse import urlencode

import qrcode
import qrcode.image.svg
from fastapi import Depends, FastAPI, Header, HTTPException, Query, WebSocket, WebSocketDisconnect, status
from fastapi.responses import HTMLResponse, PlainTextResponse
from pydantic import BaseModel, Field

from Tools.ProtocolPoC.layloc_poc.gpx_and_route import RoutePoint, export_gpx

from .bridge_backend import BridgeBackendStatus, LocationBridgeBackend, auto_select_backend
from .discovery import collect_lan_ipv4_addresses


class LocationRequest(BaseModel):
    latitude: float = Field(..., ge=-90.0, le=90.0)
    longitude: float = Field(..., ge=-180.0, le=180.0)
    altitude: float = Field(default=10.0, ge=-500.0, le=50000.0)


class GPXExportRequest(BaseModel):
    name: str = Field(default="LayLocRoute", min_length=1, max_length=120)
    points: list[LocationRequest] = Field(..., min_length=1)


def create_app(
    backend: Optional[LocationBridgeBackend] = None,
    auth_token: Optional[str] = None,
    pairing_open_seconds: int = 600,
    advertised_port: int = 18492,
) -> FastAPI:
    token = auth_token or secrets.token_urlsafe(24)
    active_backend = backend or auto_select_backend()
    pairing_deadline = (time.monotonic() + pairing_open_seconds) if pairing_open_seconds > 0 else 0.0

    def is_pairing_open() -> bool:
        return pairing_open_seconds > 0 and time.monotonic() <= pairing_deadline

    app = FastAPI(title="LayLoc Companion Developer Bridge", version="1.0.0")
    app.state.auth_token = token
    app.state.backend = active_backend
    app.state.is_pairing_open = is_pairing_open

    def require_bearer(authorization: Optional[str] = Header(default=None)) -> None:
        if not authorization or not authorization.startswith("Bearer "):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Missing Bearer token",
            )
        provided = authorization.removeprefix("Bearer ").strip()
        if not secrets.compare_digest(provided, token):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid Bearer token",
            )

    @app.get("/v1/health")
    def health() -> dict:
        return {
            "ok": True,
            "service": "LayLocBridge",
            "version": "1.0.0",
            "host_name": socket.gethostname(),
            "pairing_open": is_pairing_open(),
        }

    @app.post("/v1/pair/claim")
    def claim_pairing() -> dict:
        if not is_pairing_open():
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Pairing window is closed; restart LayLocBridge or scan QR.",
            )
        st: BridgeBackendStatus = active_backend.probe()
        return {
            "ok": True,
            "token": token,
            "host_name": socket.gethostname(),
            "device_attached": st.device_attached,
            "backend_name": st.backend_name,
            "detail": st.detail,
        }

    @app.get("/pair", response_class=HTMLResponse)
    def pairing_page(ip: Optional[str] = Query(default=None)) -> str:
        ips = collect_lan_ipv4_addresses() or ["127.0.0.1"]
        selected_ip = ip if (ip and ip in ips) else ips[0]
        base_url = f"http://{selected_ip}:{advertised_port}"
        pair_uri = "layloc://pair?" + urlencode({"url": base_url, "token": token})

        qr = qrcode.QRCode(border=2, box_size=10)
        qr.add_data(pair_uri)
        qr.make(fit=True)
        svg_buf = io.BytesIO()
        qr.make_image(image_factory=qrcode.image.svg.SvgPathImage).save(svg_buf)
        svg_markup = svg_buf.getvalue().decode("utf-8")

        st: BridgeBackendStatus = active_backend.probe()
        ip_links = " ".join(
            f'<a class="chip {"active" if cand == selected_ip else ""}" href="/pair?{urlencode({"ip": cand})}">{html.escape(cand)}</a>'
            for cand in ips
        )
        escaped_uri = html.escape(pair_uri, quote=True)
        escaped_base = html.escape(base_url)
        escaped_detail = html.escape(st.detail)
        attached_badge = (
            '<span class="badge ok">iOS 设备已就绪</span>'
            if st.device_attached
            else '<span class="badge warn">暂未检测到 USB / tunneld 设备（不影响先配对）</span>'
        )

        return f"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>LayLoc 一键配对</title>
  <style>
    body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #0f172a; color: #e2e8f0; margin: 0; padding: 24px; display: flex; justify-content: center; }}
    .card {{ max-width: 560px; width: 100%; background: #1e293b; border-radius: 16px; padding: 24px; box-shadow: 0 20px 40px rgba(0,0,0,0.35); }}
    h1 {{ margin: 0 0 8px; font-size: 22px; }}
    .sub {{ color: #94a3b8; font-size: 14px; margin-bottom: 16px; }}
    .qr {{ background: #ffffff; border-radius: 12px; padding: 16px; display: flex; justify-content: center; margin: 16px 0; }}
    .qr svg {{ width: 240px; height: 240px; }}
    .chips {{ display: flex; flex-wrap: wrap; gap: 8px; margin: 12px 0; }}
    .chip {{ text-decoration: none; padding: 6px 12px; border-radius: 999px; background: #334155; color: #e2e8f0; font-size: 13px; }}
    .chip.active {{ background: #2563eb; color: #ffffff; font-weight: 600; }}
    .badge {{ display: inline-block; padding: 4px 10px; border-radius: 999px; font-size: 12px; margin-bottom: 12px; }}
    .badge.ok {{ background: rgba(34,197,94,0.18); color: #4ade80; }}
    .badge.warn {{ background: rgba(245,158,11,0.18); color: #fbbf24; }}
    .uri-box {{ background: #0f172a; border-radius: 8px; padding: 10px 12px; font-family: monospace; font-size: 12px; word-break: break-all; color: #93c5fd; margin-top: 12px; }}
    button {{ margin-top: 10px; background: #2563eb; color: white; border: none; border-radius: 8px; padding: 10px 16px; cursor: pointer; font-size: 14px; }}
  </style>
</head>
<body>
  <div class="card">
    <h1>LayLoc 电脑桥接配对</h1>
    <div class="sub">主机: {html.escape(socket.gethostname())} · 当前地址: <code>{escaped_base}</code></div>
    {attached_badge}
    <div class="qr">{svg_markup}</div>
    <div class="sub">打开手机 <strong>LayLoc → 配对电脑 → 扫一扫配对</strong>（或点“自动发现”列表中的电脑一键连接）。若扫描无反应，可点击下方切换实际 Wi-Fi 网卡 IP：</div>
    <div class="chips">{ip_links}</div>
    <div class="uri-box" id="pairUri">{escaped_uri}</div>
    <button onclick="navigator.clipboard.writeText(document.getElementById('pairUri').textContent)">复制配对链接</button>
    <div class="sub" style="margin-top:12px;">后端状态: {html.escape(st.backend_name)} — {escaped_detail}</div>
  </div>
</body>
</html>"""

    @app.get("/v1/status", dependencies=[Depends(require_bearer)])
    def get_status() -> dict:
        st: BridgeBackendStatus = active_backend.probe()
        return asdict(st)

    @app.post("/v1/location/set", dependencies=[Depends(require_bearer)])
    def set_location(req: LocationRequest) -> dict:
        try:
            st = active_backend.set_location(req.latitude, req.longitude, req.altitude)
            return asdict(st)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=str(exc)) from exc

    @app.post("/v1/location/clear", dependencies=[Depends(require_bearer)])
    def clear_location() -> dict:
        try:
            st = active_backend.clear_location()
            return asdict(st)
        except Exception as exc:
            raise HTTPException(status_code=502, detail=str(exc)) from exc

    @app.post("/v1/route/gpx", dependencies=[Depends(require_bearer)], response_class=PlainTextResponse)
    def build_gpx(req: GPXExportRequest) -> str:
        pts = [RoutePoint(p.latitude, p.longitude, p.altitude) for p in req.points]
        return export_gpx(req.name, pts)

    @app.websocket("/ws/stream")
    async def stream_location(websocket: WebSocket) -> None:
        auth_header = websocket.headers.get("authorization", "")
        query_token = websocket.query_params.get("token", "")
        candidate = auth_header.removeprefix("Bearer ").strip() if auth_header.startswith("Bearer ") else query_token
        if not candidate or not secrets.compare_digest(candidate, token):
            await websocket.close(code=4401)
            return

        await websocket.accept()
        try:
            while True:
                data = await websocket.receive_json()
                action = data.get("action", "set")
                if action == "clear":
                    st = active_backend.clear_location()
                else:
                    req = LocationRequest(
                        latitude=float(data["latitude"]),
                        longitude=float(data["longitude"]),
                        altitude=float(data.get("altitude", 10.0)),
                    )
                    st = active_backend.set_location(req.latitude, req.longitude, req.altitude)
                await websocket.send_json(asdict(st))
        except WebSocketDisconnect:
            return

    return app
