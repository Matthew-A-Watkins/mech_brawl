"""
Synthesizes the game's original sound effects into assets/sfx/ as 16-bit mono WAVs.

    python tools/generate_sfx.py

Everything is generated from code (fixed random seeds), so re-running gives identical
files. Tweak a sound's numbers below, re-run, preview the WAV, then re-upload it to
Roblox and update its id in the config.

    dash_jetpack.wav   - MovementConfig.Feedback.Sounds.DashWhoosh
    sniper_laser.wav   - WeaponConfig.Sounds.Sniper.Fire
    rifle_pulse.wav    - WeaponConfig.Sounds.Rifle.Fire
    pistol_blaster.wav - WeaponConfig.Sounds.Pistol.Fire
"""

import math
import pathlib
import wave

import numpy as np

SR = 44100
OUT_DIR = pathlib.Path(__file__).resolve().parent.parent / "assets" / "sfx"


# ---------------------------------------------------------------------------
# Building blocks
# ---------------------------------------------------------------------------
def timeline(seconds):
    return np.arange(int(seconds * SR)) / SR


def decay(t, tau, start=0.0):
    """Exponential decay starting at `start` (silent before it)."""
    return np.where(t >= start, np.exp(-(t - start) / tau), 0.0)


def attack(t, seconds, start=0.0):
    return np.clip((t - start) / seconds, 0.0, 1.0)


def sweep_phase(t, f_start, f_end, seconds):
    """Phase of an exponential pitch sweep that holds f_end after `seconds`."""
    progress = np.clip(t / seconds, 0.0, 1.0)
    freq = f_start * (f_end / f_start) ** progress
    return 2 * math.pi * np.cumsum(freq) / SR


def svf(x, cutoff, resonance=0.7, mode="low"):
    """Chamberlin state-variable filter with a per-sample cutoff (Hz)."""
    cutoff = np.broadcast_to(np.minimum(cutoff, SR / 6.5), x.shape)
    coeff = 2 * np.sin(np.pi * cutoff / SR)
    damping = 1.0 / max(resonance, 0.5)
    low = band = 0.0
    out = np.empty_like(x)
    for i in range(len(x)):
        f = coeff[i]
        low += f * band
        high = x[i] - low - damping * band
        band += f * high
        out[i] = low if mode == "low" else band if mode == "band" else high
    return out


def echo(x, delay_s, feedback, wet, damping=0.5):
    """Feedback delay with a darkening repeat (one-pole low-pass in the loop)."""
    d = int(delay_s * SR)
    buf = np.zeros(len(x) + d)
    out = np.copy(x)
    lp = 0.0
    for i in range(len(x)):
        delayed = buf[i]
        lp += (delayed - lp) * (1 - damping)
        out[i] = x[i] + wet * lp
        buf[i + d] = x[i] + feedback * lp
    return out


def finish(x, drive=1.0, peak_db=-1.0, fade_s=0.01):
    """Soft-clip (drive is relative to the dry peak), normalise to `peak_db`, fade the tail."""
    x = np.tanh(x / np.max(np.abs(x)) * drive)
    x = x / np.max(np.abs(x)) * 10 ** (peak_db / 20)
    fade = int(fade_s * SR)
    x[-fade:] *= np.linspace(1, 0, fade)
    return x


def write(name, x):
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUT_DIR / name
    data = (np.clip(x, -1, 1) * 32767).astype("<i2")
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes(data.tobytes())
    print(f"{path.relative_to(OUT_DIR.parent.parent)}  {len(x) / SR:.2f}s")


