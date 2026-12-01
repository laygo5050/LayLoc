"""Generate labeled UI design previews (Light & Dark) for the 5 LayLoc screens.

Explicitly watermarked: 'DESIGN PREVIEW — Not a Physical Device Screenshot'.
"""

from __future__ import annotations

from pathlib import Path
from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "release" / "ui_previews"


def _font(size: int) -> ImageFont.ImageFont:
    for candidate in [
        "C:/Windows/Fonts/msyh.ttc",
        "C:/Windows/Fonts/segoeui.ttf",
        "C:/Windows/Fonts/arial.ttf",
    ]:
        p = Path(candidate)
        if p.exists():
            try:
                return ImageFont.truetype(str(p), size=size)
            except Exception:
                pass
    return ImageFont.load_default()


def render_preview(filename: str, title: str, active_tab: int, dark: bool, bullets: list[str]) -> None:
    w, h = 420, 860
    bg = (18, 22, 30) if dark else (244, 246, 251)
    card = (30, 36, 48) if dark else (255, 255, 255)
    fg = (240, 244, 250) if dark else (22, 28, 38)
    sub = (158, 170, 190) if dark else (95, 106, 122)
    accent = (40, 140, 255)

    img = Image.new("RGB", (w, h), bg)
    d = ImageDraw.Draw(img)

    # Outer device frame
    d.rounded_rectangle([12, 12, w - 12, h - 12], radius=40, outline=(80, 90, 108), width=3, fill=bg)
    # Honest preview banner
    d.rectangle([24, 34, w - 24, 60], fill=(180, 95, 15))
    d.text((34, 40), "DESIGN PREVIEW - Not a Physical Device Screenshot", fill=(255, 255, 255), font=_font(12))

    # Navigation header
    d.text((28, 76), title, fill=fg, font=_font(24))
    d.rounded_rectangle([w - 154, 78, w - 28, 106], radius=14, fill=(32, 120, 62))
    d.text((w - 140, 84), "Bridge Ready", fill=(255, 255, 255), font=_font(12))

    # Map or primary visual area
    map_bg = (32, 48, 66) if dark else (218, 232, 248)
    d.rounded_rectangle([26, 122, w - 26, 410], radius=20, fill=map_bg, outline=(120, 140, 170), width=1)
    # Grid lines
    for x in range(60, w - 30, 55):
        d.line([(x, 124), (x, 408)], fill=(60, 80, 104) if dark else (196, 214, 234), width=1)
    for y in range(155, 400, 55):
        d.line([(28, y), (w - 28, y)], fill=(60, 80, 104) if dark else (196, 214, 234), width=1)
    # Route & target marker
    d.line([(95, 340), (175, 270), (265, 240), (325, 185)], fill=accent, width=5)
    d.ellipse([313, 173, 337, 197], fill=accent, outline=(255, 255, 255), width=3)
    d.ellipse([88, 333, 104, 349], fill=(46, 204, 113), outline=(255, 255, 255), width=2)

    # Details card
    d.rounded_rectangle([26, 428, w - 26, 748], radius=20, fill=card)
    y_cursor = 446
    for line in bullets:
        d.text((42, y_cursor), line, fill=fg if not line.startswith("  ") else sub, font=_font(14))
        y_cursor += 34

    # Action bar inside card
    d.rounded_rectangle([42, 684, w // 2 - 6, 728], radius=12, fill=accent)
    d.text((74, 697), "Start / Update", fill=(255, 255, 255), font=_font(14))
    d.rounded_rectangle([w // 2 + 6, 684, w - 42, 728], radius=12, fill=(195, 58, 58))
    d.text((w // 2 + 24, 697), "Stop & Restore", fill=(255, 255, 255), font=_font(14))

    # 5-tab bar
    d.rounded_rectangle([22, 764, w - 22, 834], radius=22, fill=card)
    tabs = ["Location", "Routes", "Favorites", "Diag", "Settings"]
    step = (w - 56) // 5
    for idx, name in enumerate(tabs):
        tx = 36 + idx * step
        col = accent if idx == active_tab else sub
        d.ellipse([tx + 18, 776, tx + 34, 792], fill=col)
        d.text((tx + 4, 800), name, fill=col, font=_font(11))

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    img.save(OUT_DIR / filename, format="PNG")


def main() -> None:
    screens = [
        ("01_location_home_light.png", "Location Home", 0, False, [
            "Target: Shanghai (WGS-84 31.23040, 121.47370)",
            "  Altitude: 12.0 m | GCJ-02 Display: ON",
            "Comparison: Real GPS Delta 4.2 km",
            "  CoreLocation: Measured Fix Ready",
            "Controls: Map Tap | Search | 360° Joystick",
            "  Standard / Satellite / Hybrid / OSM WGS-84",
        ]),
        ("01_location_home_dark.png", "Location Home (Dark)", 0, True, [
            "Target: Shanghai (WGS-84 31.23040, 121.47370)",
            "  Altitude: 12.0 m | GCJ-02 Display: ON",
            "Comparison: Real GPS Delta 4.2 km",
            "  CoreLocation: Measured Fix Ready",
            "Controls: Map Tap | Search | 360° Joystick",
            "  Standard / Satellite / Hybrid / OSM WGS-84",
        ]),
        ("02_trajectory_light.png", "Trajectory Simulation", 1, False, [
            "Route: Demo Campus QA Loop (1.24 km)",
            "  Mode: Once / Loop / Round-Trip | 4 Presets",
            "Progress: 42% | ETA: 128s | Laps: 0",
            "  Road Snap (MKDirections) + Freehand Draw",
            "GPX 1.0/1.1 Import & Export Supported",
            "  Deterministic QA Replay: ON",
        ]),
        ("03_favorites_light.png", "Favorites & History", 2, False, [
            "Segments: Favorites | Location | Route History",
            "  Groups: QA-Office, Campus, Test-Loop",
            "Item: Bund QA Pin (31.23970, 121.49980)",
            "  Note: Verified geofence boundary point",
            "Backup: Local JSON Export & Dedupe Restore",
            "  Zero Cloud Upload (iCloud Backup Excluded)",
        ]),
        ("04_diagnostics_dark.png", "Diagnostics Center", 3, True, [
            "App: 1.0.0 (1) | iOS 18.x | Model: iPhone",
            "  Permission: Always (Full Accuracy)",
            "Engine: Developer Host Bridge | Active",
            "  Source: isSimulatedBySoftware=true",
            "Target vs Measured Delta: 0.4 m",
            "  Error Advisor + Auto-Redacted Logs Export",
        ]),
        ("05_settings_light.png", "Settings Center", 4, False, [
            "Pluggable Engine: Developer Host Bridge",
            "  Alternatives: GPX QA / MFi Virtual / MFi HW",
            "Bridge: http://127.0.0.1:18492 (Bearer Auth)",
            "  MFi Keychain Vault: Empty (No Bundled Keys)",
            "Language: zh-Hans / English | Theme: Auto",
            "  License: GNU AGPL-3.0-only (Local-First)",
        ]),
    ]
    for fn, title, tab, dark, bullets in screens:
        render_preview(fn, title, tab, dark, bullets)
    print(f"Generated {len(screens)} UI design previews in {OUT_DIR}")


if __name__ == "__main__":
    main()
