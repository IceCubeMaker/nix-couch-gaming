#!/usr/bin/env python3
"""ds-screens: where a DS/3DS game's two screens go.

Each game has a role, the job of its bottom screen, and a guest-saves mode,
from the declarative table assets/ds-games.tsv (keyed by the game's name, so a
tag outlives the ROM file): map (map/items/status: play on top), extended (one
tall playfield), touch (play on the bottom screen), both (two equal screens).
Games not listed are "map" with "copy" saves.

  ds-screens prep <nds|n3ds> ROM   single player: set the emulator's layout
                                   (RetroArch melonDS per-game options; Azahar
                                   custom layout) for this game's role
  ds-screens show <nds|n3ds> ROM [players]   print the role and the screen rects
  ds-screens list                  every game in the table as JSON
  ds-screens set <nds|n3ds> NAME [screens=ROLE] [saves=own|copy]

split-screen (scripts/split-screen/split-screen.py) imports this file for the same layouts
with 2-4 players, one window per screen.
"""

import os
import re
import subprocess
import sys
from pathlib import Path

# The live copy first: the Emulator Settings tile edits it at runtime, and a
# launch should see that without a rebuild. The store copy (DS_GAMES from the
# wrapper) is the fallback until a live one exists, then the table bundled
# next to this script.
LIVE_GAMES = Path.home() / ".local/share/nix-couch-gaming/ds-games.tsv"
GAMES_FILES = [
    str(LIVE_GAMES),
    os.environ.get("DS_GAMES", ""),
    str(Path(__file__).resolve().parent.parent.parent / "assets" / "ds-games.tsv"),   # repo root
]
XDOTOOL = os.environ.get("SPLIT_XDOTOOL", "xdotool")
HOME = Path.home()


# ── Roles ─────────────────────────────────────────────────────────────────────


def game_name(rom):
    """The table's key for a ROM path: file name without extension, (...)/[...]
    tags and a leading "1234 - " or "1234 " release number (not a 19xx/20xx
    year, e.g. "1942"), lowercased."""
    stem = Path(rom.rstrip("/")).name
    stem = re.sub(r"\.(nds|3ds|cia|cci|cxi|zip|7z|app)$", "", stem, flags=re.I)
    stem = re.sub(r"^\d{4} - ", "", stem)
    stem = re.sub(r"^(?!19|20)\d{4} (?=\D)", "", stem)
    stem = re.sub(r"\s*[\(\[][^\)\]]*[\)\]]", "", stem)
    return stem.strip().lower()


SAVES = ("own", "copy")
STYLUS = ("on", "off", "walk")
WIDE = ("off", "top", "bottom", "both")
# DS defaults by role, for the emulator with widescreen and a right-stick stylus
# (packages/widemelon): the pointer where the game is played by touch, the wide
# picture on the screen it is played on. A game's own columns win.
DEFAULT_STYLUS = {"touch": "on", "both": "on", "extended": "on"}
DEFAULT_WIDE = {"map": "top", "touch": "bottom", "extended": "both"}


def camera_value(text):
    """"depth:tilt" (0 to 1, degrees) as numbers; "auto" (also when empty): the angle and
    distance that show the most, found while playing; None ("off"): the game's own camera."""
    if text.strip() in ("", "auto"):
        return "auto"
    try:
        depth, tilt = (float(v) for v in text.split(":"))
    except ValueError:
        return None
    return (depth, tilt) if 0 <= depth <= 1 and -45 <= tilt <= 45 else None


def camera_for(platform, rom, games=None):
    game = (games if games is not None else load_games()).get(_key(platform, rom), {})
    return game.get("camera", "auto")


def games_file():
    return next((p for p in GAMES_FILES if p and Path(p).is_file()), None)


def load_games(path=None):
    """{(platform, game name): {"screens", "tagged", "saves"}} from the table."""
    games = {}
    path = path or games_file()
    try:
        lines = Path(path).read_text(encoding="utf-8").splitlines() if path else []
    except OSError:
        return games
    for line in lines:
        line = line.split("  #", 1)[0].rstrip()
        if not line or line.startswith("#"):
            continue
        cols = line.split("\t") + [""] * 8
        if cols[2] in ROLES:
            games[(cols[0], cols[1].strip().lower())] = {
                "name": cols[1].strip(),
                "screens": cols[2],
                "tagged": cols[3] or "guess",
                "saves": cols[4] if cols[4] in SAVES else "copy",
                "stylus": cols[5] if cols[5] in STYLUS else DEFAULT_STYLUS.get(cols[2], "off"),
                "wide": cols[6] if cols[6] in WIDE else DEFAULT_WIDE.get(cols[2], "off"),
                "camera": camera_value(cols[7]),
            }
    return games


