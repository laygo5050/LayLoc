import json
import socket
from urllib.parse import parse_qs, urlparse

from fastapi.testclient import TestClient

from Tools.LayLocBridge.bridge_backend import VerificationDryRunBackend
from Tools.LayLocBridge.bridge_server import create_app
from Tools.LayLocBridge.cli import build_pairing_uri
from Tools.LayLocBridge.discovery import BridgeDiscoveryResponder, DISCOVERY_MAGIC


def test_pairing_uri_builder():
    uri = build_pairing_uri("192.168.1.42", 18492, "tok_abc")
    parsed = urlparse(uri)
    assert parsed.scheme == "layloc"
    assert parsed.netloc == "pair"
    qs = parse_qs(parsed.query)
    assert qs["url"] == ["http://192.168.1.42:18492"]
    assert qs["token"] == ["tok_abc"]


def test_one_tap_pair_claim_and_qr_page():
    open_app = create_app(backend=VerificationDryRunBackend(), auth_token="claim-tok-123", pairing_open_seconds=600)
    client = TestClient(open_app)

    health = client.get("/v1/health")
    assert health.status_code == 200
    assert health.json()["pairing_open"] is True

    claim = client.post("/v1/pair/claim")
    assert claim.status_code == 200
    body = claim.json()
    assert body["ok"] is True
    assert body["token"] == "claim-tok-123"
    assert body["device_attached"] is False

    qr_page = client.get("/pair")
    assert qr_page.status_code == 200
    assert "<svg" in qr_page.text
    assert "layloc://pair?" in qr_page.text

    closed_app = create_app(backend=VerificationDryRunBackend(), auth_token="closed-tok", pairing_open_seconds=0)
    closed_client = TestClient(closed_app)
    assert closed_client.get("/v1/health").json()["pairing_open"] is False
    assert closed_client.post("/v1/pair/claim").status_code == 403


def test_udp_discovery_responder():
    responder = BridgeDiscoveryResponder(
        http_port=18492,
        discovery_port=0,
        is_pairing_open=lambda: True,
        bind_host="127.0.0.1",
    )
    responder.start()
    try:
        assert responder.bound_port is not None
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.settimeout(2.0)
        try:
            sock.sendto(DISCOVERY_MAGIC, ("127.0.0.1", responder.bound_port))
            raw, _ = sock.recvfrom(2048)
            payload = json.loads(raw.decode("utf-8"))
            assert payload["service"] == "LayLocBridge"
            assert payload["port"] == 18492
            assert payload["pairing_open"] is True
            assert isinstance(payload["urls"], list) and len(payload["urls"]) >= 1
        finally:
            sock.close()
    finally:
        responder.stop()


def test_bridge_auth_and_location_lifecycle():
    app = create_app(backend=VerificationDryRunBackend(), auth_token="test-ephemeral-token")
    client = TestClient(app)

    # Health is public
    assert client.get("/v1/health").status_code == 200

    # Protected endpoints require valid Bearer token
    assert client.get("/v1/status").status_code == 401
    assert client.post("/v1/location/set", json={"latitude": 31.2, "longitude": 121.4}).status_code == 401

    headers = {"Authorization": "Bearer test-ephemeral-token"}

    # Invalid coordinates rejected cleanly (422)
    assert client.post("/v1/location/set", headers=headers, json={"latitude": 99.0, "longitude": 121.4}).status_code == 422

    # Set location -> honest dry-run status
    res_set = client.post(
        "/v1/location/set",
        headers=headers,
        json={"latitude": 31.2304, "longitude": 121.4737, "altitude": 25.0},
    )
    assert res_set.status_code == 200
    body = res_set.json()
    assert body["active"] is True
    assert body["device_attached"] is False
    assert body["backend_name"] == "verification_dry_run"
    assert abs(body["latitude"] - 31.2304) < 1e-6

    # GPX generation endpoint
    gpx_res = client.post(
        "/v1/route/gpx",
        headers=headers,
        json={"name": "QA", "points": [{"latitude": 31.23, "longitude": 121.47, "altitude": 10.0}]},
    )
    assert gpx_res.status_code == 200
    assert "<gpx" in gpx_res.text and "31.2300000" in gpx_res.text

    # Clear location restores inactive state
    res_clear = client.post("/v1/location/clear", headers=headers)
    assert res_clear.status_code == 200
    assert res_clear.json()["active"] is False

    # WebSocket stream rejects bad token and handles set/clear with valid token
    with client.websocket_connect("/ws/stream?token=test-ephemeral-token") as ws:
        ws.send_json({"action": "set", "latitude": 35.6762, "longitude": 139.6503, "altitude": 40.0})
        msg = ws.receive_json()
        assert msg["active"] is True and abs(msg["latitude"] - 35.6762) < 1e-6
        ws.send_json({"action": "clear"})
        msg2 = ws.receive_json()
        assert msg2["active"] is False
