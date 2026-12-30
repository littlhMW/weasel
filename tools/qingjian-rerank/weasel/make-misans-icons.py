"""Render the 中/英/拼 taskbar icons from an official MiSans ExtraLight TTF.

MiSans is licensed under the MiSans Font Intellectual Property License
Agreement. Do not commit the TTF here; point this script at a font extracted
from https://hyperos.mi.com/font-download/MiSans.zip. The generated icons are
works drawn with the font. Keep MiSans-LICENSE.txt and the attribution in the
adjacent README when redistributing them.
"""

from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


SIZES = (16, 20, 24, 32, 40, 48)
GLYPHS = {"zhong": "中", "ying": "英", "pin": "拼"}
VARIANTS = {"light": (0, 0, 0), "dark": (255, 255, 255)}


def render_glyph(font_path: Path, character: str, color: tuple[int, int, int], size: int) -> Image.Image:
    font = ImageFont.truetype(str(font_path), size)
    scratch = Image.new("L", (size * 2, size * 2), 0)
    draw = ImageDraw.Draw(scratch)
    bounds = draw.textbbox((0, 0), character, font=font)
    width = bounds[2] - bounds[0]
    height = bounds[3] - bounds[1]
    x = round((size - width) / 2) - bounds[0]
    y = round((size - height) / 2) - bounds[1]
    draw.text((x, y), character, font=font, fill=255)
    ink_bounds = scratch.getbbox()
    if ink_bounds is None:
        raise RuntimeError(f"MiSans did not render {character!r}")
    alpha = scratch.crop(ink_bounds)
    icon = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ink = Image.new("RGBA", alpha.size, color + (0,))
    ink.putalpha(alpha)
    icon.alpha_composite(ink, ((size - alpha.width) // 2, (size - alpha.height) // 2))
    return icon


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--font", required=True, type=Path, help="official MiSans-ExtraLight.ttf")
    parser.add_argument("--style", default="ExtraLight", choices=("ExtraLight", "Light"))
    parser.add_argument("--out", type=Path, default=Path(__file__).parent / "Icons")
    args = parser.parse_args()

    font_name = ImageFont.truetype(str(args.font), 16).getname()
    if font_name != ("MiSans", args.style):
        raise SystemExit(f"expected MiSans {args.style}, got {font_name!r}")
    args.out.mkdir(parents=True, exist_ok=True)
    for name, character in GLYPHS.items():
        for variant, color in VARIANTS.items():
            frames = [render_glyph(args.font, character, color, size) for size in SIZES]
            destination = args.out / f"misans-{name}-{variant}.ico"
            frames[-1].save(
                destination,
                format="ICO",
                sizes=[(size, size) for size in SIZES],
                append_images=frames[:-1],
            )
            print(destination.name, destination.stat().st_size)


if __name__ == "__main__":
    main()
