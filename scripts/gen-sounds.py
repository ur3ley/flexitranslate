#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate the dictation feedback sounds (assets/sounds/*.wav).

Two short cues, both 90 ms, 44.1 kHz, 16-bit mono with a soft attack and
release so they do not click:

    rec-start.wav  660 Hz  (higher, "recording is on")
    rec-stop.wav   440 Hz  (lower, "recording ended")

Deterministic — rerunning rewrites byte-identical files, so the WAVs can live
in the repository without drifting. Nothing but the standard library.

    python3 scripts/gen-sounds.py            # write assets/sounds/
    python3 scripts/gen-sounds.py --check     # compare without writing
"""

import argparse
import math
import pathlib
import struct
import wave

SAMPLE_RATE = 44100
DURATION_MS = 90
ATTACK_MS = 12
RELEASE_MS = 30
AMPLITUDE = 0.35  # ~-9 dBFS: audible but not harsh at feedback volume 1.0

SOUNDS = [
    ("rec-start.wav", 660.0),
    ("rec-stop.wav", 440.0),
]


def envelope(index: int, total: int) -> float:
    """Half-cosine rise, flat body, half-cosine fall (in samples)."""
    attack = int(SAMPLE_RATE * ATTACK_MS / 1000)
    release = int(SAMPLE_RATE * RELEASE_MS / 1000)
    if attack > 0 and index < attack:
        return 0.5 - 0.5 * math.cos(math.pi * index / attack)
    remaining = total - index
    if release > 0 and remaining <= release:
        return 0.5 - 0.5 * math.cos(math.pi * remaining / release)
    return 1.0


def render(frequency: float) -> bytes:
    total = int(SAMPLE_RATE * DURATION_MS / 1000)
    frames = bytearray()
    for index in range(total):
        value = AMPLITUDE * envelope(index, total) * math.sin(
            2.0 * math.pi * frequency * index / SAMPLE_RATE
        )
        frames += struct.pack("<h", int(round(max(-1.0, min(1.0, value)) * 32767)))
    return bytes(frames)


def write_wav(path: pathlib.Path, frames: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(SAMPLE_RATE)
        handle.writeframes(frames)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="assets/sounds", help="output directory")
    parser.add_argument("--check", action="store_true", help="verify, do not write")
    args = parser.parse_args()

    out = pathlib.Path(args.out)
    failures = 0
    for name, frequency in SOUNDS:
        frames = render(frequency)
        path = out / name
        if args.check:
            same = path.exists() and path.read_bytes() == _with_header(frames)
            print(f"{'OK' if same else 'DIFF'}: {path} ({len(frames)} bytes)")
            failures += 0 if same else 1
        else:
            write_wav(path, frames)
            print(f"wrote {path}: {frequency:.0f} Hz, {DURATION_MS} ms, "
                  f"{SAMPLE_RATE} Hz, 16-bit mono, {len(frames)} bytes")
    return 1 if failures else 0


def _with_header(frames: bytes) -> bytes:
    """RIFF/WAVE header as written by the wave module, for --check."""
    byte_rate = SAMPLE_RATE * 2
    header = b"RIFF" + struct.pack("<I", 36 + len(frames)) + b"WAVE"
    header += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, SAMPLE_RATE, byte_rate, 2, 16)
    header += b"data" + struct.pack("<I", len(frames))
    return header + frames


if __name__ == "__main__":
    raise SystemExit(main())
