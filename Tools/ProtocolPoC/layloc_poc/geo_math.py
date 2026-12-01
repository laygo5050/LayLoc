"""Geospatial math & compliant Mainland-China polygon GCJ-02 <-> WGS-84 transforms."""

from __future__ import annotations

import math
from typing import Iterable, Tuple


EARTH_RADIUS_M = 6_371_000.0
KRASOVSKY_A = 6_378_245.0
KRASOVSKY_EE = 0.00669342162296594323

MAINLAND_CHINA_POLYGON: list[tuple[float, float]] = [
    (134.85, 48.42), (133.90, 47.60), (133.20, 46.20), (133.15, 45.10),
    (131.25, 44.95), (131.15, 43.30), (130.65, 42.42), (129.80, 42.95),
    (128.05, 41.98), (126.90, 41.40), (125.95, 40.95), (124.42, 40.02),
    (124.32, 39.82), (122.90, 39.20), (121.65, 38.75), (121.10, 38.80),
    (122.80, 37.55), (122.70, 36.85), (120.70, 36.00), (119.80, 34.80),
    (121.20, 33.40), (122.40, 31.80), (122.90, 30.80), (122.50, 29.70),
    (121.80, 28.40), (121.10, 27.20), (120.40, 26.25), (119.85, 25.80),
    (119.82, 25.45), (119.65, 25.25), (119.15, 24.80), (118.26, 24.55),
    (118.18, 24.38), (117.65, 23.60), (117.15, 23.30), (115.80, 22.65),
    (114.65, 22.45), (114.32, 22.48), (113.85, 22.40), (113.70, 22.05),
    (112.90, 21.70), (111.30, 21.30), (110.80, 20.10), (110.65, 19.10),
    (109.90, 18.25), (109.10, 18.15), (108.55, 18.60), (109.00, 19.85),
    (109.50, 20.50), (109.25, 21.35), (108.05, 21.48), (106.75, 22.05),
    (105.80, 22.95), (104.00, 22.50), (102.15, 22.40), (101.60, 21.15),
    (100.10, 21.45), (98.90, 23.10), (97.55, 23.95), (98.75, 26.00),
    (98.60, 27.80), (97.35, 28.20), (95.30, 28.95), (92.00, 27.90),
    (88.90, 27.35), (88.15, 27.85), (85.90, 28.05), (83.90, 29.25),
    (81.05, 30.20), (79.10, 31.50), (78.60, 33.40), (78.10, 35.40),
    (75.50, 36.90), (73.60, 39.45), (75.30, 40.55), (78.15, 41.35),
    (80.15, 42.30), (80.25, 44.30), (82.40, 45.20), (82.80, 46.80),
    (85.55, 47.25), (85.75, 48.35), (87.35, 49.15), (90.90, 47.80),
    (91.05, 45.10), (95.80, 44.30), (96.40, 42.70), (100.80, 42.65),
    (105.00, 41.60), (111.95, 43.70), (115.60, 45.20), (119.65, 46.70),
    (116.70, 47.85), (115.50, 49.85), (119.35, 50.10), (121.45, 53.35),
    (124.20, 53.50), (126.60, 51.70), (127.25, 50.32), (127.55, 50.255),
    (130.30, 48.95), (130.95, 47.75), (132.95, 47.90), (134.25, 48.48),
]

NON_GCJ02_EXCLUSIONS: list[list[tuple[float, float]]] = [
    [
        (113.83, 22.14), (113.83, 22.40), (113.96, 22.475), (114.05, 22.506),
        (114.115, 22.518), (114.170, 22.540), (114.235, 22.540), (114.34, 22.51),
        (114.46, 22.44), (114.46, 22.14),
    ],
    [
        (113.524, 22.105), (113.524, 22.180), (113.528, 22.214),
        (113.562, 22.214), (113.605, 22.185), (113.605, 22.105),
    ],
    [(118.21, 24.37), (118.21, 24.53), (118.50, 24.53), (118.50, 24.37)],
    [(119.85, 25.90), (119.85, 26.45), (120.55, 26.45), (120.55, 25.90)],
]