def _key(platform, rom):
    return ("n3ds" if platform in ("3ds", "n3ds") else "nds", game_name(rom))


def role_for(platform, rom, games=None):
    """platform: nds or n3ds (3ds accepted)."""
    return (
        (games if games is not None else load_games())
        .get(_key(platform, rom), {})
        .get("screens", "map")
    )


def saves_for(platform, rom, games=None):
    return (
        (games if games is not None else load_games())
        .get(_key(platform, rom), {})
        .get("saves", "copy")
    )


def stylus_for(platform, rom, games=None):
    """on: the right stick is the stylus. walk: also hold it with the left stick
    to walk, for games where the character follows it. off."""
    game = (games if games is not None else load_games()).get(_key(platform, rom), {})
    return game.get("stylus", "off")


def wide_for(platform, rom, games=None):
    """The screen(s) with the wide picture: off, top, bottom or both."""
    game = (games if games is not None else load_games()).get(_key(platform, rom), {})
    return game.get("wide", DEFAULT_WIDE["map"])


def set_game(platform, name, screens=None, saves=None, path=None, stylus=None, wide=None):
    """Change one game's row in the table (added if missing), keeping the rest
    of the file as it is. A changed row is marked known. platform: nds or
    n3ds (3ds accepted, stored as n3ds like the table's keys)."""
    platform = _key(platform, "")[0]
    path = Path(path) if path else LIVE_GAMES
    if not path.exists():
        # First edit on this machine: start from the table the system ships.
        src = games_file()
        if src:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(Path(src).read_bytes())
    lines = path.read_text(encoding="utf-8").splitlines() if path.exists() else []
    for i, line in enumerate(lines):
        body, sep, comment = line.partition("  #")
        cols = body.rstrip().split("\t")
        if (
            line.startswith("#")
            or len(cols) < 3
            or cols[0] != platform
            or cols[1].strip().lower() != name.lower()
        ):
            continue
        cols += [""] * (8 - len(cols))
        cols[2] = screens or cols[2]
        cols[3] = "known"
        cols[4] = saves or cols[4] or "copy"
        cols[5] = stylus or cols[5]
        cols[6] = wide or cols[6]
        lines[i] = "\t".join(cols[:8]).rstrip("\t") + (f"  #{comment}" if sep else "")
        break
    else:
        lines.append(
            "\t".join(
                [platform, name, screens or "map", "known", saves or "copy", stylus or "", wide or ""]
            ).rstrip("\t")
        )
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
    os.replace(tmp, path)


# ── Layouts ───────────────────────────────────────────────────────────────────

SIZES = {
    "3ds": {"top": (400, 240), "bottom": (320, 240)},
    "ds": {"top": (256, 192), "bottom": (256, 192)},
}
ROLES = ("map", "extended", "touch", "both", "single")
MINOR_WEIGHT = 0.35  # how much a map screen's area counts
MINOR_MIN = 0.3  # a minor screen is at least this fraction of the main's scale
NATIVE_MIN = (
    1.0  # and never below the console's own resolution (Azahar refuses smaller windows)
)