# ---------------------------------------------------------------------------
# Sounds
# ---------------------------------------------------------------------------
def dash_jetpack():
    """Jetpack boost: ignition thump, a roaring thrust burst that opens up and closes, flame crackle."""
    rng = np.random.default_rng(1)
    t = timeline(0.8)
    noise = rng.standard_normal(len(t))

    # Ignition: a low thump with a click on top.
    thump = np.sin(sweep_phase(t, 95, 42, 0.08)) * decay(t, 0.05) * 0.9
    click = svf(noise, 3000, mode="high") * decay(t, 0.004) * 0.6

    # Thrust: noise through a low-pass that snaps open, then slowly closes as the boost fades.
    cutoff = np.where(t < 0.06, 700 + (4200 - 700) * t / 0.06, 4200 * np.exp(-(t - 0.06) / 0.28) + 600)
    envelope = attack(t, 0.012) * np.where(t < 0.18, 1.0, np.exp(-(t - 0.18) / 0.17))
    thrust = svf(noise, cutoff, resonance=1.4) * envelope * 1.1

    # Rumble: dark noise with an uneven flame flutter.
    flutter = 0.65 + 0.35 * np.sin(2 * math.pi * (31 * t + 0.6 * np.sin(2 * math.pi * 3.3 * t)))
    rumble = svf(noise, 170, resonance=0.8) * flutter * attack(t, 0.01) * np.exp(-t / 0.3) * 2.2

    # Crackle: sparse bright pops while the flame is hot.
    pops = (rng.random(len(t)) < 70 / SR) * rng.uniform(0.4, 1.0, len(t))
    crackle = svf(pops * rng.choice([-1, 1], len(t)), 2500, mode="high") * decay(t, 0.15, 0.02) * 2.5

    return finish(thump + click + thrust + rumble + crackle, drive=1.6)


def sniper_laser():
    """Heavy laser: bright crack into a falling, chorused zap, sub boom and a ringing echo tail."""
    rng = np.random.default_rng(2)
    t = timeline(1.2)
    noise = rng.standard_normal(len(t))

    crack = svf(noise, 4000, mode="high") * decay(t, 0.006) * 0.8

    # Main zap: two slightly detuned harmonic sweeps (beating = laser shimmer) with vibrato.
    vibrato = 1 + 0.035 * np.sin(2 * math.pi * 38 * t)
    zap = np.zeros_like(t)
    for f_start, f_end, gain in ((3200, 140, 1.0), (3350, 150, 0.6)):
        phase = sweep_phase(t, f_start, f_end, 0.34) * vibrato
        zap += gain * (np.sin(phase) + 0.45 * np.sin(2 * phase) + 0.25 * np.sin(3 * phase))
    zap *= attack(t, 0.002) * (0.75 * decay(t, 0.11) + 0.25 * decay(t, 0.4)) * 0.55

    boom = np.sin(sweep_phase(t, 75, 36, 0.25)) * decay(t, 0.2) * 1.0

    # High ring that lingers after the zap.
    ring = np.sin(sweep_phase(t, 1900, 1450, 0.6)) * (0.6 + 0.4 * np.sin(2 * math.pi * 11 * t))
    ring *= attack(t, 0.02) * decay(t, 0.3) * 0.12

    dry = crack + zap + boom + ring
    return finish(echo(dry, 0.095, 0.38, 0.4, damping=0.55), drive=1.3)


def rifle_pulse():
    """Pulse rifle: short and punchy so a 600 rpm spray stays clear."""
    rng = np.random.default_rng(3)
    t = timeline(0.42)
    noise = rng.standard_normal(len(t))

    crack = svf(noise, 1800, mode="high") * decay(t, 0.007) * 0.9
    body = np.sin(sweep_phase(t, 165, 68, 0.06)) * decay(t, 0.035) * 1.0
    phase = sweep_phase(t, 1400, 340, 0.06)
    zap = (np.sin(phase) + 0.35 * np.sign(np.sin(phase))) * decay(t, 0.025) * 0.4
    tail = svf(noise, 900) * attack(t, 0.004) * decay(t, 0.08) * 0.9

    return finish(crack + body + zap + tail, drive=1.8)


def pistol_blaster():
    """Retro blaster pistol: snappy, higher-pitched zap."""
    rng = np.random.default_rng(4)
    t = timeline(0.38)
    noise = rng.standard_normal(len(t))

    crack = svf(noise, 2200, mode="high") * decay(t, 0.005) * 0.8
    body = np.sin(sweep_phase(t, 230, 95, 0.05)) * decay(t, 0.028) * 0.9
    phase = sweep_phase(t, 2300, 560, 0.05)
    zap = (np.sin(phase) + 0.5 * np.sign(np.sin(phase))) * decay(t, 0.022) * 0.45
    tail = svf(noise, 1200) * attack(t, 0.003) * decay(t, 0.06) * 0.7

    return finish(crack + body + zap + tail, drive=1.7)


if __name__ == "__main__":
    write("dash_jetpack.wav", dash_jetpack())
    write("sniper_laser.wav", sniper_laser())
    write("rifle_pulse.wav", rifle_pulse())
    write("pistol_blaster.wav", pistol_blaster())
