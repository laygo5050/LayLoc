"""GPX 1.0/1.1 codec, trajectory playback, 360° joystick kinematics, backup store, and log redaction."""

from __future__ import annotations

import json
import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from enum import Enum
from typing import List, Optional

from .geo_math import bearing_degrees, destination_point, haversine_meters


@dataclass(frozen=True)
class RoutePoint:
    latitude: float
    longitude: float
    altitude: float = 10.0
    name: Optional[str] = None


class RouteLoopMode(str, Enum):
    ONCE = "once"
    LOOP = "loop"
    ROUND_TRIP = "roundTrip"


def parse_gpx(xml_text: str) -> list[RoutePoint]:
    root = ET.fromstring(xml_text)
    points: list[RoutePoint] = []

    def strip_ns(tag: str) -> str:
        return tag.split("}", 1)[-1]

    def read_point(elem: ET.Element) -> Optional[RoutePoint]:
        lat_raw = elem.attrib.get("lat")
        lon_raw = elem.attrib.get("lon")
        if lat_raw is None or lon_raw is None:
            return None
        lat, lon = float(lat_raw), float(lon_raw)
        if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
            raise ValueError("GPX coordinate out of range")
        alt = 10.0
        name = None
        for child in elem:
            cname = strip_ns(child.tag)
            if cname == "ele" and child.text:
                alt = float(child.text.strip())
            elif cname == "name" and child.text:
                name = child.text.strip()
        return RoutePoint(latitude=lat, longitude=lon, altitude=alt, name=name)

    for tag_name in ("trkpt", "rtept", "wpt"):
        for elem in root.iter():
            if strip_ns(elem.tag) == tag_name:
                pt = read_point(elem)
                if pt is not None:
                    points.append(pt)
        if points:
            break
    if not points:
        raise ValueError("No valid GPX points found")
    return points


def export_gpx(name: str, points: list[RoutePoint]) -> str:
    if not points:
        raise ValueError("Cannot export empty route")
    gpx = ET.Element("gpx", version="1.1", creator="LayLoc", xmlns="http://www.topografix.com/GPX/1/1")
    trk = ET.SubElement(gpx, "trk")
    ET.SubElement(trk, "name").text = name
    seg = ET.SubElement(trk, "trkseg")
    for pt in points:
        tp = ET.SubElement(seg, "trkpt", lat=f"{pt.latitude:.7f}", lon=f"{pt.longitude:.7f}")
        ET.SubElement(tp, "ele").text = f"{pt.altitude:.1f}"
        if pt.name:
            ET.SubElement(tp, "name").text = pt.name
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(gpx, encoding="unicode")


@dataclass
class TrajectoryStep:
    latitude: float
    longitude: float
    altitude: float
    course_degrees: float
    speed_mps: float
    progress_fraction: float
    eta_seconds: Optional[float]
    lap_count: int
    completed: bool


