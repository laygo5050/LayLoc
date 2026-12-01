"""NMEA-0183 ($GPGGA / $GPRMC) generator, checksum validator, and EGM96 geoid estimator."""

from __future__ import annotations

import datetime as dt
import math
from dataclasses import dataclass
from typing import Dict


EGM96_COARSE_GRID = [
    [13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6, 13.6],
    [6.0, 15.0, -27.0, -46.0, -10.0, 61.0, 48.0, 17.0, -13.0, -35.0, -26.0, 15.0, 6.0],
    [-10.0, -22.0, -36.0, -26.0, -44.0, 33.0, 36.0, 15.0, -21.0, -37.0, 10.0, 32.0, -10.0],
    [22.0, -6.0, -12.0, 12.0, -8.0, 10.0, 17.0, -13.0, -45.0, -76.0, 55.0, 75.0, 22.0],
    [34.0, -12.0, -10.0, 2.0, 18.0, -4.0, 22.0, 30.0, 23.0, -28.0, -29.0, 27.0, 34.0],
    [-51.0, -56.0, -37.0, -10.0, 19.0, 17.0, 21.0, 26.0, 36.0, 4.0, -23.0, -33.0, -51.0],
    [-29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5, -29.5],
]


@dataclass(frozen=True)
class TargetLocation:
    latitude: float
    longitude: float
    altitude: float = 10.0
    speed_knots: float = 0.0
    course_degrees: float = 0.0


def nmea_checksum(body: str) -> int:
    val = 0
    for b in body.encode("ascii"):
        val ^= b
    return val


def wrap_sentence(body: str) -> str:
    return f"${body}*{nmea_checksum(body):02X}\r\n"


def verify_sentence_checksum(sentence: str) -> bool:
    stripped = sentence.strip()
    if not stripped.startswith("$") or "*" not in stripped:
        return False
    body, _, hex_sum = stripped[1:].partition("*")
    if len(hex_sum) != 2:
        return False
    try:
        expected = int(hex_sum, 16)
    except ValueError:
        return False
    return nmea_checksum(body) == expected


def format_nmea_coord(value: float, is_lat: bool) -> tuple[str, str]:
    if not math.isfinite(value):
        raise ValueError("Non-finite coordinate")
    limit = 90.0 if is_lat else 180.0
    if abs(value) > limit:
        raise ValueError("Coordinate out of bounds")
    hemi = ("N" if value >= 0 else "S") if is_lat else ("E" if value >= 0 else "W")
    av = abs(value)
    deg = int(math.floor(av))
    minutes = (av - deg) * 60.0
    if minutes >= 59.99995:
        deg += 1
        minutes = 0.0
    if is_lat:
        return f"{deg:02d}{minutes:07.4f}", hemi
    return f"{deg:03d}{minutes:07.4f}", hemi


def estimated_geoid_separation(latitude: float, longitude: float) -> float:
    if not (math.isfinite(latitude) and math.isfinite(longitude)):
        return 0.0
    lat = min(90.0, max(-90.0, latitude))
    lon = ((longitude + 180.0) % 360.0) - 180.0
    row_pos = (90.0 - lat) / 30.0
    col_pos = (lon + 180.0) / 30.0
    r0 = min(5, max(0, int(math.floor(row_pos))))
    c0 = min(11, max(0, int(math.floor(col_pos))))
    ty = row_pos - r0
    tx = col_pos - c0
    top = EGM96_COARSE_GRID[r0][c0] * (1.0 - tx) + EGM96_COARSE_GRID[r0][c0 + 1] * tx
    bot = EGM96_COARSE_GRID[r0 + 1][c0] * (1.0 - tx) + EGM96_COARSE_GRID[r0 + 1][c0 + 1] * tx
    return top * (1.0 - ty) + bot * ty


def generate_location_sentences(
    loc: TargetLocation,
    timestamp: dt.datetime | None = None,
    hdop: float = 0.5,
    fix_quality: int = 2,
    satellites: int = 12,
    geoid_separation: float | None = None,
) -> Dict[int, str]:
    ts = (timestamp or dt.datetime.now(dt.timezone.utc)).astimezone(dt.timezone.utc)
    clock = ts.strftime("%H%M%S") + f".{ts.microsecond // 10000:02d}"
    ddmmyy = ts.strftime("%d%m%y")
    lat_str, north = format_nmea_coord(loc.latitude, True)
    lon_str, east = format_nmea_coord(loc.longitude, False)
    geoid = (
        estimated_geoid_separation(loc.latitude, loc.longitude)
        if geoid_separation is None
        else geoid_separation
    )
    alt = max(-500.0, min(50000.0, loc.altitude))
    spd = max(0.0, loc.speed_knots)
    crs = (loc.course_degrees % 360.0 + 360.0) % 360.0
    if crs >= 359.95:
        crs = 0.0
    rmc_status = "V" if fix_quality == 0 else "A"
    rmc_mode = "N" if fix_quality == 0 else ("D" if fix_quality == 2 else "A")

    gga = wrap_sentence(
        f"GPGGA,{clock},{lat_str},{north},{lon_str},{east},{fix_quality},{satellites:02d},{hdop:.1f},{alt:.1f},M,{geoid:.1f},M,,"
    )
    rmc = wrap_sentence(
        f"GPRMC,{clock},{rmc_status},{lat_str},{north},{lon_str},{east},{spd:.1f},{crs:.1f},{ddmmyy},,,{rmc_mode}"
    )
    return {1: gga, 2: rmc}


def generate_void_sentences(timestamp: dt.datetime | None = None) -> Dict[int, str]:
    ts = (timestamp or dt.datetime.now(dt.timezone.utc)).astimezone(dt.timezone.utc)
    clock = ts.strftime("%H%M%S") + f".{ts.microsecond // 10000:02d}"
    ddmmyy = ts.strftime("%d%m%y")
    gga = wrap_sentence(f"GPGGA,{clock},0000.0000,N,00000.0000,E,0,00,99.9,0.0,M,0.0,M,,")
    rmc = wrap_sentence(f"GPRMC,{clock},V,,,,,0.0,0.0,{ddmmyy},,,N")
    return {1: gga, 2: rmc}
