#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint
"""Generates the Mic Mute feedback sounds from scratch.

Every sample comes from the oscillators, noise and filters below; no
recording is used. Output is deterministic: the noise generator is seeded,
so rerunning the script reproduces the committed files byte for byte.

    python3 Tools/make-mic-sounds.py [output-directory]

Standard library only.
"""

import math
import os
import random
import struct
import sys
import wave

RATE = 44100


def seconds(count):
    return int(round(count * RATE))


def silence(duration):
    return [0.0] * seconds(duration)


def noise(duration, seed):
    rng = random.Random(seed)
    return [rng.uniform(-1.0, 1.0) for _ in range(seconds(duration))]


def mix(*layers):
    length = max(len(layer) for layer in layers)
    out = [0.0] * length
    for layer in layers:
        for i, value in enumerate(layer):
            out[i] += value
    return out


def delay(signal, duration):
    return silence(duration) + signal


def scale(signal, gain):
    return [value * gain for value in signal]


def decay(signal, attack, tau):
    """Linear attack, then exponential decay with time constant `tau` seconds."""
    attack_samples = max(1, seconds(attack))
    out = []
    for i, value in enumerate(signal):
        if i < attack_samples:
            out.append(value * i / attack_samples)
        else:
            out.append(value * math.exp(-(i - attack_samples) / (tau * RATE)))
    return out


def biquad(signal, b0, b1, b2, a1, a2):
    x1 = x2 = y1 = y2 = 0.0
    out = []
    for x in signal:
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1 = x1, x
        y2, y1 = y1, y
        out.append(y)
    return out


def _coefficients(frequency, q):
    w = 2 * math.pi * frequency / RATE
    return math.cos(w), math.sin(w) / (2 * q)


def bandpass(signal, frequency, q):
    cos_w, alpha = _coefficients(frequency, q)
    a0 = 1 + alpha
    return biquad(signal, alpha / a0, 0.0, -alpha / a0, -2 * cos_w / a0, (1 - alpha) / a0)


def highpass(signal, frequency, q=0.707):
    cos_w, alpha = _coefficients(frequency, q)
    a0 = 1 + alpha
    return biquad(signal, (1 + cos_w) / 2 / a0, -(1 + cos_w) / a0, (1 + cos_w) / 2 / a0,
                  -2 * cos_w / a0, (1 - alpha) / a0)


def lowpass(signal, frequency, q=0.707):
    cos_w, alpha = _coefficients(frequency, q)
    a0 = 1 + alpha
    return biquad(signal, (1 - cos_w) / 2 / a0, (1 - cos_w) / a0, (1 - cos_w) / 2 / a0,
                  -2 * cos_w / a0, (1 - alpha) / a0)


def gliding_tone(duration, start, end, glide_tau, phase=0.0):
    """Sine whose pitch moves from `start` toward `end` exponentially."""
    out = []
    for i in range(seconds(duration)):
        t = i / RATE
        frequency = end + (start - end) * math.exp(-t / glide_tau)
        phase += 2 * math.pi * frequency / RATE
        out.append(math.sin(phase))
    return out


def tone(duration, frequency):
    return gliding_tone(duration, frequency, frequency, 1.0)


def normalize(signal, peak):
    top = max(abs(value) for value in signal)
    return [value * peak / top for value in signal]


def fade_out(signal, duration):
    count = seconds(duration)
    out = list(signal)
    for i in range(count):
        out[len(out) - count + i] *= 1 - i / count
    return out


def trim(signal, duration):
    return signal[:seconds(duration)]


def mute_bop():
    """Soft wooden bop: a low tone that settles upward in pitch and dies fast."""
    length = 0.067
    body = decay(gliding_tone(length, 480, 630, 0.008), 0.0015, 0.012)
    ring = scale(decay(gliding_tone(length, 600, 630, 0.01, phase=1.0), 0.004, 0.035), 0.025)
    partials = mix(
        scale(decay(tone(length, 1075), 0.001, 0.006), 0.18),
        scale(decay(tone(length, 2140), 0.0008, 0.004), 0.10),
        scale(decay(tone(length, 2960), 0.0006, 0.003), 0.06),
    )
    knock = scale(decay(lowpass(noise(length, 11), 9000), 0.0003, 0.003), 0.06)
    return fade_out(normalize(mix(body, ring, partials, knock), 0.32), 0.006)


def unmute_click():
    """Crisp switch click: a bright tick ringing near 3.4 kHz."""
    length = 0.059
    onset = 0.007
    tick = decay(highpass(noise(0.004, 21), 1500), 0.0002, 0.0007)
    ring = scale(decay(bandpass(noise(0.004, 22), 3400, 18), 0.0002, 0.003), 9.0)
    tail = mix(
        scale(decay(bandpass(noise(length, 23), 3500, 3), 0.002, 0.03), 0.10),
        scale(decay(highpass(noise(length, 25), 1200), 0.002, 0.02), 0.04),
    )
    thump = scale(decay(tone(0.035, 32), 0.008, 0.01), 0.06)
    lead_in = scale(decay(highpass(noise(0.004, 24), 2500), 0.003, 0.0008), 0.08)
    body = mix(delay(tick, onset), delay(ring, onset), delay(tail, onset), delay(thump, onset + 0.016),
               delay(lead_in, onset - 0.004))
    return fade_out(normalize(trim(body, length), 0.7), 0.006)


def mode_switch_snick():
    """Latch snick: a faint catch, then a bright snap over a short low rattle."""
    length = 0.094
    catch_at, snap_at = 0.010, 0.022
    catch = scale(decay(bandpass(noise(0.008, 31), 2700, 2), 0.0005, 0.0025), 0.12)
    snap = decay(highpass(noise(0.008, 32), 4000), 0.0002, 0.0015)
    body = scale(mix(
        decay(bandpass(noise(0.07, 33), 620, 4), 0.0005, 0.006),
        scale(decay(bandpass(noise(0.07, 34), 850, 5), 0.0005, 0.004), 0.7),
    ), 2.0)
    rattle = scale(decay(bandpass(noise(0.07, 35), 380, 3), 0.004, 0.025), 0.35)
    friction = scale(decay(bandpass(noise(length, 36), 3500, 0.6), 0.008, 0.06), 0.012)
    sound = mix(delay(catch, catch_at), delay(snap, snap_at), delay(body, snap_at + 0.0005),
                delay(rattle, snap_at + 0.003), friction)
    return fade_out(normalize(trim(sound, length), 0.4), 0.01)


SOUNDS = {
    "mic-mute.wav": mute_bop,
    "mic-unmute.wav": unmute_click,
    "mic-mode-switch.wav": mode_switch_snick,
}


def write(path, signal):
    frames = b"".join(struct.pack("<h", max(-32767, min(32767, int(round(v * 32767))))) for v in signal)
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(frames)


def main():
    directory = sys.argv[1] if len(sys.argv) > 1 else "Resources/Sounds"
    os.makedirs(directory, exist_ok=True)
    for name, make in SOUNDS.items():
        write(os.path.join(directory, name), make())


if __name__ == "__main__":
    main()
