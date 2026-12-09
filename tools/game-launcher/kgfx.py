"""kgfx - real images in a hand-drawn terminal canvas, through kitty's unicode placeholders.

An image is sent to kitty once (a=T with U=1, a "virtual placement"). After that it is just text: each
cell is U+10EEEE plus two combining marks (row, column), with the image id as its foreground colour. So it
scrolls, clips and takes a background like any other cell, which is what a canvas drawn line by line needs.

Images are fitted onto a canvas of exactly cols x rows cells (measured in real pixels), so nothing is
stretched, and encoded on worker threads; `Gfx.rows()` returns None until an image has landed.
"""
import atexit
import base64
import fcntl
import io
import os
import queue
import struct
import sys
import termios
import threading
import time

try:
    from PIL import Image
except ImportError:
    Image = None

PH = "\U0010EEEE"
# the first 64 of kitty's row/column diacritics (rowcolumn-diacritics.txt)
DIAC = [chr(c) for c in (
    0x305, 0x30d, 0x30e, 0x310, 0x312, 0x33d, 0x33e, 0x33f, 0x346, 0x34a, 0x34b, 0x34c, 0x350, 0x351, 0x352,
    0x357, 0x35b, 0x363, 0x364, 0x365, 0x366, 0x367, 0x368, 0x369, 0x36a, 0x36b, 0x36c, 0x36d, 0x36e, 0x36f,
    0x483, 0x484, 0x485, 0x486, 0x487, 0x592, 0x593, 0x594, 0x595, 0x597, 0x598, 0x599, 0x59c, 0x59d, 0x59e,
    0x59f, 0x5a0, 0x5a1, 0x5a8, 0x5a9, 0x5ab, 0x5ac, 0x5af, 0x5c4, 0x610, 0x611, 0x612, 0x613, 0x614, 0x615,
    0x616, 0x617)]
MAXCELLS = len(DIAC)


def wanted():
    """Does this terminal speak the kitty graphics protocol (and is it allowed to)?"""
    return (os.environ.get("GAMELAUNCHER_GFX", "1") != "0" and Image is not None
            and ("kitty" in os.environ.get("TERM", "") or bool(os.environ.get("KITTY_WINDOW_ID"))))


def apc(ctrl, data=b""):
    """One kitty graphics command (the payload is split into 4 KiB chunks)."""
    b = base64.standard_b64encode(data).decode()
    parts = [b[i:i + 4096] for i in range(0, len(b), 4096)] or [""]
    out = []
    for i, c in enumerate(parts):
        more = 1 if i < len(parts) - 1 else 0
        out.append("\x1b_G%s;%s\x1b\\" % ((ctrl + ",m=%d" % more) if i == 0 else "m=%d" % more, c))
    return "".join(out)