def _grids(k):
    return [(r, -(-k // r)) for r in range(1, k + 1)]


def _fit(size, w, h):
    return min(w / size[0], h / size[1])


def _pair_options(sys_, role, w, h):
    """(score, [(screen, x, y, w, h)]) arrangements of one player's screens in a w x h cell."""
    t, b = SIZES[sys_]["top"], SIZES[sys_]["bottom"]
    main, minor = ("bottom", "top") if role == "touch" else ("top", "bottom")
    weights = (
        {"top": 1.0, "bottom": 1.0}
        if role in ("extended", "both")
        else {main: 1.0, minor: MINOR_WEIGHT}
    )
    opts = []
    # stacked, equal scale (the DS itself)
    s = _fit((max(t[0], b[0]), t[1] + b[1]), w, h)
    tw, th, bw, bh = t[0] * s, t[1] * s, b[0] * s, b[1] * s
    x0, y0 = (w - max(tw, bw)) / 2, (h - th - bh) / 2
    opts.append(
        (
            "stack",
            [
                ("top", x0 + (max(tw, bw) - tw) / 2, y0, tw, th),
                ("bottom", x0 + (max(tw, bw) - bw) / 2, y0 + th, bw, bh),
            ],
        )
    )
    if role != "extended":
        s = _fit((t[0] + b[0], max(t[1], b[1])), w, h)
        tw, th, bw, bh = t[0] * s, t[1] * s, b[0] * s, b[1] * s
        x0, y0 = (w - tw - bw) / 2, (h - max(th, bh)) / 2
        opts.append(
            (
                "side",
                [
                    ("top", x0, y0 + (max(th, bh) - th) / 2, tw, th),
                    ("bottom", x0 + tw, y0 + (max(th, bh) - bh) / 2, bw, bh),
                ],
            )
        )
    if role in ("map", "touch"):
        M, m = SIZES[sys_][main], SIZES[sys_][minor]
        for k in [i / 20 for i in range(int(MINOR_MIN * 20), 20)]:
            for horiz in (
                True,
                False,
            ):  # small screen beside (right) or below the big one
                if horiz:
                    s = _fit((M[0] + m[0] * k, M[1]), w, h)
                else:
                    s = _fit((M[0], M[1] + m[1] * k), w, h)
                if s * k < NATIVE_MIN:
                    continue
                Mw, Mh, mw, mh = M[0] * s, M[1] * s, m[0] * s * k, m[1] * s * k
                if horiz:
                    x0, y0 = (w - Mw - mw) / 2, (h - Mh) / 2
                    r = [(main, x0, y0, Mw, Mh), (minor, x0 + Mw, y0 + Mh - mh, mw, mh)]
                else:
                    x0, y0 = (w - Mw) / 2, (h - Mh - mh) / 2
                    r = [(main, x0, y0, Mw, Mh), (minor, x0 + Mw - mw, y0 + Mh, mw, mh)]
                    if main == "bottom":  # keep the top screen above the bottom one
                        r = [
                            (minor, x0 + Mw - mw, y0, mw, mh),
                            (main, x0, y0 + mh, Mw, Mh),
                        ]
                opts.append(("hybrid", r))
    return [(sum(weights[sc] * rw * rh for sc, _, _, rw, rh in r), r) for _, r in opts]


def _place(rects, ox, oy):
    return [(sc, ox + x, oy + y, w, h) for sc, x, y, w, h in rects]


def _pairs(sys_, role, n, W, H, only_stack=False):
    best = None
    for r, c in _grids(n):
        cw, ch = W / c, H / r
        opts = _pair_options(sys_, role, cw, ch)
        if only_stack:
            opts = opts[:1]
        score, rects = max(opts, key=lambda o: o[0])
        rows = [list(range(i * c, min(n, (i + 1) * c))) for i in range(r)]
        out = []
        for ri, row in enumerate(rows):
            xoff = (W - len(row) * cw) / 2  # centre a short last row
            for ci, p in enumerate(row):
                out += [(p, *q) for q in _place(rects, xoff + ci * cw, ri * ch)]
        if best is None or score * n > best[0]:
            best = (score * n, out)
    return best


def _grid_pack(size, k, w, h):
    """Scale and cells for k equal rects of `size` in w x h, best grid."""
    best = None
    for r, c in _grids(k):
        s = _fit(size, w / c, h / r)
        if best is None or s > best[0]:
            best = (s, r, c)
    return best


def _gather(sys_, role, n, W, H):
    main, minor = ("bottom", "top") if role == "touch" else ("top", "bottom")
    M, m = SIZES[sys_][main], SIZES[sys_][minor]
    best = None

    def consider(score, out):
        nonlocal best
        if best is None or score > best[0]:
            best = (score, out)

    def lay(k, size, region, s=None, order=None):
        x, y, w, h = region
        ss, r, c = _grid_pack(size, k, w, h)
        s = min(s or ss, ss)
        cw, ch = w / c, h / r
        rw, rh = size[0] * s, size[1] * s
        cells = []
        for i in range(k):
            ri, ci = divmod(i, c)
            row_len = min(c, k - ri * c)
            xoff = (w - row_len * cw) / 2
            cells.append(
                (
                    x + xoff + ci * cw + (cw - rw) / 2,
                    y + ri * ch + (ch - rh) / 2,
                    rw,
                    rh,
                )
            )
        return s, cells

    for frac in [i / 40 for i in range(3, 24)]:
        for where in ("bottom", "right", "midcol", "midrow"):
            if where in ("bottom", "midrow"):
                sh = H * frac
                mreg = (0, 0, W, H - sh)
            else:
                sw = W * frac
                mreg = (0, 0, W - sw, H)
            sM, mcells = lay(n, M, mreg)
            if where == "bottom":
                sreg = (0, H - sh, W, sh)
            elif where == "right":
                sreg = (W - sw, 0, sw, H)
            elif where == "midcol":  # mains in two columns around a centre strip
                half = (W - sw) / 2
                sM, left = lay(-(-n // 2), M, (0, 0, half, H))
                sM2, right = lay(n // 2, M, (half + sw, 0, half, H), sM)
                sM = min(sM, sM2)
                _, left = lay(-(-n // 2), M, (0, 0, half, H), sM)
                mcells = [None] * n
                for i, cell in enumerate(left):
                    mcells[2 * i] = cell
                for i, cell in enumerate(right):
                    mcells[2 * i + 1] = cell
                sreg = (half, 0, sw, H)
            else:  # mains in two rows around a centre strip
                half = (H - sh) / 2
                top_n = -(-n // 2)
                sM, upper = lay(top_n, M, (0, 0, W, half))
                sM2, lower = lay(n - top_n, M, (0, half + sh, W, half), sM)
                sM = min(sM, sM2)
                _, upper = lay(top_n, M, (0, 0, W, half), sM)
                mcells = upper + lower
                sreg = (0, half, W, sh)
            sm, scells = lay(n, m, sreg)
            sm = min(sm, sM)
            if sm < MINOR_MIN * sM or sm < NATIVE_MIN:
                continue
            _, scells = lay(n, m, sreg, sm)
            out = [(p, main, *mcells[p]) for p in range(n)] + [
                (p, minor, *scells[p]) for p in range(n)
            ]
            consider(
                n * (sM * sM * M[0] * M[1] + MINOR_WEIGHT * sm * sm * m[0] * m[1]), out
            )
    # minors in the free cells of the main grid (3 players: the 4th quadrant)
    for r, c in _grids(n):
        if r * c <= n:
            continue
        cw, ch = W / c, H / r
        sM = _fit(M, cw, ch)
        mcells = []
        for p in range(n):
            ri, ci = divmod(p, c)
            mcells.append(
                (
                    ci * cw + (cw - M[0] * sM) / 2,
                    ri * ch + (ch - M[1] * sM) / 2,
                    M[0] * sM,
                    M[1] * sM,
                )
            )
        free = [divmod(i, c) for i in range(n, r * c)]
        fr, fc = free[0]
        sreg = (fc * cw, fr * ch, cw * (len(free) if fr == free[-1][0] else 1), ch)
        sm, scells = lay(n, m, sreg)
        sm = min(sm, sM)
        if sm < MINOR_MIN * sM or sm < NATIVE_MIN:
            continue
        _, scells = lay(n, m, sreg, sm)
        out = [(p, main, *mcells[p]) for p in range(n)] + [
            (p, minor, *scells[p]) for p in range(n)
        ]
        consider(
            n * (sM * sM * M[0] * M[1] + MINOR_WEIGHT * sm * sm * m[0] * m[1]), out
        )
    return best


def layout(sys_, role, n, W=1920, H=1080):
    # "single" only changes the one-player emulator view (top screen alone);
    # tiled for several players it is a map game like any other.
    role = role if role in ROLES and role != "single" else "map"
    if n == 2:
        return _rounded(_pairs(sys_, role, n, W, H, only_stack=True)[1])
    cands = [_pairs(sys_, role, n, W, H)]
    if role in ("map", "touch") and n > 1:
        cands.append(_gather(sys_, role, n, W, H))
    return _rounded(max((c for c in cands if c), key=lambda c: c[0])[1])


WIDE_WIDTH = 342  # 16:9 at 192 lines, even


def wide_layout(role, wide, n, W=1920, H=1080):
    """DS layout with the wide picture where it helps: (rects, screens that are
    wide in it). Kept only if the main screen isn't drawn smaller than in 4:3,
    so four players and side-by-side pairs stay 4:3."""
    plain = layout("ds", role, n, W, H)
    screens = {"top": ("top",), "bottom": ("bottom",), "both": ("top", "bottom")}.get(wide, ())
    if n < 2 or not screens:
        return plain, ()
    main = "bottom" if role == "touch" else "top"
    saved = SIZES["ds"]
    try:
        SIZES["ds"] = {k: (WIDE_WIDTH if k in screens else 256, 192) for k in ("top", "bottom")}
        rects = layout("ds", role, n, W, H)
    finally:
        SIZES["ds"] = saved

    def height(rs):
        return min(r[5] for r in rs if r[1] == main)

    if height(rects) >= height(plain) - 2:
        return rects, screens
    return plain, ()


def _rounded(rects):
    return [
        (p, sc, round(x), round(y), round(w), round(h)) for p, sc, x, y, w, h in rects
    ]


def label_spots(rects, sizes, W=1920, H=1080, gap=6):
    """Where each screen's name label goes: rects as layout() returns them,
    sizes {(player, screen): (w, h)} of the labels. Outside the screen where a
    free spot touches it (above, below, left, right; nothing covers a screen
    or another label), else inside its top-left corner.
    Returns {(player, screen): (x, y, inside)}."""
    screens = [(x, y, w, h) for _, _, x, y, w, h in rects]
    taken = []

    def free(r):
        x, y, w, h = r
        if x < 0 or y < 0 or x + w > W or y + h > H:
            return False
        return not any(
            x < ox + ow and ox < x + w and y < oy + oh and oy < y + h
            for ox, oy, ow, oh in screens + taken
        )

    spots = {}
    for p, scr, x, y, w, h in rects:
        lw, lh = sizes[(p, scr)]
        cands = [
            (x, y - lh - gap),
            (x, y + h + gap),
            (x - lw - gap, y),
            (x + w + gap, y),
            (x + w - lw, y - lh - gap),
            (x + w - lw, y + h + gap),
            (x - lw - gap, y + h - lh),
            (x + w + gap, y + h - lh),
        ]
        spot = next(
            ((cx, cy, False) for cx, cy in cands if free((cx, cy, lw, lh))),
            (x + gap, y + gap, True),
        )
        taken.append((spot[0], spot[1], lw, lh))
        spots[(p, scr)] = spot
    return spots


def apart(rects):
    """Players whose two screens don't touch (they get name labels)."""
    by = {}
    for p, sc, x, y, w, h in rects:
        by.setdefault(p, []).append((x, y, w, h))
    out = set()
    for p, ((ax, ay, aw, ah), (bx, by_, bw, bh)) in by.items():
        gap_x = max(bx - (ax + aw), ax - (bx + bw))
        gap_y = max(by_ - (ay + ah), ay - (by_ + bh))
        if max(gap_x, gap_y) > 4:
            out.add(p)
    return out


# ── Single player ─────────────────────────────────────────────────────────────


def display_size():
    try:
        out = subprocess.run(
            [XDOTOOL, "getdisplaygeometry"], capture_output=True, text=True, timeout=5
        ).stdout.split()
        return int(out[0]), int(out[1])
    except (OSError, ValueError, IndexError, subprocess.SubprocessError):
        return 1920, 1080


# RetroArch's melonDS core has fixed layouts; the closest to each role.
RETROARCH_LAYOUT = {
    "map": {
        "melonds_screen_layout": "Hybrid Top",
        "melonds_hybrid_ratio": "3",
        "melonds_hybrid_small_screen": "Bottom",
    },
    "touch": {
        "melonds_screen_layout": "Hybrid Bottom",
        "melonds_hybrid_ratio": "3",
        "melonds_hybrid_small_screen": "Top",
    },
    "extended": {"melonds_screen_layout": "Top/Bottom"},
    "both": {"melonds_screen_layout": "Left/Right"},
    # The top screen alone, e.g. a widescreen variant (modules/emulation/ds-widescreen.nix).
    "single": {"melonds_screen_layout": "Top Only"},
}


def prep_retroarch(rom, role):
    """A per-game options file (RetroArch loads it instead of melonDS.opt):
    the core's options with the layout for this role."""
    d = HOME / ".config/retroarch/config/melonDS"
    base = d / "melonDS.opt"
    opts = {}
    if base.exists():
        for line in base.read_text().splitlines():
            k, sep, v = line.partition(" = ")
            if sep:
                opts[k.strip()] = v.strip().strip('"')
    opts.update(RETROARCH_LAYOUT[role])
    name = Path(rom).name
    name = name.rsplit(".", 1)[0] if "." in name else name
    d.mkdir(parents=True, exist_ok=True)
    (d / f"{name}.opt").write_text(
        "".join(f'{k} = "{v}"\n' for k, v in sorted(opts.items()))
    )


def ini_set(text, section, key, value):
    """Set key=value in [section] of a QSettings ini (and its \\default flag)."""
    lines = text.splitlines()
    start = next((i for i, l in enumerate(lines) if l.strip() == f"[{section}]"), None)
    if start is None:
        return (
            "\n".join(
                lines + ["", f"[{section}]", f"{key}={value}", f"{key}\\default=false"]
            )
            + "\n"
        )
    end = next(
        (i for i in range(start + 1, len(lines)) if lines[i].startswith("[")),
        len(lines),
    )
    for i in range(start + 1, end):
        if lines[i].split("=", 1)[0] == key:
            lines[i] = f"{key}={value}"
            break
    else:
        lines.insert(end, f"{key}={value}")
        end += 1
    for i in range(start + 1, end + 1):
        if i < len(lines) and lines[i].split("=", 1)[0] == f"{key}\\default":
            lines[i] = f"{key}\\default=false"
            break
    else:
        lines.insert(end, f"{key}\\default=false")
    return "\n".join(lines) + "\n"


def azahar_layout_keys(rects):
    """[Layout] keys for Azahar's custom layout (absolute pixels) from one player's rects."""
    keys = [("layout_option", "6"), ("swap_screen", "false")]
    for _, scr, x, y, w, h in rects:
        keys += [
            (f"custom_{scr}_x", str(x)),
            (f"custom_{scr}_y", str(y)),
            (f"custom_{scr}_width", str(w)),
            (f"custom_{scr}_height", str(h)),
        ]
    return keys


def prep_azahar(role, config_dir=None):
    W, H = display_size()
    cfg = Path(config_dir or HOME / ".config/azahar-emu") / "qt-config.ini"
    if not cfg.exists():
        return
    text = cfg.read_text(encoding="utf-8", errors="replace")
    for key, value in azahar_layout_keys(layout("3ds", role, 1, W, H)):
        text = ini_set(text, "Layout", key, value)
    cfg.write_text(text, encoding="utf-8")


def main(argv):
    if argv[:1] == ["list"]:
        import json

        rows = [dict(v, platform=k[0]) for k, v in sorted(load_games().items())]
        print(json.dumps(rows))
        return
    if argv[:1] == ["set"] and len(argv) >= 3:
        opts = dict(a.split("=", 1) for a in argv[3:] if "=" in a)
        if (
            argv[1] not in ("nds", "n3ds", "3ds")
            or opts.get("screens", "map") not in ROLES
            or opts.get("saves", "copy") not in SAVES
            or opts.get("stylus", "on") not in STYLUS
            or opts.get("wide", "off") not in WIDE
        ):
            sys.exit("platform: nds|n3ds, screens: " + "|".join(ROLES) + ", saves: " + "|".join(SAVES)
                     + ", stylus: " + "|".join(STYLUS) + ", wide: " + "|".join(WIDE))
        set_game(argv[1], argv[2], opts.get("screens"), opts.get("saves"),
                 stylus=opts.get("stylus"), wide=opts.get("wide"))
        return
    if (
        len(argv) < 3
        or argv[0] not in ("prep", "show")
        or argv[1] not in ("nds", "n3ds", "3ds")
    ):
        sys.exit(__doc__.split("\n\n")[2])
    cmd, platform, rom = argv[:3]
    role = role_for(platform, rom)
    if cmd == "show":
        n = int(argv[3]) if len(argv) > 3 else 1
        print(f"{game_name(rom)}: {role}")
        for r in layout("ds" if platform == "nds" else "3ds", role, n, *display_size()):
            print(*r)
    elif platform == "nds":
        prep_retroarch(rom, role)
    else:
        prep_azahar(role)


if __name__ == "__main__":
    main(sys.argv[1:])
