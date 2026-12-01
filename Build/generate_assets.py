"""Generate crisp 1024x1024 LayLoc AppIcon PNG using Pillow."""

from __future__ import annotations

from pathlib import Path
from PIL import Image, ImageDraw


def generate_app_icon(out_path: Path) -> None:
    size = 1024
    img = Image.new("RGBA", (size, size), (12, 26, 56, 255))
    draw = ImageDraw.Draw(img)

    # Subtle vertical gradient
    for y in range(size):
        t = y / (size - 1)
        r = int(14 * (1 - t) + 10 * t)
        g = int(42 * (1 - t) + 108 * t)
        b = int(98 * (1 - t) + 216 * t)
        draw.line([(0, y), (size, y)], fill=(r, g, b, 255))

    cx, cy = size // 2, size // 2
    # Concentric radar rings
    for radius, alpha in [(360, 45), (260, 70), (165, 110)]:
        ring = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        rdraw = ImageDraw.Draw(ring)
        rdraw.ellipse(
            [cx - radius, cy - radius, cx + radius, cy + radius],
            outline=(255, 255, 255, alpha),
            width=8,
        )
        img = Image.alpha_composite(img, ring)

    # Stylized navigation pointer arrow
    draw = ImageDraw.Draw(img)
    arrow = [
        (cx, cy - 230),
        (cx + 165, cy + 190),
        (cx, cy + 105),
        (cx - 165, cy + 190),
    ]
    draw.polygon(arrow, fill=(255, 255, 255, 245))
    draw.ellipse([cx - 28, cy - 10, cx + 28, cy + 46], fill=(16, 125, 245, 255))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(out_path, format="PNG")


if __name__ == "__main__":
    target = Path(__file__).resolve().parents[1] / "LayLoc" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
    generate_app_icon(target)
    print(f"Generated {target}")
