#!/usr/bin/env python3
"""Generate the 256px plugin icon. Requires Pillow (see README)."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SIZE = 1024


def gradient(size, top, bottom):
    img = Image.new("RGB", (1, size))
    px = img.load()
    for y in range(size):
        t = y / max(1, size - 1)
        px[0, y] = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return img.resize((size, size))


def main():
    canvas = gradient(SIZE, (13, 18, 42), (42, 55, 104)).convert("RGBA")
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    g.ellipse((70, 30, 600, 560), fill=(75, 190, 255, 130))
    g.ellipse((430, 300, 1060, 930), fill=(174, 112, 255, 125))
    g.ellipse((80, 640, 530, 1090), fill=(64, 228, 196, 85))
    glow = glow.filter(ImageFilter.GaussianBlur(115))
    canvas = Image.alpha_composite(canvas, glow)

    # Frosted glass capsule
    glass = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(glass)
    box = (76, 354, 948, 670)
    d.rounded_rectangle(box, radius=158, fill=(245, 250, 255, 46), outline=(255, 255, 255, 150), width=9)
    d.rounded_rectangle((98, 372, 926, 484), radius=110, fill=(255, 255, 255, 24))
    # soft shadow under the glass
    shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((104, 392, 920, 708), radius=154, fill=(0, 0, 0, 150))
    shadow = shadow.filter(ImageFilter.GaussianBlur(28))
    canvas = Image.alpha_composite(canvas, shadow)
    canvas = Image.alpha_composite(canvas, glass)

    # Music note badge
    draw = ImageDraw.Draw(canvas)
    cx, cy = 214, 512
    draw.ellipse((cx - 72, cy - 72, cx + 72, cy + 72), fill=(255, 255, 255, 230))
    note = (28, 38, 72, 255)
    draw.ellipse((cx - 34, cy + 10, cx - 2, cy + 42), fill=note)
    draw.ellipse((cx + 12, cy - 2, cx + 44, cy + 30), fill=note)
    draw.rectangle((cx - 6, cy - 42, cx + 4, cy + 24), fill=note)
    draw.rectangle((cx + 38, cy - 54, cx + 48, cy + 12), fill=note)
    draw.polygon([(cx - 6, cy - 42), (cx + 48, cy - 54), (cx + 48, cy - 32), (cx - 6, cy - 20)], fill=note)

    # Single-line lyric typography
    try:
        font = ImageFont.truetype("/System/Library/Fonts/Avenir Next.ttc", 148, index=0)
    except OSError:
        font = ImageFont.load_default()
    text = "Lyrics"
    bbox = draw.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    x = 300 + (610 - tw) / 2
    y = 512 - th / 2 - bbox[1] - 2
    draw.text((x + 2, y + 6), text, font=font, fill=(0, 0, 0, 110))
    draw.text((x, y), text, font=font, fill=(255, 255, 255, 250))

    # Subtle sparkles
    for (sx, sy, r) in [(164, 214, 15), (836, 220, 21), (770, 812, 12), (260, 806, 9)]:
        draw.ellipse((sx - r, sy - r, sx + r, sy + r), fill=(255, 255, 255, 190))

    out = canvas.convert("RGB").resize((256, 256), Image.Resampling.LANCZOS)
    out.save(ROOT / "icon.png", optimize=True)
    # A larger preview is handy in the README.
    preview = ROOT / "docs"
    preview.mkdir(exist_ok=True)
    canvas.convert("RGB").resize((512, 512), Image.Resampling.LANCZOS).save(preview / "icon-512.png", optimize=True)
    print("wrote", ROOT / "icon.png")


if __name__ == "__main__":
    main()