class TrajectoryPlayback:
    """Deterministic polyline playback supporting once, loop, roundTrip, pause/resume, and cancel."""

    def __init__(
        self,
        points: list[RoutePoint],
        speed_mps: float = 3.0,
        loop_mode: RouteLoopMode = RouteLoopMode.ONCE,
    ) -> None:
        if len(points) < 2:
            raise ValueError("Trajectory requires at least 2 points")
        self._forward = list(points)
        self._speed_mps = max(0.1, speed_mps)
        self._loop_mode = loop_mode
        self._paused = False
        self._cancelled = False
        self._completed = False
        self._reverse_leg = False
        self._lap_count = 0
        self._distance_along_leg = 0.0
        self._active_points = list(self._forward)
        self._recompute_leg()

    def _recompute_leg(self) -> None:
        self._seg_lengths: list[float] = []
        total = 0.0
        for i in range(len(self._active_points) - 1):
            a, b = self._active_points[i], self._active_points[i + 1]
            d = haversine_meters(a.latitude, a.longitude, b.latitude, b.longitude)
            self._seg_lengths.append(d)
            total += d
        self._total_leg_m = max(total, 0.001)

    def set_speed(self, speed_mps: float) -> None:
        self._speed_mps = max(0.1, speed_mps)

    def set_paused(self, paused: bool) -> None:
        self._paused = paused

    def cancel(self) -> None:
        self._cancelled = True

    def step(self, dt_seconds: float) -> TrajectoryStep:
        if self._cancelled:
            self._completed = True
        elif not self._paused and not self._completed and dt_seconds > 0:
            self._distance_along_leg += self._speed_mps * dt_seconds
            while self._distance_along_leg >= self._total_leg_m:
                if self._loop_mode == RouteLoopMode.ONCE:
                    self._distance_along_leg = self._total_leg_m
                    self._completed = True
                    self._lap_count = 1
                    break
                if self._loop_mode == RouteLoopMode.LOOP:
                    self._distance_along_leg -= self._total_leg_m
                    self._lap_count += 1
                else:
                    self._distance_along_leg -= self._total_leg_m
                    self._reverse_leg = not self._reverse_leg
                    self._active_points = list(reversed(self._forward)) if self._reverse_leg else list(self._forward)
                    self._recompute_leg()
                    if not self._reverse_leg:
                        self._lap_count += 1

        # Sample position along active leg
        rem = min(self._distance_along_leg, self._total_leg_m)
        idx = 0
        while idx < len(self._seg_lengths) - 1 and rem > self._seg_lengths[idx]:
            rem -= self._seg_lengths[idx]
            idx += 1
        a, b = self._active_points[idx], self._active_points[idx + 1]
        seg_len = max(self._seg_lengths[idx], 1e-6)
        t = min(1.0, max(0.0, rem / seg_len))
        lat = a.latitude + (b.latitude - a.latitude) * t
        lon = a.longitude + (b.longitude - a.longitude) * t
        alt = a.altitude + (b.altitude - a.altitude) * t
        course = bearing_degrees(a.latitude, a.longitude, b.latitude, b.longitude)
        frac = min(1.0, max(0.0, self._distance_along_leg / self._total_leg_m))
        eta = None
        if self._loop_mode == RouteLoopMode.ONCE:
            eta = max(0.0, (self._total_leg_m - self._distance_along_leg) / self._speed_mps)
        return TrajectoryStep(
            latitude=lat,
            longitude=lon,
            altitude=alt,
            course_degrees=course,
            speed_mps=0.0 if (self._paused or self._completed) else self._speed_mps,
            progress_fraction=frac,
            eta_seconds=eta,
            lap_count=self._lap_count,
            completed=self._completed,
        )


@dataclass
class JoystickControllerPoC:
    latitude: float
    longitude: float
    altitude: float = 10.0
    max_speed_mps: float = 5.0
    magnitude: float = 0.0
    heading_degrees: float = 0.0
    paused: bool = False
    stopped: bool = False
    total_distance_m: float = 0.0

    def set_vector(self, magnitude: float, heading_degrees: float) -> None:
        self.magnitude = min(1.0, max(0.0, magnitude))
        self.heading_degrees = (heading_degrees % 360.0 + 360.0) % 360.0
        self.stopped = False

    def set_paused(self, paused: bool) -> None:
        self.paused = paused

    def stop(self) -> None:
        self.magnitude = 0.0
        self.stopped = True

    def step(self, dt_seconds: float) -> tuple[float, float, float]:
        if self.paused or self.stopped or self.magnitude <= 0.0 or dt_seconds <= 0.0:
            return self.latitude, self.longitude, self.total_distance_m
        dist = self.max_speed_mps * self.magnitude * dt_seconds
        self.latitude, self.longitude = destination_point(
            self.latitude, self.longitude, dist, self.heading_degrees
        )
        self.total_distance_m += dist
        return self.latitude, self.longitude, self.total_distance_m


@dataclass
class BackupStore:
    favorites: list[dict] = field(default_factory=list)
    routes: list[dict] = field(default_factory=list)

    def export_json(self) -> str:
        return json.dumps(
            {"version": 1, "favorites": self.favorites, "routes": self.routes},
            ensure_ascii=False,
            indent=2,
        )

    def import_json(self, raw_json: str) -> tuple[int, int]:
        payload = json.loads(raw_json)
        seen_fav = {f["id"] for f in self.favorites}
        seen_rt = {r["id"] for r in self.routes}
        added_fav = 0
        added_rt = 0
        for f in payload.get("favorites", []):
            if f["id"] not in seen_fav:
                self.favorites.append(f)
                seen_fav.add(f["id"])
                added_fav += 1
        for r in payload.get("routes", []):
            if r["id"] not in seen_rt:
                self.routes.append(r)
                seen_rt.add(r["id"])
                added_rt += 1
        return added_fav, added_rt


class RedactingLogger:
    _PEM_RE = re.compile(r"-----BEGIN [A-Z0-9 ]+-----.*?-----END [A-Z0-9 ]+-----", re.DOTALL)
    _TOKEN_RE = re.compile(r"(Bearer\s+)[A-Za-z0-9._\-]+", re.IGNORECASE)

    @classmethod
    def redact(cls, text: str) -> str:
        out = cls._PEM_RE.sub("[REDACTED_PEM_BLOCK]", text)
        out = cls._TOKEN_RE.sub(r"\1[REDACTED_TOKEN]", out)
        return out
