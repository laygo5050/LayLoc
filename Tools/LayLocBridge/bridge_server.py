"""Localhost-only authenticated FastAPI + WebSocket bridge for LayLoc Developer Mode."""

from __future__ import annotations

import secrets
from dataclasses import asdict
from typing import Optional

from fastapi import Depends, FastAPI, Header, HTTPException, WebSocket, WebSocketDisconnect, status
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel, Field

from Tools.ProtocolPoC.layloc_poc.gpx_and_route import RoutePoint, export_gpx

from .bridge_backend import BridgeBackendStatus, LocationBridgeBackend, auto_select_backend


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
) -> FastAPI:
    token = auth_token or secrets.token_urlsafe(24)
    active_backend = backend or auto_select_backend()

    app = FastAPI(title="LayLoc Companion Developer Bridge", version="1.0.0")
    app.state.auth_token = token
    app.state.backend = active_backend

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
        return {"ok": True, "service": "LayLocBridge", "version": "1.0.0"}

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
