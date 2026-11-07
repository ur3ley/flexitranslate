#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Находит окно FlexiTranslate на скриншоте по цвету фона и вырезает его.

Использование:
    ./scripts/crop-window.py <screenshot.png> <out.png> [--scale N] [--pad PX]

Окно ищется как наибольшая связная область пикселей цвета фона окна
(#0e1117, тёмная тема) или #eef1f7 (светлая).
"""
import subprocess
import sys
from collections import deque

TARGETS = [(14, 17, 23), (238, 241, 247)]  # bg тёмной и светлой темы
TOL = 6


def load(path):
    out = subprocess.run(
        ["magick", path, "-depth", "8", "rgb:-"], capture_output=True, check=True
    ).stdout
    meta = subprocess.run(
        ["magick", "identify", "-format", "%w %h", path], capture_output=True, text=True, check=True
    ).stdout.split()
    w, h = int(meta[0]), int(meta[1])
    return out, w, h


def find_window(data, w, h, tol=TOL):
    best = None
    seen = bytearray(w * h)
    for y in range(0, h, 4):
        for x in range(0, w, 4):
            idx = y * w + x
            if seen[idx]:
                continue
            r, g, b = data[3 * idx], data[3 * idx + 1], data[3 * idx + 2]
            if not any(abs(r - t[0]) <= tol and abs(g - t[1]) <= tol and abs(b - t[2]) <= tol
                       for t in TARGETS):
                continue
            # BFS по области близкого цвета
            q = deque([(x, y)])
            seen[idx] = 1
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
                        nidx = ny * w + nx
                        if seen[nidx]:
                            continue
                        nr, ng, nb = data[3 * nidx], data[3 * nidx + 1], data[3 * nidx + 2]
                        if any(abs(nr - t[0]) <= tol and abs(ng - t[1]) <= tol and abs(nb - t[2]) <= tol
                               for t in TARGETS):
                            seen[nidx] = 1
                            q.append((nx, ny))
            area = (maxx - minx) * (maxy - miny)
            if area > 200000 and (best is None or count > best[0]):
                best = (count, minx, miny, maxx, maxy)
    return best


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    scale, pad, color = None, 48, None
    args = sys.argv[3:]
    for i, a in enumerate(args):
        if a == "--scale":
            scale = args[i + 1]
        elif a == "--pad":
            pad = int(args[i + 1])
        elif a == "--color":
            h = args[i + 1].lstrip("#")
            color = (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))

    if color:
        TARGETS.clear()
        TARGETS.append(color)
    data, w, h = load(src)
    found = find_window(data, w, h)
    if not found:
        print("окно не найдено", file=sys.stderr)
        return 1
    count, x0, y0, x1, y1 = found
    x0, y0 = max(0, x0 - pad), max(0, y0 - pad - 30)  # + заголовок окна
    x1, y1 = min(w - 1, x1 + pad), min(h - 1, y1 + pad)
    cw, ch = x1 - x0, y1 - y0
    cmd = ["magick", src, "-crop", f"{cw}x{ch}+{x0}+{y0}", "+repage"]
    if scale:
        cmd += ["-resize", f"{scale}x"]
    cmd.append(dst)
    subprocess.run(cmd, check=True)
    print(f"{dst}: {cw}x{ch}+{x0}+{y0}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
