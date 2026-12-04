#!/usr/bin/env python3
"""Lightweight PipeWire/PulseAudio monitor beat & 8-band energy probe (~31 FPS)."""
import math
import signal
import struct
import subprocess
import sys

SAMPLE_RATE = 8000
FRAME_SAMPLES = 256  # 32 ms per frame (~31.25 Hz)
FRAME_BYTES = FRAME_SAMPLES * 2
FREQS = (65.0, 130.0, 260.0, 520.0, 950.0, 1600.0, 2400.0, 3400.0)


def build_goertzel_coeffs():
    coeffs = []
    for f in FREQS:
        k = round(FRAME_SAMPLES * f / SAMPLE_RATE)
        w = 2.0 * math.pi * k / FRAME_SAMPLES
        coeffs.append(2.0 * math.cos(w))
    return coeffs


def goertzel_mag(samples, coeff):
    q1 = 0.0
    q2 = 0.0
    for s in samples:
        q0 = coeff * q1 - q2 + s
        q2 = q1
        q1 = q0
    mag2 = q1 * q1 + q2 * q2 - q1 * q2 * coeff
    return math.sqrt(max(0.0, mag2)) / (FRAME_SAMPLES * 0.5)


def main():
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    coeffs = build_goertzel_coeffs()
    hann = [0.5 * (1.0 - math.cos(2.0 * math.pi * i / (FRAME_SAMPLES - 1))) for i in range(FRAME_SAMPLES)]

    cmd = [
        "parec",
        "--format=s16le",
        "--channels=1",
        f"--rate={SAMPLE_RATE}",
        "--latency-msec=32",
        "--device=@DEFAULT_MONITOR@",
    ]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    unpack = struct.Struct(f"<{FRAME_SAMPLES}h").unpack

    bass_avg = 0.05
    beat_env = 0.0
    smooth_bands = [0.0] * len(FREQS)
    smooth_rms = 0.0
    agc_peak = 0.12

    try:
        while True:
            buf = proc.stdout.read(FRAME_BYTES)
            if not buf or len(buf) < FRAME_BYTES:
                break
            raw = unpack(buf)

            sum_sq = 0.0
            windowed = [0.0] * FRAME_SAMPLES
            for i in range(FRAME_SAMPLES):
                v = raw[i] / 32768.0
                sum_sq += v * v
                windowed[i] = v * hann[i]

            rms_raw = math.sqrt(sum_sq / FRAME_SAMPLES)
            # Adaptive gain so both quiet acoustic tracks and loud EDM drive clean wave motion
            agc_peak = max(0.04, agc_peak * 0.992, rms_raw)
            rms_norm = min(1.0, (rms_raw / max(0.04, agc_peak)) * 0.95)
            if rms_raw < 0.0015:
                rms_norm = 0.0
            smooth_rms = smooth_rms * 0.55 + rms_norm * 0.45

            bands = []
            scale = max(0.03, agc_peak * 0.65)
            for idx, coeff in enumerate(coeffs):
                m = goertzel_mag(windowed, coeff) / scale
                # Perceptual log compression
                val = min(1.0, math.log1p(m * 2.4) / math.log1p(3.2))
                if rms_raw < 0.0015:
                    val = 0.0
                # Fast attack, smooth release
                prev = smooth_bands[idx]
                smooth = prev * 0.38 + val * 0.62 if val > prev else prev * 0.72 + val * 0.28
                smooth_bands[idx] = smooth
                bands.append(smooth)

            bass_energy = bands[0] * 0.52 + bands[1] * 0.33 + bands[2] * 0.15
            bass_avg = bass_avg * 0.92 + bass_energy * 0.08
            ratio = bass_energy / max(0.05, bass_avg)
            if bass_energy > 0.14 and ratio > 1.24:
                onset = min(1.0, (ratio - 1.15) * 1.45)
                beat_env = max(beat_env * 0.65, onset)
            else:
                beat_env *= 0.80

            parts = [f"{smooth_rms:.3f}", f"{beat_env:.3f}"] + [f"{b:.3f}" for b in smooth_bands]
            sys.stdout.write(",".join(parts) + "\n")
            sys.stdout.flush()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=1)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
