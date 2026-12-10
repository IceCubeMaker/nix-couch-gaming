"""tile-art: the Steam library art for the Emulator Settings tile, drawn from the theme palette.

Run at build time by modules/games/game-settings-app.nix:
    tile-art.py <palette.json> <Inter.ttc> <outdir>
palette.json is custom.theme.colors (role -> hex without '#'). Writes the five files Steam's grid folder
takes (see bigpicture-steam-shortcuts.lua): portrait.png 600x900, wide.png 920x430, hero.png 1920x620,
logo.png (transparent) and icon.png 256x256.
"""
import json
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SS = 4  # supersampling for the vector-ish shapes


def rgb(hexs, a=255):
    h = hexs.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)


def mix(c1, c2, t):
    return tuple(round(c1[i] + (c2[i] - c1[i]) * t) for i in range(4))


def face(path, style):
    for i in range(40):
        try:
            f = ImageFont.truetype(path, 10, index=i)
        except OSError:
            break
        if f.getname() == ("Inter", style):
            return i
    return 0


class Art:
    def __init__(self, pal, font):
        self.p = {k: rgb(v) for k, v in pal.items()}
        self.font = font
        self.bold = face(font, "ExtraBold")
        self.med = face(font, "Medium")

    def f(self, size, idx):
        return ImageFont.truetype(self.font, size, index=idx)

    # ------------------------------------------------------------ background

    def background(self, w, h, glow=(0.78, 0.22), glow2=(0.15, 0.95)):
        p = self.p
        bg = Image.new("RGBA", (w, h))
        d = ImageDraw.Draw(bg)
        top, bot = p["mantle"], p["crust"]
        for y in range(h):
            d.line([(0, y), (w, y)], fill=mix(top, bot, y / max(1, h - 1)))
        # two soft colour glows: accent up one side, brand down the other
        for (gx, gy), col, r, a in ((glow, p["accent"], 0.75, 120), (glow2, p["brand"], 0.6, 80)):
            layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
            ld = ImageDraw.Draw(layer)
            rad = r * max(w, h)
            cx, cy = gx * w, gy * h
            ld.ellipse([cx - rad / 2, cy - rad / 2, cx + rad / 2, cy + rad / 2], fill=col[:3] + (a,))
            bg = Image.alpha_composite(bg, layer.filter(ImageFilter.GaussianBlur(rad / 4)))
        # faint diagonal hatching, a hint of a settings grid
        lines = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        ld = ImageDraw.Draw(lines)
        step = max(28, w // 24)
        for x in range(-h, w, step):
            ld.line([(x, h), (x + h, 0)], fill=p["text"][:3] + (10,), width=1)
        return Image.alpha_composite(bg, lines)

    # ---------------------------------------------------------------- emblem

    def emblem(self, size, badge=True):
        """A gamepad over three slider bars, on a rounded accent badge."""
        p = self.p
        S = size * SS
        im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        if badge:
            grad = Image.new("RGBA", (S, S))
            gd = ImageDraw.Draw(grad)
            for y in range(S):
                gd.line([(0, y), (S, y)], fill=mix(p["accent"], p["brand"], y / (S - 1)))
            mask = Image.new("L", (S, S), 0)
            ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=S * 0.24, fill=255)
            im.paste(grad, (0, 0), mask)
            # gloss on the top half
            gl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
            ImageDraw.Draw(gl).rounded_rectangle([S * 0.04, S * 0.03, S * 0.96, S * 0.5], radius=S * 0.2,
                                                 fill=(255, 255, 255, 34))
            im = Image.alpha_composite(im, Image.composite(gl, Image.new("RGBA", (S, S), (0, 0, 0, 0)), mask))
        ink = p["crust"] if badge else p["text"]
        hole = p["accent"] if badge else p["crust"]
        d = ImageDraw.Draw(im)

        # gamepad body: a wide rounded bar with two grips
        bx0, bx1, by0, by1 = S * 0.17, S * 0.83, S * 0.22, S * 0.5
        d.rounded_rectangle([bx0, by0, bx1, by1], radius=S * 0.13, fill=ink)
        for cx in (S * 0.29, S * 0.71):
            d.ellipse([cx - S * 0.12, S * 0.3, cx + S * 0.12, S * 0.6], fill=ink)
        # d-pad
        cx, cy, a, t = S * 0.31, S * 0.39, S * 0.075, S * 0.028
        d.rounded_rectangle([cx - a, cy - t, cx + a, cy + t], radius=t * 0.5, fill=hole)
        d.rounded_rectangle([cx - t, cy - a, cx + t, cy + a], radius=t * 0.5, fill=hole)
        # face buttons
        bxc, byc, r, o = S * 0.69, S * 0.39, S * 0.026, S * 0.058
        for dx, dy in ((0, -o), (o, 0), (0, o), (-o, 0)):
            d.ellipse([bxc + dx - r, byc + dy - r, bxc + dx + r, byc + dy + r], fill=hole)

        # three sliders underneath, knobs at different stops
        for i, stop in enumerate((0.7, 0.35, 0.55)):
            y = S * (0.67 + i * 0.085)
            x0, x1 = S * 0.22, S * 0.78
            d.rounded_rectangle([x0, y - S * 0.012, x1, y + S * 0.012], radius=S * 0.012, fill=ink[:3] + (150,))
            kx = x0 + (x1 - x0) * stop
            d.ellipse([kx - S * 0.03, y - S * 0.03, kx + S * 0.03, y + S * 0.03], fill=ink)
        return im.resize((size, size), Image.LANCZOS)

    def shadowed(self, base, item, x, y, blur=18, alpha=110):
        sh = Image.new("RGBA", base.size, (0, 0, 0, 0))
        a = item.split()[3].point(lambda v: v * alpha // 255)
        sh.paste((0, 0, 0, 255), (x, y + blur // 2), a)
        base = Image.alpha_composite(base, sh.filter(ImageFilter.GaussianBlur(blur)))
        base.alpha_composite(item, (x, y))
        return base

    def text(self, im, xy, s, size, idx, fill, anchor="la", glow=None):
        d = ImageDraw.Draw(im)
        f = self.f(size, idx)
        if glow:
            g = Image.new("RGBA", im.size, (0, 0, 0, 0))
            ImageDraw.Draw(g).text(xy, s, font=f, fill=glow, anchor=anchor)
            im.alpha_composite(g.filter(ImageFilter.GaussianBlur(size / 6)))
            d = ImageDraw.Draw(im)
        d.text(xy, s, font=f, fill=fill, anchor=anchor)

    # ---------------------------------------------------------------- slots

    def portrait(self):
        w, h = 600, 900
        im = self.background(w, h, glow=(0.8, 0.18), glow2=(0.1, 0.9))
        em = self.emblem(300)
        im = self.shadowed(im, em, (w - 300) // 2, 170, blur=30, alpha=140)
        glow = self.p["accent"][:3] + (90,)
        self.text(im, (w // 2, 600), "Emulator", 92, self.bold, self.p["text"], "ms", glow)
        self.text(im, (w // 2, 700), "Settings", 92, self.bold, self.p["text"], "ms", glow)
        self.text(im, (w // 2, 800), "GRAPHICS  ·  PERFORMANCE  ·  MODS", 24, self.med, self.p["textDim"], "ms")
        return im

    def wide(self):
        w, h = 920, 430
        im = self.background(w, h, glow=(0.85, 0.2), glow2=(0.05, 1.0))
        em = self.emblem(250)
        im = self.shadowed(im, em, 70, (h - 250) // 2, blur=26, alpha=140)
        glow = self.p["accent"][:3] + (90,)
        self.text(im, (370, 205), "Emulator", 84, self.bold, self.p["text"], "ls", glow)
        self.text(im, (370, 295), "Settings", 84, self.bold, self.p["text"], "ls", glow)
        self.text(im, (372, 345), "GRAPHICS  ·  PERFORMANCE  ·  MODS", 21, self.med, self.p["textDim"], "ls")
        return im

    def hero(self):
        w, h = 1920, 620
        im = self.background(w, h, glow=(0.75, 0.3), glow2=(0.2, 1.1))
        # large, tilted, faded emblem off to the right; Steam draws the logo on the left
        em = self.emblem(520).rotate(-12, resample=Image.BICUBIC, expand=True)
        a = em.split()[3].point(lambda v: v * 200 // 255)
        em.putalpha(a)
        return self.shadowed(im, em, w - em.width - 160, (h - em.height) // 2, blur=40, alpha=160)

    def logo(self):
        w, h = 1280, 360
        im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        em = self.emblem(260)
        im = self.shadowed(im, em, 20, 40, blur=20, alpha=150)
        glow = (0, 0, 0, 170)
        self.text(im, (320, 215), "Emulator Settings", 100, self.bold, self.p["text"], "ls", glow)
        self.text(im, (326, 280), "GRAPHICS  ·  PERFORMANCE  ·  MODS", 34, self.med, self.p["textDim"], "ls", glow)
        return im

    def icon(self):
        return self.emblem(256)


def main():
    pal_path, font, out = sys.argv[1:4]
    with open(pal_path) as fh:
        pal = json.load(fh)
    art = Art(pal, font)
    os.makedirs(out, exist_ok=True)
    for name in ("portrait", "wide", "hero", "logo", "icon"):
        getattr(art, name)().save(os.path.join(out, name + ".png"), optimize=True)


if __name__ == "__main__":
    main()