def _point_in_polygon(lon: float, lat: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    j = len(poly) - 1
    for i, (xi, yi) in enumerate(poly):
        xj, yj = poly[j]
        if ((yi > lat) != (yj > lat)) and (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi):
            inside = not inside
        j = i
    return inside


def is_in_mainland_china(lat: float, lon: float) -> bool:
    if not (math.isfinite(lat) and math.isfinite(lon)):
        return False
    if not (73.4 <= lon <= 135.1 and 18.0 <= lat <= 53.6):
        return False
    if not _point_in_polygon(lon, lat, MAINLAND_CHINA_POLYGON):
        return False
    return not any(_point_in_polygon(lon, lat, ex) for ex in NON_GCJ02_EXCLUSIONS)


def _transform_lat(x: float, y: float) -> float:
    ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * math.sqrt(abs(x))
    ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0
    ret += (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) * 2.0 / 3.0
    ret += (160.0 * math.sin(y / 12.0 * math.pi) + 320.0 * math.sin(y * math.pi / 30.0)) * 2.0 / 3.0
    return ret


def _transform_lon(x: float, y: float) -> float:
    ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * math.sqrt(abs(x))
    ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0
    ret += (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) * 2.0 / 3.0
    ret += (150.0 * math.sin(x / 12.0 * math.pi) + 300.0 * math.sin(x / 30.0 * math.pi)) * 2.0 / 3.0
    return ret


def _delta(lat: float, lon: float) -> tuple[float, float]:
    d_lat = _transform_lat(lon - 105.0, lat - 35.0)
    d_lon = _transform_lon(lon - 105.0, lat - 35.0)
    rad_lat = math.radians(lat)
    magic = 1.0 - KRASOVSKY_EE * (math.sin(rad_lat) ** 2)
    sqrt_magic = math.sqrt(magic)
    d_lat = (d_lat * 180.0) / ((KRASOVSKY_A * (1.0 - KRASOVSKY_EE)) / (magic * sqrt_magic) * math.pi)
    d_lon = (d_lon * 180.0) / (KRASOVSKY_A / sqrt_magic * math.cos(rad_lat) * math.pi)
    return d_lat, d_lon


def wgs84_to_gcj02(lat: float, lon: float) -> tuple[float, float]:
    if not is_in_mainland_china(lat, lon):
        return lat, lon
    d_lat, d_lon = _delta(lat, lon)
    return lat + d_lat, lon + d_lon


def gcj02_to_wgs84(lat: float, lon: float) -> tuple[float, float]:
    if not (73.3 <= lon <= 135.2 and 17.9 <= lat <= 53.7):
        return lat, lon
    w_lat, w_lon = lat, lon
    for _ in range(3):
        d_lat, d_lon = _delta(w_lat, w_lon)
        w_lat = lat - d_lat
        w_lon = lon - d_lon
    if not is_in_mainland_china(w_lat, w_lon):
        return lat, lon
    return w_lat, w_lon


def haversine_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lam = math.radians(lon2 - lon1)
    a = math.sin(d_phi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * (math.sin(d_lam / 2.0) ** 2)
    return 2.0 * EARTH_RADIUS_M * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def bearing_degrees(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_lam = math.radians(lon2 - lon1)
    y = math.sin(d_lam) * math.cos(phi2)
    x = math.cos(phi1) * math.sin(phi2) - math.sin(phi1) * math.cos(phi2) * math.cos(d_lam)
    return (math.degrees(math.atan2(y, x)) + 360.0) % 360.0


def destination_point(lat: float, lon: float, distance_m: float, bearing_deg: float) -> tuple[float, float]:
    ang_dist = distance_m / EARTH_RADIUS_M
    brg = math.radians(bearing_deg)
    phi1 = math.radians(lat)
    lam1 = math.radians(lon)
    phi2 = math.asin(
        math.sin(phi1) * math.cos(ang_dist)
        + math.cos(phi1) * math.sin(ang_dist) * math.cos(brg)
    )
    lam2 = lam1 + math.atan2(
        math.sin(brg) * math.sin(ang_dist) * math.cos(phi1),
        math.cos(ang_dist) - math.sin(phi1) * math.sin(phi2),
    )
    return math.degrees(phi2), ((math.degrees(lam2) + 540.0) % 360.0) - 180.0


def polyline_length_meters(points: Iterable[Tuple[float, float]]) -> float:
    pts = list(points)
    if len(pts) < 2:
        return 0.0
    return sum(haversine_meters(pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1]) for i in range(len(pts) - 1))
