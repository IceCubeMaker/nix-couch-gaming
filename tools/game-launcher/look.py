"""look - the pictures the launcher makes for itself: the backdrop and the title typography.

Everything here is Pillow only and works on plain RGB(A) images; kgfx puts them on screen.
"""
import functools
import os
import subprocess

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

FALLBACK_FONTS = ("/run/current-system/sw/share/X11/fonts/DejaVuSans-Bold.ttf",)


@functools.lru_cache(maxsize=1)
def font_path():
    """A proper sans: $GAMELAUNCHER_FONT, else what fontconfig calls Inter, else any sans."""
    cand = [os.environ.get("GAMELAUNCHER_FONT", "")]
    for pat in ("Inter Variable", "Inter", "sans"):
        try:
            cand.append(subprocess.run(["fc-match", "-f", "%{file}", pat], capture_output=True, text=True,
                                       timeout=3).stdout.strip())
        except (OSError, subprocess.SubprocessError):
            pass
    cand += FALLBACK_FONTS
    return next((c for c in cand if c and os.path.exists(c)), None)


@functools.lru_cache(maxsize=32)
def font(size, weight="Bold"):
    path = font_path()
    if not path:
        return ImageFont.load_default()
    f = ImageFont.truetype(path, int(size))
    try:
        f.set_variation_by_name(weight)
    except (OSError, ValueError, AttributeError):
        pass
    return f


def title(text, W, H, color=(255, 255, 255)):
    """`text` as large left-aligned type on a transparent W x H canvas, with a soft shadow so it holds up on
    any artwork. The size is as big as fits the height, shrunk until the width fits too."""
    size = int(H * 0.78)
    f = font(size, "ExtraBold")
    while size > 12 and f.getlength(text) > W - 8:
        size -= 2
        f = font(size, "ExtraBold")
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(shadow)
    pos = (4, (H - size) // 2 - int(size * 0.08))
    d.text((pos[0] + 2, pos[1] + 4), text, font=f, fill=(0, 0, 0, 200))
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(2, size // 14)))
    out = shadow
    ImageDraw.Draw(out).text(pos, text, font=f, fill=color + (255,))
    return out


@functools.lru_cache(maxsize=8)
def _masks(BW, BH):
    """Darkening masks: strong on the left (where the title sits) and at the bottom (the shelf)."""
    left = Image.new("L", (BW, BH))
    d = ImageDraw.Draw(left)
    for x in range(BW):
        t = x / max(BW - 1, 1)
        d.line((x, 0, x, BH), fill=int(255 * (0.82 - 0.50 * min(t / 0.75, 1.0))))
    bottom = Image.new("L", (BW, BH))
    d = ImageDraw.Draw(bottom)
    for y in range(BH):
        t = y / max(BH - 1, 1)
        d.line((0, y, BW, y), fill=int(255 * max(0.0, (t - 0.42) / 0.58) ** 1.3 * 0.92))
    return ImageChops.lighter(left, bottom)


def backdrop(path, BW, BH, tint=None):
    """The screen-filling picture behind everything: `path` cropped to the screen's shape, softened, darkened
    where text goes. Without a picture (or a readable one) a calm gradient in `tint`."""
    base = None
    if path:
        try:
            img = Image.open(path).convert("RGB")
            w, h = img.size
            s = max(BW / w, BH / h)
            img = img.resize((max(round(w * s), BW), max(round(h * s), BH)), Image.LANCZOS)
            x, y = (img.width - BW) // 2, (img.height - BH) // 2
            # cover art is portrait: blow it up softly instead of showing it crisp and cropped
            base = img.crop((x, y, x + BW, y + BH)).filter(ImageFilter.GaussianBlur(3 if w > h else 14))
        except OSError:
            base = None
    if base is None:
        t = tint or (60, 56, 90)
        base = Image.new("RGB", (BW, BH), t)
        base = Image.blend(base, Image.new("RGB", (BW, BH), (10, 10, 16)), 0.5)
    if tint:
        base = Image.blend(base, Image.new("RGB", (BW, BH), tint), 0.12)
    return Image.composite(Image.new("RGB", (BW, BH), (8, 8, 14)), base, _masks(BW, BH))


def blend(a, b, t):
    return Image.blend(a, b, max(0.0, min(1.0, t)))


def tile_art(name, short, color, W, H):
    """Stand-in cover for a game without artwork: its colour as a soft gradient, big initials, the platform."""
    import re
    top = tuple(min(255, int(c * 1.25)) for c in color)
    img = Image.new("RGBA", (W, H), color + (255,))
    d = ImageDraw.Draw(img)
    for y in range(H):
        t = y / max(H - 1, 1)
        d.line((0, y, W, y), fill=tuple(int(top[k] + (color[k] * 0.55 - top[k]) * t) for k in range(3)) + (255,))
    ini = "".join(w[0] for w in re.findall(r"[A-Za-z0-9]+", name)[:3]).upper() or "?"
    f = font(H * 0.26, "ExtraBold")
    d.text((W / 2, H * 0.46), ini, font=f, fill=(255, 255, 255, 235), anchor="mm")
    f2 = font(H * 0.07, "Bold")
    d.text((W / 2, H * 0.9), short.upper(), font=f2, fill=(255, 255, 255, 170), anchor="mm")
    return round_corners(img, round(min(W, H) * 0.06))


def round_corners(img, radius):
    """Soft rounded corners: the existing alpha is multiplied by an anti-aliased rounded-rectangle mask."""
    W, H = img.size
    k = 4
    mask = Image.new("L", (W * k, H * k), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, W * k - 1, H * k - 1), radius=radius * k, fill=255)
    mask = mask.resize((W, H), Image.LANCZOS)
    out = img.convert("RGBA")
    out.putalpha(ImageChops.multiply(out.getchannel("A"), mask))
    return out