def cell_pixels():
    """(width, height) of one terminal cell in pixels."""
    try:
        r, c, xp, yp = struct.unpack("HHHH", fcntl.ioctl(1, termios.TIOCGWINSZ, b"\0" * 8))
        if r and c and xp and yp:
            return max(xp // c, 4), max(yp // r, 8)
    except (OSError, ValueError):
        pass
    return 10, 20


def render(path, W, H, mode, bg=None, shade=0.0):
    """The image at `path` as a W x H RGBA canvas with rounded corners.
    cover: fill the box, cropping the overflow.  contain: fit inside, centred, on a transparent (or `bg`) box.
    fit: the whole picture, centred, over a blurred and darkened copy of itself (nothing cropped, no empty bars);
    auto: cover when the aspect is within 10% of the box's, fit otherwise. Box art comes in every shape; this
    keeps the shelf uniform without cutting the art or leaving it floating in an empty box."""
    from look import round_corners
    img = Image.open(path).convert("RGBA")
    if shade:                                 # darker, e.g. for games that aren't installed
        img = Image.merge("RGBA", (*Image.blend(img.convert("RGB"), Image.new("RGB", img.size, (0, 0, 0)), shade).split(),
                                   img.getchannel("A")))
    w, h = img.size
    if mode == "auto":
        mode = "cover" if 0.9 <= (w / h) / (W / H) <= 1.1 else "fit"
    r = round(min(W, H) * 0.06)
    if mode == "cover":
        s = max(W / w, H / h)
        nw, nh = max(round(w * s), W), max(round(h * s), H)
        img = img.convert("RGBa").resize((nw, nh), Image.LANCZOS).convert("RGBA")
        x, y = (nw - W) // 2, (nh - H) // 2
        return round_corners(img.crop((x, y, x + W, y + H)), r)
    s = min(W / w, H / h)
    nw, nh = max(1, round(w * s)), max(1, round(h * s))
    fg = img.convert("RGBa").resize((nw, nh), Image.LANCZOS).convert("RGBA")
    if mode == "contain":
        canvas = Image.new("RGBA", (W, H), bg or (0, 0, 0, 0))
        canvas.paste(fg, ((W - nw) // 2, (H - nh) // 2), fg)
        return canvas
    # fit: blurred, darkened fill from the same picture, the sharp picture on top with a soft shadow
    from PIL import ImageFilter
    sc = max(W / w, H / h)
    fill = img.convert("RGB").resize((max(round(w * sc), W), max(round(h * sc), H)), Image.BILINEAR)
    x, y = (fill.width - W) // 2, (fill.height - H) // 2
    fill = fill.crop((x, y, x + W, y + H)).filter(ImageFilter.GaussianBlur(max(H // 24, 4)))
    fill = Image.blend(fill, Image.new("RGB", (W, H), (0, 0, 0)), 0.45).convert("RGBA")
    pos = ((W - nw) // 2, (H - nh) // 2)
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 150), (pos[0], pos[1] + max(H // 60, 2), pos[0] + nw, pos[1] + nh + max(H // 60, 2)))
    fill = Image.alpha_composite(fill, shadow.filter(ImageFilter.GaussianBlur(max(H // 45, 3))))
    fill.alpha_composite(fg, pos)
    return round_corners(fill, r)


def png_bytes(img):
    buf = io.BytesIO()
    img.save(buf, "PNG", compress_level=1)
    return buf.getvalue()


class Gfx:
    """Sends images to kitty on background threads and hands out placeholder cells once they have landed.

    `write` is a callable taking one str (Textual's driver.write, which is queue-backed and thread-safe);
    `wake` is called (from any thread) when something new can be drawn."""

    def __init__(self, write, wake, workers=4):
        self.write, self.wake = write, wake
        self.ids, self.ready, self.jobs = {}, set(), queue.Queue()
        self.next = 0x000100
        self.cell = cell_pixels()
        for _ in range(workers):
            threading.Thread(target=self.loop, daemon=True).start()
        atexit.register(self.free)

    def free(self):
        """Give the terminal its image memory back."""
        try:
            sys.__stdout__.write("".join("\x1b_Ga=d,d=I,i=%d,q=2\x1b\\" % i for i in self.ids.values()))
            sys.__stdout__.flush()
        except (OSError, ValueError):
            pass

    def rows(self, path, cols, rows, mode="auto", bg=None, shade=0.0):
        """Placeholder rows ([(text, fg, bg, raw)]) for the image, or None until it has been sent."""
        if not path or cols < 1 or rows < 1 or cols > MAXCELLS or rows > MAXCELLS:
            return None
        key = (path, cols, rows, mode, bg, shade, self.cell)
        i = self.ids.get(key)
        if i is None:
            i = self.ids[key] = self.next
            self.next += 1
            self.jobs.put((key, i))
        if i not in self.ready:
            return None
        return self.placeholders(i, cols, rows)

    def image_id(self, path, cols, rows, mode="auto", bg=None, shade=0.0):
        """Id of an image that has already been sent (queueing it otherwise): for Layer placements."""
        if not path or cols < 1 or rows < 1:
            return None
        key = (path, cols, rows, mode, bg, shade, self.cell)
        i = self.ids.get(key)
        if i is None:
            i = self.ids[key] = self.next
            self.next += 1
            self.jobs.put((key, i))
        return i if i in self.ready else None

    def image_px(self, path, w, h, mode="auto", shade=0.0):
        """Like image_id, but sized in exact pixels (not whole cells): the shelf shows each cover at its own width."""
        if not path or w < 2 or h < 2:
            return None
        key = ("px", path, w, h, mode, shade)
        i = self.ids.get(key)
        if i is None:
            i = self.ids[key] = self.next
            self.next += 1
            self.jobs.put((key, i))
        return i if i in self.ready else None

    def solid_id(self, w, h, color):
        """A plain w x h pixel rectangle, sent on the spot (transmitted only; Layer puts it on screen)."""
        k = ("solid", w, h, color)
        i = self.ids.get(k)
        if i is None:
            i = self.ids[k] = self.next
            self.next += 1
            self.write(apc(f"a=t,f=100,t=d,i={i},q=2", png_bytes(Image.new("RGBA", (w, h), (*color, 255)))))
            self.ready.add(i)
        return i

    def art_id(self, key, w, h, make):
        """A picture made on the spot (`make(w, h)` -> RGBA), transmitted only, for Layer placements."""
        k = ("art", key, w, h)
        i = self.ids.get(k)
        if i is None:
            try:
                png = png_bytes(make(w, h))
            except Exception:
                return None
            i = self.ids[k] = self.next
            self.next += 1
            self.write(apc(f"a=t,f=100,t=d,i={i},q=2", png))
            self.ready.add(i)
        return i

    @staticmethod
    def placeholders(i, cols, rows):
        col = ((i >> 16) & 255, (i >> 8) & 255, i & 255)
        return [[("".join(PH + DIAC[r] + DIAC[c] for c in range(cols)), col, None, True)] for r in range(rows)]

    def rows_now(self, key, cols, rows, make):
        """Like rows(), but for pictures made on the spot (the title): `make(W, H)` returns the RGBA canvas and is
        called right here, once per key, so there is no gap where the picture is missing."""
        if cols < 1 or rows < 1 or cols > MAXCELLS or rows > MAXCELLS:
            return None
        k = ("now", key, cols, rows, self.cell)
        i = self.ids.get(k)
        if i is None:
            try:
                png = png_bytes(make(cols * self.cell[0], rows * self.cell[1]))
            except Exception:
                return None
            i = self.ids[k] = self.next
            self.next += 1
            self.write(apc(f"a=T,f=100,t=d,i={i},U=1,c={cols},r={rows},q=2", png))
            self.ready.add(i)
        return self.placeholders(i, cols, rows)

    def loop(self):
        while True:
            key, i = self.jobs.get()
            try:
                if key[0] == "px":                                  # transmitted only; a Layer puts it on screen
                    _, path, w, h, mode, shade = key
                    self.write(apc(f"a=t,f=100,t=d,i={i},q=2", png_bytes(render(path, w, h, mode, None, shade))))
                    self.ready.add(i)
                    self.wake()
                    continue
                path, cols, rows, mode, bg, shade, (cw, ch) = key
                png = png_bytes(render(path, cols * cw, rows * ch, mode, bg, shade))
                self.write(apc(f"a=T,f=100,t=d,i={i},U=1,c={cols},r={rows},q=2", png))
            except Exception:           # a broken image must not take the thread down
                continue
            self.ready.add(i)
            try:
                self.wake()
            except Exception:
                pass


class Backdrop:
    """One picture behind the whole screen, below the text and the cell backgrounds (kitty z-index under
    everything), swapped by crossfading. Images are re-sent under the same id; a worker thread does the
    blending so the UI never waits for it."""

    ID = 0xFFFFF0
    STEPS = (0.12, 0.25, 0.4, 0.55, 0.7, 0.82, 0.92, 1.0)

    def __init__(self, write, make, intro=False):
        self.write, self.make, self.intro = write, make, intro        # make(key, BW, BH) -> RGB PIL image
        self.cond = threading.Condition()
        self.want = None                           # (key, cols, rows, cell) the screen should show next
        self.shown = None
        self.img = None                            # what is on screen right now
        self.cache = {}
        threading.Thread(target=self.loop, daemon=True).start()
        atexit.register(self.free)

    def free(self):
        try:
            sys.__stdout__.write("\x1b_Ga=d,d=I,i=%d,q=2\x1b\\" % self.ID)
            sys.__stdout__.flush()
        except (OSError, ValueError):
            pass

    def show(self, key, cols, rows, cell):
        if self.want and self.want[0] == key and self.want[1:] == (cols, rows, cell):
            return
        with self.cond:
            self.want = (key, cols, rows, cell)
            self.cond.notify()

    def put(self, img, cols, rows):
        png = png_bytes(img)
        ctrl = f"a=T,f=100,t=d,i={self.ID},c={cols},r={rows},z=-1073741825,C=1,q=2"
        self.write("\x1b7\x1b[1;1H" + apc(ctrl, png) + "\x1b8")

    def loop(self):
        from PIL import Image as _I
        while True:
            with self.cond:
                while self.want is None or self.want == self.shown:
                    self.cond.wait()
                want = self.want
            key, cols, rows, (cw, ch) = want
            BW = 480
            BH = max(round(BW * rows * ch / max(cols * cw, 1)), 1)
            try:
                tk = (key, BW, BH)
                if tk not in self.cache:
                    if len(self.cache) > 24:
                        self.cache.pop(next(iter(self.cache)))
                    self.cache[tk] = self.make(key, BW, BH)
                target = self.cache[tk]
                first = self.img is None
                old = self.img if self.img is not None and self.img.size == target.size else None
                if first and self.intro:
                    old = _I.new("RGB", target.size, (0, 0, 0))               # the very first picture rises out of black
                cur = old
                steps = tuple((k + 1) / 16 for k in range(16)) if first and self.intro else self.STEPS
                for t in (steps if old is not None else (1.0,)):
                    cur = target if t >= 1.0 else _I.blend(old, target, t)
                    self.put(cur, cols, rows)
                    if t < 1.0:
                        time.sleep(0.04 if first and self.intro else 0.022)
                    with self.cond:
                        if self.want != want:          # something newer arrived: carry on from this frame
                            break
                self.img = cur
            except Exception:
                pass
            self.shown = want


class Layer:
    """Free-floating images that move by *pixels*: real kitty placements (not text cells), repositioned by a
    thread at 60 fps. A move costs one tiny command per image, so it stays smooth however busy the UI is.

    set() takes the wanted state; whatever changed glides there with an ease-out curve. Items are keyed by the
    caller, so an image that changes (a cover growing when it is selected) keeps its place on the way."""

    FPS = 60

    def __init__(self, write):
        self.write = write
        self.items = {}
        self.lock = threading.Lock()
        self.wake = threading.Event()
        self.cell = None
        self.screen_w = 10 ** 6
        self.next_pid = 1
        threading.Thread(target=self.loop, daemon=True).start()

    @staticmethod
    def ease(t):
        t = max(0.0, min(1.0, t))
        return 1 - (1 - t) ** 3

    def clear(self):
        self.set({}, (0, 0), 0)

    def set(self, targets, cell, screen_w, dur=0.3):
        """targets: key -> dict(img, iw, ih, x, y, [w], [z], [from_x, from_y, from_w]) in pixels."""
        now = time.time()
        out = []
        with self.lock:
            if cell != self.cell:                                   # the font or window changed: start afresh
                for st in self.items.values():
                    out.append(self.delete(st))
                self.items.clear()
                self.cell = cell
            for key in [k for k in self.items if k not in targets]:
                out.append(self.delete(self.items.pop(key)))
            for key, t in targets.items():
                w = t.get("w", t["iw"])
                st = self.items.get(key)
                if st is None:                                      # new: starts at from_*, after `delay`
                    fx, fy, fw = t.get("from_x", t["x"]), t.get("from_y", t["y"]), t.get("from_w", w)
                    st = self.items[key] = dict(
                        pid=self.next_pid, img=t["img"], iw=t["iw"], ih=t["ih"], z=t.get("z", 2), placed=None,
                        x=fx, y=fy, w=fw, fx=fx, fy=fy, fw=fw, tx=t["x"], ty=t["y"], tw=w,
                        t0=now + t.get("delay", 0.0), dur=t.get("dur", dur))
                    self.next_pid += 1
                if (t["x"], t["y"], w) != (st["tx"], st["ty"], st["tw"]):
                    st.update(fx=st["x"], fy=st["y"], fw=st["w"], tx=t["x"], ty=t["y"], tw=w, t0=now, dur=dur)
                if t["img"] != st["img"]:                           # same item, new picture: swap it in place
                    st["old"] = st["img"]                           # (the new one goes up before the old one comes down)
                    st.update(img=t["img"], iw=t["iw"], ih=t["ih"], placed=None)
            self.screen_w = screen_w
        if out:
            self.write("".join(out))
        self.wake.set()

    def delete(self, st):
        return f"\x1b_Ga=d,d=i,i={st['img']},p={st['pid']},q=2\x1b\\"

    def loop(self):
        while True:
            self.wake.wait()
            self.wake.clear()
            while True:
                t0 = time.time()
                if not self.step(t0):
                    break
                time.sleep(max(0.0, 1 / self.FPS - (time.time() - t0)))

    def step(self, now):
        cw, ch = self.cell or (10, 20)
        cmds, busy = [], False
        with self.lock:
            for st in self.items.values():
                if st["tx"] is None:
                    continue
                p = self.ease((now - st["t0"]) / max(st["dur"], 0.01))
                st["x"] = st["fx"] + (st["tx"] - st["fx"]) * p
                st["y"] = st["fy"] + (st["ty"] - st["fy"]) * p
                st["w"] = st["fw"] + (st["tw"] - st["fw"]) * p
                busy = busy or p < 1.0
                x, y, w = round(st["x"]), round(st["y"]), max(round(st["w"]), 0)
                sx = 0
                if x < 0:                                         # cut off at the left screen edge
                    sx, w, x = -x, w + x, 0
                w = min(w, self.screen_w - x, st["iw"] - sx)
                if w <= 0:
                    if st["placed"] is not None:
                        cmds.append(self.delete(st))
                        st["placed"] = None
                    continue
                key = (x, y, sx, w)
                if key == st["placed"]:
                    continue
                st["placed"] = key
                col, X = divmod(x, cw)
                row, Y = divmod(y, ch)
                crop = f",x={sx},w={w}" if (sx or w < st["iw"]) else ""
                cmds.append(f"\x1b[{row + 1};{col + 1}H\x1b_Ga=p,i={st['img']},p={st['pid']},X={X},Y={Y},"
                            f"z={st['z']},C=1{crop},q=2\x1b\\")
                if st.get("old") is not None:
                    cmds.append(f"\x1b_Ga=d,d=i,i={st['old']},p={st['pid']},q=2\x1b\\")
                    st["old"] = None
        if cmds:
            self.write("\x1b7" + "".join(cmds) + "\x1b8")
        return busy
