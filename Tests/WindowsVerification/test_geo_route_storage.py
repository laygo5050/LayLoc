from Tools.ProtocolPoC.layloc_poc.geo_math import (
    bearing_degrees,
    gcj02_to_wgs84,
    haversine_meters,
    is_in_mainland_china,
    polyline_length_meters,
    wgs84_to_gcj02,
)
from Tools.ProtocolPoC.layloc_poc.gpx_and_route import (
    BackupStore,
    JoystickControllerPoC,
    RedactingLogger,
    RouteLoopMode,
    RoutePoint,
    TrajectoryPlayback,
    export_gpx,
    parse_gpx,
)


def test_gcj02_wgs84_mainland_vs_exclusions_and_overseas():
    # Beijing (Mainland China) -> shifted & invertible to < 0.05 meters
    bj_lat, bj_lon = 39.9042, 116.4074
    assert is_in_mainland_china(bj_lat, bj_lon)
    glat, glon = wgs84_to_gcj02(bj_lat, bj_lon)
    assert haversine_meters(bj_lat, bj_lon, glat, glon) > 100.0
    back_lat, back_lon = gcj02_to_wgs84(glat, glon)
    assert haversine_meters(bj_lat, bj_lon, back_lat, back_lon) < 0.05

    # Hong Kong, Macau, Taipei, Tokyo, San Francisco -> strictly zero shift
    for lat, lon in [
        (22.3193, 114.1694),  # Hong Kong
        (22.1987, 113.5439),  # Macau
        (25.0330, 121.5654),  # Taipei
        (35.6762, 139.6503),  # Tokyo
        (37.7749, -122.4194), # San Francisco
    ]:
        assert not is_in_mainland_china(lat, lon)
        assert wgs84_to_gcj02(lat, lon) == (lat, lon)
        assert gcj02_to_wgs84(lat, lon) == (lat, lon)


def test_geodesic_haversine_and_bearing():
    dist = haversine_meters(31.2304, 121.4737, 39.9042, 116.4074)
    assert 1_060_000 < dist < 1_080_000  # Shanghai -> Beijing ~1068 km
    brg = bearing_degrees(0.0, 0.0, 0.0, 1.0)
    assert abs(brg - 90.0) < 0.1
    assert polyline_length_meters([(0.0, 0.0), (0.0, 0.01)]) > 1100.0


def test_gpx_export_and_parse_roundtrip():
    pts = [
        RoutePoint(31.2304, 121.4737, 12.5, "Start"),
        RoutePoint(31.2350, 121.4800, 15.0, "Mid"),
        RoutePoint(31.2400, 121.4850, 18.2, "End"),
    ]
    xml_out = export_gpx("Shanghai Loop", pts)
    parsed = parse_gpx(xml_out)
    assert len(parsed) == 3
    assert parsed[0].name == "Start"
    assert abs(parsed[2].altitude - 18.2) < 0.01


def test_trajectory_once_loop_roundtrip_pause_cancel_and_determinism():
    pts = [RoutePoint(31.2300, 121.4700, 10.0), RoutePoint(31.2300, 121.4800, 20.0)]
    # Once mode
    pb1 = TrajectoryPlayback(pts, speed_mps=100.0, loop_mode=RouteLoopMode.ONCE)
    pb2 = TrajectoryPlayback(pts, speed_mps=100.0, loop_mode=RouteLoopMode.ONCE)
    s1 = pb1.step(2.0)
    s2 = pb2.step(2.0)
    assert s1 == s2  # deterministic
    assert 0.0 < s1.progress_fraction < 1.0
    assert s1.eta_seconds is not None and s1.eta_seconds > 0

    # Pause freezes motion
    pb1.set_paused(True)
    paused_step = pb1.step(5.0)
    assert paused_step.latitude == s1.latitude and paused_step.longitude == s1.longitude
    assert paused_step.speed_mps == 0.0

    # Resume and finish
    pb1.set_paused(False)
    done = pb1.step(20.0)
    assert done.completed and done.progress_fraction == 1.0 and done.lap_count == 1

    # Loop mode increments laps
    pb_loop = TrajectoryPlayback(pts, speed_mps=500.0, loop_mode=RouteLoopMode.LOOP)
    step_loop = pb_loop.step(5.0)
    assert not step_loop.completed and step_loop.lap_count >= 2

    # Round-trip mode reverses back and increments lap after full return
    pb_rt = TrajectoryPlayback(pts, speed_mps=500.0, loop_mode=RouteLoopMode.ROUND_TRIP)
    step_rt = pb_rt.step(5.0)
    assert not step_rt.completed and step_rt.lap_count >= 1

    # Cancel stops playback
    pb_rt.cancel()
    assert pb_rt.step(1.0).completed


def test_joystick_360_kinematics_and_distance():
    joy = JoystickControllerPoC(latitude=31.2304, longitude=121.4737, max_speed_mps=10.0)
    joy.set_vector(magnitude=1.0, heading_degrees=90.0)  # East
    lat1, lon1, dist1 = joy.step(5.0)
    assert abs(dist1 - 50.0) < 0.01
    assert lon1 > 121.4737

    joy.set_paused(True)
    lat2, lon2, dist2 = joy.step(5.0)
    assert (lat2, lon2, dist2) == (lat1, lon1, dist1)

    joy.set_paused(False)
    joy.stop()
    lat3, lon3, dist3 = joy.step(5.0)
    assert (lat3, lon3, dist3) == (lat1, lon1, dist1)


def test_backup_dedupe_and_log_redaction():
    store = BackupStore(
        favorites=[{"id": "f1", "name": "Office", "lat": 31.2, "lon": 121.4}],
        routes=[{"id": "r1", "name": "Track A"}],
    )
    exported = store.export_json()

    store2 = BackupStore(
        favorites=[{"id": "f1", "name": "Office", "lat": 31.2, "lon": 121.4}],
        routes=[],
    )
    added_f, added_r = store2.import_json(exported)
    assert (added_f, added_r) == (0, 1)

    raw_log = "Auth header: Bearer secret_abc123\n-----BEGIN PRIVATE KEY-----\nMIIEvQ==\n-----END PRIVATE KEY-----"
    redacted = RedactingLogger.redact(raw_log)
    assert "secret_abc123" not in redacted
    assert "MIIEvQ==" not in redacted
    assert "[REDACTED_PEM_BLOCK]" in redacted
    assert "[REDACTED_TOKEN]" in redacted
