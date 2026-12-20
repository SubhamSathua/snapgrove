#!/usr/bin/env python3
"""Generate Snapgrove's synthetic UI feedback WAV assets.

Outputs 22,050 Hz, 16-bit mono PCM WAV files into scripts/generated audio by default.
"""

from __future__ import annotations

import argparse
import math
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 22050
MAX_INT16 = 32767


def _write_wav(path: Path, samples: list[float]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        clamped = [max(-1.0, min(1.0, s)) for s in samples]
        pcm = struct.pack("<" + "h" * len(clamped), *(int(s * MAX_INT16) for s in clamped))
        wf.writeframes(pcm)


def _adsr(t: float, duration: float, attack: float = 0.006, decay: float = 0.04) -> float:
    if t < 0 or t > duration:
        return 0.0
    if t < attack:
        return t / attack
    rem = duration - t
    if rem < decay:
        return max(0.0, rem / decay)
    return 1.0


def generate_tag_click() -> list[float]:
    """100 ms upward tactile pop (~1160 Hz -> 1500 Hz, 2205 frames)."""
    n = 2205
    duration = n / SAMPLE_RATE
    samples: list[float] = []
    phase = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        progress = i / max(1, n - 1)
        freq = 1160.0 + (1500.0 - 1160.0) * min(1.0, progress * 1.4)
        phase += 2.0 * math.pi * freq / SAMPLE_RATE
        env = _adsr(t, duration, attack=0.004, decay=0.045) * math.exp(-t * 14.0)
        tone = 0.85 * math.sin(phase) + 0.15 * math.sin(2.0 * phase)
        samples.append(0.42 * env * tone)
    return samples


def generate_move_complete() -> list[float]:
    """225 ms two-tone rising chime (E5 659.25 Hz -> A5 880 Hz, 4961 frames)."""
    n = 4961
    duration = n / SAMPLE_RATE
    split = int(n * 0.42)
    samples: list[float] = []
    phase = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 659.25 if i < split else 880.0
        phase += 2.0 * math.pi * freq / SAMPLE_RATE
        local_t = t if i < split else (i - split) / SAMPLE_RATE
        local_dur = (split / SAMPLE_RATE) if i < split else ((n - split) / SAMPLE_RATE)
        env = _adsr(local_t, local_dur, attack=0.006, decay=0.06) * math.exp(-local_t * 6.5)
        tone = 0.82 * math.sin(phase) + 0.18 * math.sin(2.0 * phase)
        samples.append(0.46 * env * tone)
    return samples


def generate_delete_complete() -> list[float]:
    """250 ms downward two-tone confirmation (C5 523.25 Hz -> F4 349.23 Hz, 5512 frames)."""
    n = 5512
    split = int(n * 0.42)
    samples: list[float] = []
    phase = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        freq = 523.25 if i < split else 349.23
        phase += 2.0 * math.pi * freq / SAMPLE_RATE
        local_t = t if i < split else (i - split) / SAMPLE_RATE
        local_dur = (split / SAMPLE_RATE) if i < split else ((n - split) / SAMPLE_RATE)
        env = _adsr(local_t, local_dur, attack=0.006, decay=0.07) * math.exp(-local_t * 6.0)
        tone = 0.85 * math.sin(phase) + 0.15 * math.sin(2.0 * phase)
        samples.append(0.44 * env * tone)
    return samples


def generate_all_caught_up() -> list[float]:
    """610 ms major arpeggio chime (C5 -> E5 -> G5 -> C6, 13452 frames)."""
    n = 13452
    notes = [
        (0.00, 0.22, 523.25),   # C5
        (0.11, 0.24, 659.25),   # E5
        (0.22, 0.26, 783.99),   # G5
        (0.33, 0.28, 1046.50),  # C6
    ]
    samples = [0.0] * n
    for start_s, dur_s, freq in notes:
        start_idx = int(start_s * SAMPLE_RATE)
        note_len = int(dur_s * SAMPLE_RATE)
        for j in range(note_len):
            idx = start_idx + j
            if idx >= n:
                break
            lt = j / SAMPLE_RATE
            env = _adsr(lt, dur_s, attack=0.008, decay=0.09) * math.exp(-lt * 5.5)
            tone = 0.85 * math.sin(2.0 * math.pi * freq * lt) + 0.15 * math.sin(
                4.0 * math.pi * freq * lt
            )
            samples[idx] += 0.34 * env * tone
    peak = max((abs(s) for s in samples), default=1.0)
    if peak > 0.48:
        scale = 0.48 / peak
        samples = [s * scale for s in samples]
    return samples


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Snapgrove UI sound WAVs.")
    parser.add_argument(
        "--out",
        type=Path,
        default=Path(__file__).resolve().parent / "generated audio",
        help="Output directory (default: 'scripts/generated audio')",
    )
    args = parser.parse_args()

    generators = {
        "tag_click.wav": generate_tag_click,
        "move_complete.wav": generate_move_complete,
        "delete_complete.wav": generate_delete_complete,
        "all_caught_up.wav": generate_all_caught_up,
    }
    for filename, fn in generators.items():
        out_path = args.out / filename
        samples = fn()
        _write_wav(out_path, samples)
        print(f"Generated {out_path} ({len(samples)} frames, {len(samples) / SAMPLE_RATE * 1000:.1f} ms)")


if __name__ == "__main__":
    main()
