#!/usr/bin/env python3
"""Replace screenshot-derived Steam heroes with real SteamGridDB key art.

Only `<gridid>_hero.jpg` is touched.  The local Pegasus scrape has almost no
background/fanart assets, so the art-fit script was filling the hero slot from
per-game screenshots.  This script uses the cached SGDB game id from the art
index, fetches a static hero, fits it to 1920x620, and leaves a marker so the
install is idempotent.  Every replaced file is backed up first.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

API = "https://www.steamgriddb.com/api/v2"
SIZE = "1920x620"


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser()
    p.add_argument("--index", default="/var/lib/bigpicture/sgdb-wide.jsonl")
    p.add_argument(
        "--grid",
        default=os.path.expanduser(
            "~/.local/share/Steam/userdata/1239729757/config/grid"
        ),
    )
    p.add_argument("--backup-dir", default=None)
    p.add_argument("--jobs", type=int, default=6)
    p.add_argument("--force", action="store_true")
    p.add_argument(
        "--limit", type=int, default=0, help="only process N entries (testing)"
    )
    return p.parse_args()


def get_json(url: str, api_key: str, attempts: int = 3) -> object:
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": "Bearer " + api_key,
            "User-Agent": "Mozilla/5.0",
        },
    )
    last: Exception | None = None
    for n in range(attempts):
        try:
            with urllib.request.urlopen(req, timeout=25) as r:
                return json.loads(r.read().decode("utf-8", "replace"))
        except Exception as exc:  # retry 429/5xx and transient network errors
            last = exc
            if n + 1 < attempts:
                time.sleep(1 + n * 2)
    raise RuntimeError(f"api failed after {attempts} tries: {last}")


def pick_hero(body: object) -> dict | None:
    items = body.get("data", []) if isinstance(body, dict) else body
    if not isinstance(items, list) or not items:
        return None

    def area(item: dict) -> int:
        try:
            return int(item.get("width") or 0) * int(item.get("height") or 0)
        except (TypeError, ValueError):
            return 0

    return max(items, key=area) if any(area(i) for i in items) else items[0]


def download(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=40) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f)
    if dest.stat().st_size < 100:
        raise RuntimeError(f"download too small: {url}")


def install_one(
    entry: dict,
    grid: Path,
    backup: Path,
    magick: str,
    api_key: str,
    force: bool,
) -> str:
    grid_id = str(entry.get("gridid") or "")
    sgdb_id = entry.get("sgdb_id")
    if not grid_id.isdigit() or not sgdb_id:
        return "skip:no-id"

    dest = grid / f"{grid_id}_hero.jpg"
    marker = grid / f"{grid_id}.sgdbhero"
    if not force and marker.exists() and dest.exists():
        return "skip:done"

    try:
        hero = pick_hero(get_json(f"{API}/heroes/game/{sgdb_id}?types=static", api_key))
        if not hero or not hero.get("url"):
            return "skip:no-hero"
    except Exception as exc:
        return f"fail:api:{type(exc).__name__}"

    backup.mkdir(parents=True, exist_ok=True)
    if dest.exists() and not (backup / dest.name).exists():
        shutil.copy2(dest, backup / dest.name)

    raw = grid / f".{grid_id}.sgdbhero.download"
    fitted = grid / f".{grid_id}.sgdbhero.fit.jpg"
    try:
        download(str(hero["url"]), raw)
        subprocess.run(
            [
                magick,
                str(raw),
                "-strip",
                "-resize",
                SIZE + "^",
                "-gravity",
                "center",
                "-extent",
                SIZE,
                "-quality",
                "88",
                str(fitted),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        os.replace(fitted, dest)
        marker.write_text(
            json.dumps(
                {
                    "asset": hero.get("id"),
                    "url": hero.get("url"),
                    "installed": int(time.time()),
                }
            )
            + "\n"
        )
        return "installed"
    except Exception as exc:
        return f"fail:art:{type(exc).__name__}:{exc}"
    finally:
        for p in (raw, fitted):
            try:
                p.unlink()
            except FileNotFoundError:
                pass


def main() -> int:
    args = parse_args()
    api_key = os.environ.get("STEAMGRIDDB_API_KEY", "")
    if not api_key:
        print("STEAMGRIDDB_API_KEY not set", file=sys.stderr)
        return 1

    index = Path(args.index)
    if not index.exists():
        print(f"index not found: {index}", file=sys.stderr)
        return 1

    grid = Path(args.grid)
    backup = Path(
        args.backup_dir
        or f"/var/lib/bigpicture/steam-hero-backup-{time.strftime('%Y%m%d-%H%M%S')}"
    )
    magick = os.environ.get("BIGPICTURE_MAGICK", "/run/current-system/sw/bin/magick")
    if not Path(magick).exists():
        print(f"magick not found: {magick}", file=sys.stderr)
        return 1

    entries = []
    with index.open() as f:
        for line in f:
            if not line.strip():
                continue
            try:
                entries.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    if args.limit:
        entries = entries[: args.limit]

    counts: dict[str, int] = {}
    failures: list[str] = []
    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futures = {
            pool.submit(install_one, e, grid, backup, magick, api_key, args.force): e
            for e in entries
        }
        for fut in as_completed(futures):
            result = fut.result()
            key = result.split(":", 1)[0]
            counts[key] = counts.get(key, 0) + 1
            if key == "fail":
                failures.append(result)

    print(" ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    print(f"backup={backup}")
    for line in failures[:20]:
        print(line, file=sys.stderr)
    return 0 if not failures else 2


if __name__ == "__main__":
    raise SystemExit(main())
