#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Вырезает окно FlexiTranslate по акцентному квадрату-логотипу в рейке.

Под Wayland клиент не знает свою позицию, поэтому окно ищем на скриншоте:
берём связную область цвета акцента (#5b8cff тёмная тема / #2f6bef светлая),
это логотип 40x40, и отсчитываем от него границы окна.

    ./scripts/crop-app.py in.png out.png [--titlebar 30] [--scale 1200]
"""
import subprocess
import sys
from collections import deque

ACCENTS = [(91, 140, 255), (47, 107, 239)]
TOL = 28
RAIL_LOGO_LEFT = 18   # (76 - 40) / 2
RAIL_LOGO_TOP = 14


def load(path):
    raw = subprocess.run(["magick", path, "-depth", "8", "rgb:-"], capture_output=True, check=True).stdout
    meta = subprocess.run(["magick", "identify", "-format", "%w %h", path],
                          capture_output=True, text=True, check=True).stdout.split()
    return raw, int(meta[0]), int(meta[1])


def find_logo(data, w, h):
    best = None
    seen = bytearray(w * h)
    for y in range(h):
        for x in range(w):
            i = y * w + x
            if seen[i]:
                continue
            r, g, b = data[3 * i], data[3 * i + 1], data[3 * i + 2]
            if not any(abs(r - a[0]) <= TOL and abs(g - a[1]) <= TOL and abs(b - a[2]) <= TOL
                       for a in ACCENTS):
                continue
            q = deque([(x, y)])
            seen[i] = 1
            minx = maxx = x
            miny = maxy = y
            count = 0
            while q:
                cx, cy = q.popleft()
                count += 1
                minx, maxx = min(minx, cx), max(maxx, cx)
                miny, maxy = min(miny, cy), max(maxy, cy)
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = cx + dx, cy + dy
                    if 0 <= nx < w and 0 <= ny < h:
                        ni = ny * w + nx
                        if seen[ni]:
                            continue
                        nr, ng, nb = data[3 * ni], data[3 * ni + 1], data[3 * ni + 2]
                        if any(abs(nr - a[0]) <= TOL and abs(ng - a[1]) <= TOL
                               and abs(nb - a[2]) <= TOL for a in ACCENTS):
                            seen[ni] = 1
                            q.append((nx, ny))
            if count > 400 and (best is None or count > best[0]):
                best = (count, minx, miny, maxx, maxy)
    return best


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    titlebar, scale = 30, None
    args = sys.argv[3:]
    for i, a in enumerate(args):
        if a == "--titlebar":
            titlebar = int(args[i + 1])
        elif a == "--scale":
            scale = args[i + 1]

    data, w, h = load(src)
    logo = find_logo(data, w, h)
    if not logo:
        print("логотип не найден", file=sys.stderr)
        return 1
    _, lx0, ly0, lx1, ly1 = logo
    win_x = lx0 - RAIL_LOGO_LEFT
    win_y = ly0 - RAIL_LOGO_TOP - titlebar
    win_w = (lx1 - lx0) * 32  # 40 px логотип -> окно 1280 (32x)
    win_h = int(win_w * 820 / 1280) + titlebar

    x0, y0 = max(0, win_x - 4), max(0, win_y - 4)
    x1, y1 = min(w, win_x + win_w + 4), min(h, win_y + win_h + 4)
    cmd = ["magick", src, "-crop", f"{x1 - x0}x{y1 - y0}+{x0}+{y0}", "+repage"]
    if scale:
        cmd += ["-resize", f"{scale}x"]
    cmd.append(dst)
    subprocess.run(cmd, check=True)
    print(f"{dst}: окно {win_w}x{win_h}+{win_x}+{win_y}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
