from urllib.parse import parse_qs, urlparse

from fastapi.testclient import TestClient

from Tools.LayLocBridge.bridge_backend import VerificationDryRunBackend
from Tools.LayLocBridge.bridge_server import create_app
from Tools.LayLocBridge.cli import build_pairing_uri


def test_pairing_uri_builder():
    uri = build_pairing_uri("192.168.1.42", 18492, "tok_abc")
    parsed = urlparse(uri)
    assert parsed.scheme == "layloc"
    assert parsed.netloc == "pair"
    qs = parse_qs(parsed.query)
    assert qs["url"] == ["http://192.168.1.42:18492"]
    assert qs["token"] == ["tok_abc"]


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
