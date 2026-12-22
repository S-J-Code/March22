#!/usr/bin/env python3
"""Процедурная генерация хоррор-пакета SFX для «March22» (ВАЖНО: ТОЛЬКО «March22»).

Вывод: res://assets/sfx/<группа>/<id>_<NN>.wav + отчёт tools/sfx_manifest.json.
Запреты из ТЗ: никакой музыки, мелодий и узнаваемых слов — только шум, щелчки,
скрипы, шёпот-как-дыхание и низы.

  python tools/gen_sfx_horror.py          # сгенерировать всё
  python tools/gen_sfx_horror.py --only phantom_drag,drip

Всё, что вышло за диапазон длительности или пика (-3.5..-2.5 dBFS),
перегенерируется автоматически (новый seed) и об этом печатается предупреждение.
"""

import json
import os
import sys
import zlib

sys.dont_write_bytecode = True  # не гадить __pycache__ в tools/

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import synthlib as S  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
SFX_ROOT = os.path.join(ROOT, "assets", "sfx")
MANIFEST = os.path.join(ROOT, "tools", "sfx_manifest.json")

SR_LOW = 22050
SR_HIGH = 44100
PEAK_LO = -3.5
PEAK_HI = -2.5

# ─── Реестр звуков ────────────────────────────────────────────
# (group, id, variants, dur_min, dur_max, loop, sample_rate)
SPECS = [
	# ── monsters / cave_mite (22050 Гц) ──
	("monsters", "mite_skitter", 4, 0.20, 0.35, False, SR_LOW),
	("monsters", "mite_chirp", 3, 0.15, 0.30, False, SR_LOW),
	("monsters", "mite_bite", 2, 0.15, 0.15, False, SR_LOW),
	# ── monsters / cave_bat (22050 Гц) ──
	("monsters", "bat_flutter", 4, 0.40, 0.70, False, SR_LOW),
	("monsters", "bat_squeak", 4, 0.10, 0.25, False, SR_LOW),
	("monsters", "bat_echo_click", 3, 0.10, 0.10, False, SR_LOW),
	("monsters", "bat_dive", 2, 0.50, 0.50, False, SR_LOW),
	# ── monsters / player_zombie (22050 Гц, дыхание 44100) ──
	("monsters", "zombie_moan", 3, 1.50, 2.50, False, SR_HIGH),
	("monsters", "zombie_shuffle", 4, 0.40, 0.40, False, SR_LOW),
	("monsters", "zombie_flashlight_flicker", 3, 0.30, 0.60, False, SR_LOW),
	("monsters", "zombie_death", 2, 1.20, 1.20, False, SR_LOW),
	# ── monsters / pale_crawler (44100 Гц) ──
	("monsters", "crawler_whisper_count", 4, 1.50, 3.00, False, SR_HIGH),
	("monsters", "crawler_finger_twitch", 3, 0.30, 0.60, False, SR_HIGH),
	("monsters", "crawler_scuttle", 4, 0.25, 0.40, False, SR_HIGH),
	("monsters", "crawler_sniff", 3, 0.60, 1.00, False, SR_HIGH),
	("monsters", "crawler_leap_click", 2, 0.15, 0.25, False, SR_HIGH),
	("monsters", "crawler_hiss", 3, 0.40, 0.80, False, SR_HIGH),
	("monsters", "crawler_death_rattle", 2, 1.50, 2.50, False, SR_HIGH),
	# ── ambient (44100 Гц) ──
	("ambient", "amb_tunnel_air", 4, 5.0, 10.0, False, SR_HIGH),
	("ambient", "drip", 6, 0.30, 0.80, False, SR_HIGH),
	("ambient", "rock_creak", 4, 1.00, 2.00, False, SR_HIGH),
	("ambient", "rock_tick", 4, 0.10, 0.10, False, SR_HIGH),
	("ambient", "rock_dust_fall", 3, 0.80, 1.50, False, SR_HIGH),
	("ambient", "distant_rockfall", 3, 2.00, 4.00, False, SR_HIGH),
	# ── phantom (44100 Гц) ──
	("phantom", "phantom_step_behind", 4, 1.50, 2.50, False, SR_HIGH),
	("phantom", "phantom_wall_scratch", 4, 1.50, 3.00, False, SR_HIGH),
	("phantom", "phantom_whisper_count", 4, 2.00, 4.00, False, SR_HIGH),
	("phantom", "phantom_drag", 3, 2.00, 4.00, False, SR_HIGH),
	("phantom", "phantom_echo_answer", 2, 0.50, 0.50, False, SR_HIGH),
	("phantom", "phantom_silence_sting", 2, 0.30, 0.30, False, SR_HIGH),
	("phantom", "horror_stinger_soft", 3, 1.00, 2.00, False, SR_HIGH),
	# ── player (22050 Гц, только недостающие) ──
	("player", "flare_land", 3, 0.30, 0.30, False, SR_LOW),
	("player", "noise_dampener_on", 1, 0.50, 0.50, False, SR_LOW),
]


def base_seed(sound_id: str, variant: int, attempt: int = 0) -> int:
	raw = zlib.crc32(sound_id.encode("utf-8")) & 0x7FFFFFFF
	return (raw + variant * 7919 + attempt * 104729) % 900000000 + 1000


def _jitter(seed: int, dur_min: float, dur_max: float) -> float:
	rng = np.random.default_rng(seed ^ 0x5F3759DF)
	if dur_max <= dur_min:
		return float(dur_min)
	return float(rng.uniform(dur_min, dur_max))


# ═══════════════════════════════════════════════════════════════
#  ГЕНЕРАТОРЫ (возвращают сырой float-массив до normalize)
# ═══════════════════════════════════════════════════════════════
def g_mite_skitter(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	steps = int(rng.integers(13, 21))
	burst = S.bandpass_band(S.white_noise(0.012, sr, seed), sr, 2600.0, 9000.0)
	for i in range(steps):
		pos = int((i / steps) * n * 0.92)
		pos += int(rng.integers(0, max(1, n // 40)))
		a = 0.35 + 0.65 * rng.random()
		if pos + burst.size <= n:
			out[pos:pos + burst.size] += burst * a * S.exp_decay(0.012, sr, 0.004, 0.0005)[:burst.size]
	out = S.highpass(out, sr, 1800.0, 2)
	return out * S.exp_decay(dur, sr, dur * 0.8, 0.004)[:n]


def g_mite_chirp(seed, dur, sr):
	rng = S._rng(seed)
	tone = S.glide_tone(dur, sr, float(rng.uniform(2600, 3200)), float(rng.uniform(1700, 2100)), 0.7)
	tone = tone + 0.35 * S.glide_tone(dur, sr, float(rng.uniform(5200, 5600)), 3400.0, 0.7)
	tone = S.am_mod(tone, float(rng.uniform(38, 56)), 0.55, sr)
	air = S.bandpass_band(S.white_noise(dur, sr, seed + 5), sr, 2200.0, 8000.0) * 0.16
	return (tone * S.adsr_env(tone.size, sr, 0.004, 0.02, 0.45, dur * 0.5) + air * S.exp_decay(dur, sr, dur * 0.5))


def g_mite_bite(seed, dur, sr):
	_ = dur
	n = int(0.15 * sr)
	body = S.glide_tone(0.15, sr, 520.0, 110.0, 0.5) * S.exp_decay(0.15, sr, 0.03, 0.001)
	crunch = S.highpass(S.white_noise(0.15, sr, seed), sr, 1400.0) * S.exp_decay(0.15, sr, 0.018, 0.0005)
	crunch = S.soft_bitcrush(crunch, 5, 0.65)
	return (body * 0.85 + crunch * 0.9)[:n]


def g_bat_flutter(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	t = np.arange(n) / float(sr)
	rate = float(rng.uniform(8.0, 13.0))
	flap = 0.55 + 0.45 * np.abs(np.sin(np.pi * rate * t))
	air = S.bandpass_band(S.white_noise(dur, sr, seed), sr, 240.0, 2800.0)
	air = S.am_mod(air, rate, 0.85, sr, float(rng.uniform(0.0, 1.0)))
	body = S.glide_tone(dur, sr, float(rng.uniform(120, 160)), float(rng.uniform(90, 120)), 1.0) * 0.22
	return (air * flap + body) * S.adsr_env(n, sr, 0.02, 0.05, 0.7, 0.06)


def g_bat_squeak(seed, dur, sr):
	rng = S._rng(seed)
	f0 = float(rng.uniform(2400, 3600))
	tone = S.glide_tone(dur, sr, f0, f0 * float(rng.uniform(0.62, 0.85)), 0.8)
	tone += 0.4 * S.glide_tone(dur, sr, f0 * 2.1, f0 * 1.2, 0.8)
	tone = S.fm_mod(tone, S.glide_tone(dur, sr, 24.0, 46.0), 0.9)
	noise = S.bandpass_band(S.white_noise(dur, sr, seed + 3), sr, 3000.0, 9000.0) * 0.2
	return (tone + noise) * S.adsr_env(len(tone), sr, 0.003, 0.02, 0.5, dur * 0.4)


def g_bat_echo_click(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(0.10 * sr)
	out = np.zeros(n)
	for k, (delay, g) in enumerate([(0.0, 1.0), (0.021, 0.45), (0.037, 0.22), (0.055, 0.12)]):
		pos = int((delay + float(rng.uniform(0.0, 0.004))) * sr)
		click = S.bandpass_band(S.white_noise(0.006, sr, seed + k), sr, 3500.0, 10000.0)
		click *= S.exp_decay(0.006, sr, 0.0012, 0.0001)
		end = min(n, pos + click.size)
		if end > pos:
			out[pos:end] += click[: end - pos] * g
	return out


def g_bat_dive(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	t = np.arange(int(0.5 * sr)) / sr
	f = 900.0 * np.exp(-3.2 * t) + 140.0
	phase = 2.0 * np.pi * np.cumsum(f) / sr
	tone = np.sin(phase) * 0.4
	air = S.bandpass_band(S.white_noise(0.5, sr, seed), sr, 300.0, 4000.0)
	air = S.am_mod(air, 11.0, 0.8, sr) * (t / 0.5)
	whoosh = S.highpass(air, sr, 250.0)
	return (tone * S.exp_decay(0.5, sr, 0.22, 0.002) + whoosh * 0.9)


def g_zombie_moan(seed, dur, sr):
	rng = S._rng(seed)
	t = S.make_time(dur, sr)
	f0 = float(rng.uniform(70.0, 92.0))
	wobble = 1.0 + 0.05 * np.sin(2.0 * np.pi * float(rng.uniform(0.7, 1.4)) * t) + 0.03 * np.sin(2.0 * np.pi * 5.3 * t)
	saw = signal_saw(f0 * wobble, sr)
	voice = S.formant_filter(saw, sr, [520.0, 1010.0, 2380.0], [1.0, 0.55, 0.3], 0.16)
	breath = S.bandpass_band(S.pink_noise(dur, sr, seed), sr, 260.0, 2400.0)
	breath = S.formant_filter(breath, sr, [600.0, 1150.0], [1.0, 0.5], 0.2)
	env = S.adsr_env(voice.size, sr, 0.25, 0.35, 0.62, dur * 0.42)
	return (voice * 0.9 + breath * 0.45) * env


def signal_saw(freq: np.ndarray, sr: int) -> np.ndarray:
	phase = 2.0 * np.pi * np.cumsum(freq) / float(sr)
	return 2.0 * ((phase / (2.0 * np.pi)) % 1.0) - 1.0


def g_zombie_shuffle(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(0.40 * sr)
	out = np.zeros(n)
	for k in range(2):
		pos = int(rng.uniform(0.0, 0.12) * sr) + k * int(0.17 * sr)
		drag = S.lowpass(S.brown_noise(0.19, sr, seed + k), sr, 950.0) * S.exp_decay(0.19, sr, 0.07, 0.012)
		scuff = S.bandpass_band(S.white_noise(0.19, sr, seed + 10 + k), sr, 700.0, 3400.0) * 0.35
		scuff *= S.adsr_env(scuff.size, sr, 0.01, 0.06, 0.5, 0.08)
		end = min(n, pos + drag.size)
		if end > pos:
			out[pos:end] += (drag + scuff)[: end - pos]
	return S.lowpass(out, sr, 4200.0, 2)


def g_zombie_flashlight_flicker(seed, dur, sr):
	rng = S._rng(seed)
	out = np.zeros(S.n_samples(dur, sr))
	click = S.bandpass_band(S.white_noise(0.008, sr, seed), sr, 900.0, 6000.0) * S.exp_decay(0.008, sr, 0.0018, 0.0001)
	bursts = int(rng.integers(3, 7))
	for i in range(bursts):
		pos = int(rng.uniform(0.02, max(0.05, dur - 0.05)) * sr)
		end = min(out.size, pos + click.size)
		if end > pos:
			out[pos:end] += click[: end - pos] * float(rng.uniform(0.3, 1.0))
	hum = S.glide_tone(dur, sr, 118.0, 96.0) * 0.18 * S.adsr_env(out.size, sr, 0.02, 0.1, 0.5, 0.08)
	return out + hum


def g_zombie_death(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(1.2 * sr)
	t = np.arange(n) / sr
	f = 96.0 * np.exp(-2.1 * t) + 34.0
	saw = signal_saw(f, sr)
	voice = S.formant_filter(saw, sr, [430.0, 940.0, 2100.0], [1.0, 0.5, 0.25], 0.15)
	gurgle = S.lowpass(S.brown_noise(1.2, sr, seed), sr, 800.0) * 0.6
	gurgle = S.am_mod(gurgle, 7.5, 0.7, sr)
	thud = np.zeros(n)
	pos = int(0.55 * sr)
	imp = S.lowpass(S.white_noise(0.2, sr, seed + 9), sr, 420.0) * S.exp_decay(0.2, sr, 0.05, 0.002)
	thud[pos:pos + imp.size] += imp[: n - pos]
	return (voice * S.exp_decay(1.2, sr, 0.35, 0.01) + gurgle * S.exp_decay(1.2, sr, 0.4, 0.02) + thud * 0.9)


def _whisper_burst(dur, sr, seed, f_lo=420.0, f_hi=2400.0):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	air = S.white_noise(dur, sr, seed)
	air = S.formant_filter(air, sr, [rng.uniform(480, 700), rng.uniform(1100, 1500), rng.uniform(2300, 2900)], [1.0, 0.6, 0.35], 0.22)
	# Артикуляция без слов: пачки слогов разной длины с провалами.
	syl = np.zeros(n)
	pos = 0
	while pos < n:
		length = int(rng.uniform(0.05, 0.16) * sr)
		gap = int(rng.uniform(0.02, 0.09) * sr)
		end = min(n, pos + length)
		if end > pos:
			piece = air[pos:end] * S.adsr_env(end - pos, sr, 0.01, 0.02, 0.7, 0.02)
			syl[pos:end] += piece
		pos = end + gap
	return S.bandpass_band(syl, sr, f_lo, f_hi)


def g_crawler_whisper_count(seed, dur, sr):
	rng = S._rng(seed)
	out = _whisper_burst(dur, sr, seed) * 0.9
	# Счёт «на вдохе»: несколько коротких мягких импульсов дыхания между слогами.
	puff = S.bandpass_band(S.white_noise(0.06, sr, seed + 41), sr, 300.0, 1800.0) * S.exp_decay(0.06, sr, 0.02, 0.004)
	count = int(rng.integers(3, 6))
	out = S.add_pulses(out, sr, puff, count, rng, 0.5)
	return out * S.adsr_env(out.size, sr, 0.05, 0.1, 0.9, 0.15)


def g_crawler_finger_twitch(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	tick = S.bandpass_band(S.white_noise(0.008, sr, seed), sr, 2000.0, 9000.0) * S.exp_decay(0.008, sr, 0.0016, 0.0001)
	count = int(rng.integers(4, 8))
	for i in range(count):
		pos = int((i / count) * n * 0.9 + rng.uniform(0.0, 0.01) * sr)
		end = min(n, pos + tick.size)
		if end > pos:
			out[pos:end] += tick[: end - pos] * float(rng.uniform(0.25, 0.9))
	crackle = S.brown_noise(dur, sr, seed + 5) * 0.25
	return S.highpass(out, sr, 1400.0, 2) + S.lowpass(crackle, sr, 900.0)


def g_crawler_scuttle(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	scrape = S.bandpass_band(S.white_noise(0.015, sr, seed), sr, 3000.0, 10000.0) * S.exp_decay(0.015, sr, 0.003, 0.0004)
	count = int(rng.integers(10, 16))
	for i in range(count):
		pos = int((i / count) * n * 0.94 + rng.uniform(0.0, 0.004) * sr)
		amp = float(rng.uniform(0.35, 1.0))
		end = min(n, pos + scrape.size)
		if end > pos:
			out[pos:end] += scrape[: end - pos] * amp
	skitter = S.bandpass_band(S.white_noise(dur, sr, seed + 7), sr, 4200.0, 12000.0) * 0.16
	return out + skitter


def g_crawler_sniff(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	inhale_len = int(rng.uniform(0.16, 0.24) * sr)
	inhale = S.bandpass_band(S.white_noise(inhale_len / sr, sr, seed), sr, 480.0, 3200.0)
	inhale = S.formant_filter(inhale, sr, [520.0, 1300.0], [1.0, 0.4], 0.25)
	for k in range(int(rng.integers(2, 4))):
		pos = int(k * inhale_len * 1.25 + rng.uniform(0.0, 0.03) * sr)
		env = S.adsr_env(inhale.size, sr, 0.06, 0.05, 0.6, 0.05)
		end = min(n, pos + inhale.size)
		if end > pos:
			out[pos:end] += (inhale * env)[: end - pos] * float(rng.uniform(0.6, 1.0))
	air = S.lowpass(S.pink_noise(dur, sr, seed + 2), sr, 1400.0) * 0.12
	return out + air


def g_crawler_leap_click(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	claw = S.bandpass_band(S.white_noise(0.02, sr, seed), sr, 1800.0, 8000.0) * S.exp_decay(0.02, sr, 0.004, 0.0002)
	claw = S.soft_bitcrush(claw, 6, 0.4)
	out[: min(n, claw.size)] += claw[: n]
	pos = int((dur * rng.uniform(0.45, 0.6)) * sr)
	thump = S.lowpass(S.white_noise(0.05, sr, seed + 1), sr, 300.0) * S.exp_decay(0.05, sr, 0.012, 0.001)
	end = min(n, pos + thump.size)
	if end > pos:
		out[pos:end] += thump[: end - pos] * 0.8
	return out


def g_crawler_hiss(seed, dur, sr):
	rng = S._rng(seed)
	air = S.white_noise(dur, sr, seed)
	hiss = S.bandpass_band(air, sr, 2400.0, 9000.0)
	hiss = S.am_mod(hiss, float(rng.uniform(9.0, 16.0)), 0.35, sr)
	low = S.bandpass_band(air, sr, 260.0, 900.0) * 0.25
	env = S.adsr_env(hiss.size, sr, 0.03, dur * 0.2, 0.85, dur * 0.4)
	return (hiss + low) * env


def g_crawler_death_rattle(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	rattle = S.bandpass_band(S.white_noise(0.02, sr, seed), sr, 1200.0, 6000.0) * S.exp_decay(0.02, sr, 0.004, 0.0003)
	count = int(n / sr * 26)
	for i in range(count):
		pos = int((i / count) * n * (0.55 + 0.45 * rng.random()))
		amp = float((1.0 - i / max(1, count)) * rng.uniform(0.3, 1.0))
		end = min(n, pos + rattle.size)
		if end > pos:
			out[pos:end] += rattle[: end - pos] * amp
	# Последний вздох: низкий выдох с проваливающейся высотой.
	pos = int(0.15 * sr)
	exhale_len = int(dur * 0.7 * sr)
	exhale = S.glide_tone(exhale_len / sr, sr, 190.0, 70.0, 0.6)
	exhale = exhale * S.adsr_env(exhale.size, sr, 0.05, 0.2, 0.5, exhale_len / sr * 0.5)
	air = S.lowpass(S.pink_noise(exhale_len / sr, sr, seed + 3), sr, 900.0) * 0.4
	end = min(n, pos + exhale_len)
	if end > pos:
		out[pos:end] += (exhale * 0.5 + air)[: end - pos]
	return out


def g_amb_tunnel_air(seed, dur, sr):
	"""Тяга в проходе, с мягкими отражениями и меняющимся просветом щели."""
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	t = np.linspace(0, 1, n)
	f = np.fft.rfftfreq(n, 1 / sr)

	def band(center, width):
		# Независимые полосы турбулентности, ширина в октавах.
		shape = np.exp(-0.5 * (np.log2(np.maximum(f, 1) / center) / width) ** 2)
		noise = np.fft.irfft(np.fft.rfft(rng.standard_normal(n)) * shape, n)
		return noise / noise.std()

	def drift(points):
		x = t * (points - 1)
		return np.interp(x - np.sin(2 * np.pi * x) / (2 * np.pi),
			np.arange(points), rng.uniform(0.4, 1, points))

	throat = rng.uniform(320, 570)
	swell = drift(5)
	air = 0.68 * band(rng.uniform(130, 215), 0.65) + 0.44 * band(410, 0.75)
	air += 0.36 * ((1 - swell) * band(throat, 0.12) + swell * band(throat * 1.25, 0.15))
	air += drift(13) * (0.22 * band(1050, 0.58) + 0.065 * band(2450, 0.42))
	air *= np.sin(np.pi * t) ** 2 * swell * (0.65 + 0.35 * drift(24))
	for delay, gain in [(0.053, 0.23), (0.117, 0.14), (0.193, 0.08)]:
		k = int(delay * sr)
		air[k:] += air[:-k] * gain
	return S.normalize_peak(air * np.minimum(1, (1 - t) * 12) ** 2, -3.0)


def g_drip(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	pos = int(rng.uniform(0.0, 0.08) * sr)
	f0 = float(rng.uniform(1500, 2400))
	drop_len = int(0.05 * sr)
	tone = S.glide_tone(drop_len / sr, sr, f0, f0 * 0.55, 0.5) * S.exp_decay(drop_len / sr, sr, 0.012, 0.0008)
	end = min(n, pos + drop_len)
	if end > pos:
		out[pos:end] += tone[: end - pos]
	# Второй, более тихий отскок капли.
	pos2 = int((pos / sr + rng.uniform(0.12, 0.3)) * sr)
	if pos2 + drop_len < n:
		out[pos2:pos2 + drop_len] += tone * 0.35
	wet = S.bandpass_band(S.white_noise(dur, sr, seed + 1), sr, 900.0, 3500.0) * 0.06
	out += wet * S.exp_decay(dur, sr, 0.15, 0.01)
	return S.reverb(out, sr, 0.35, 0.5)


def g_rock_creak(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	base = S.brown_noise(dur, sr, seed)
	creak = S.bandpass_band(base, sr, 140.0, 900.0)
	# Трение «зубцами»: медленная случайная модуляция амплитуды.
	t = np.arange(n) / float(sr)
	rate = float(rng.uniform(7.0, 14.0))
	grind = 0.35 + 0.65 * np.abs(np.sin(2.0 * np.pi * rate * t + rng.uniform(0, 3.0)))
	rough = S.soft_bitcrush(creak * grind, 5, 0.45)
	env = S.adsr_env(n, sr, dur * 0.2, dur * 0.25, 0.7, dur * 0.45)
	return rough * env


def g_rock_tick(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(0.10 * sr)
	tick = S.bandpass_band(S.white_noise(0.006, sr, seed), sr, float(rng.uniform(1800, 3200)), 9000.0)
	tick *= S.exp_decay(0.006, sr, 0.0012, 0.0001)
	out = np.zeros(n)
	out[: min(n, tick.size)] += tick[: n]
	pos = int(rng.uniform(0.02, 0.06) * sr)
	second = tick * rng.uniform(0.2, 0.5)
	end = min(n, pos + second.size)
	if end > pos:
		out[pos:end] += second[: end - pos]
	return out


def g_rock_dust_fall(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	grains = S.bandpass_band(S.white_noise(0.01, sr, seed), sr, 2200.0, 8000.0) * S.exp_decay(0.01, sr, 0.002, 0.0002)
	out = S.add_pulses(np.zeros(n), sr, grains, int(rng.integers(30, 60)), rng, 0.5)
	body = S.lowpass(S.pink_noise(dur, sr, seed + 3), sr, 1200.0) * 0.35
	out += body * S.adsr_env(n, sr, 0.05, 0.2, 0.6, dur * 0.5)
	return out


def g_distant_rockfall(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	rumble = S.lowpass(S.brown_noise(dur, sr, seed), sr, 320.0, 2) * 1.0
	rumble *= S.adsr_env(n, sr, 0.08, dur * 0.2, 0.55, dur * 0.6)
	debris = S.add_pulses(np.zeros(n), sr,
		S.bandpass_band(S.white_noise(0.02, sr, seed), sr, 700.0, 4000.0) * S.exp_decay(0.02, sr, 0.005, 0.0003),
		int(rng.integers(18, 34)), rng, 0.35)
	return S.reverb(rumble + debris * 0.8, sr, 0.4, 0.55)


def g_phantom_step_behind(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	steps = int(rng.integers(4, 6))
	gap = (dur * 0.85) / steps
	for i in range(steps):
		pos = int((0.05 + i * gap + rng.uniform(-0.02, 0.02)) * sr)
		body = S.lowpass(S.white_noise(0.12, sr, seed + i), sr, 420.0) * S.exp_decay(0.12, sr, 0.045, 0.003)
		body += S.lowpass(S.brown_noise(0.12, sr, seed + 20 + i), sr, 180.0) * S.exp_decay(0.12, sr, 0.06, 0.003)
		amp = 0.55 + 0.45 * (i / steps)
		end = min(n, pos + body.size)
		if end > pos:
			out[pos:end] += body[: end - pos] * amp
	whisper = S.bandpass_band(S.white_noise(dur, sr, seed + 99), sr, 1500.0, 3800.0) * 0.05
	return S.reverb(out + whisper, sr, 0.4, 0.5)


def g_phantom_wall_scratch(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	out = np.zeros(n)
	scratches = int(rng.integers(4, 8))
	for i in range(scratches):
		length = float(rng.uniform(0.10, 0.30))
		pos = int((i / scratches) * dur * 0.88 * sr + rng.uniform(0.0, 0.05) * sr)
		f0 = float(rng.uniform(1800, 3400))
		sc = S.glide_tone(length, sr, f0, f0 * float(rng.uniform(0.5, 1.4)), 0.6)
		sc += S.bandpass_band(S.white_noise(length, sr, seed + i), sr, 2500.0, 9000.0)
		sc = S.soft_bitcrush(sc, 6, 0.35)
		sc *= S.adsr_env(sc.size, sr, 0.01, 0.03, 0.6, length * 0.6)
		end = min(n, pos + sc.size)
		if end > pos:
			out[pos:end] += sc[: end - pos] * float(rng.uniform(0.4, 0.95))
	return S.reverb(out, sr, 0.3, 0.45)


def g_phantom_whisper_count(seed, dur, sr):
	rng = S._rng(seed)
	voice = _whisper_burst(dur, sr, seed, 380.0, 2600.0) * 0.85
	# «Счёт» — череда коротких слогов с тихими паузами и провалом в конце.
	puff = S.bandpass_band(S.white_noise(0.05, sr, seed + 5), sr, 260.0, 1900.0) * S.exp_decay(0.05, sr, 0.018, 0.004)
	voice = S.add_pulses(voice, sr, puff, int(rng.integers(2, 5)), rng, 0.45)
	env = S.adsr_env(voice.size, sr, 0.08, 0.2, 0.8, 0.25)
	return S.reverb(voice * env, sr, 0.45, 0.55)


def g_phantom_drag(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	t = np.arange(n) / float(sr)
	drag = S.bandpass_band(S.brown_noise(dur, sr, seed), sr, 120.0, 1200.0)
	grind = 0.5 + 0.5 * np.abs(np.sin(2.0 * np.pi * float(rng.uniform(3.0, 6.0)) * t))
	drag *= grind
	env = S.adsr_env(n, sr, dur * 0.15, dur * 0.2, 0.75, dur * 0.4)
	scrape = S.add_pulses(np.zeros(n), sr,
		S.bandpass_band(S.white_noise(0.02, sr, seed + 2), sr, 1800.0, 6000.0) * S.exp_decay(0.02, sr, 0.005, 0.0003),
		int(rng.integers(10, 20)), rng, 0.25)
	return S.reverb(drag * env + scrape, sr, 0.35, 0.5)


def g_phantom_echo_answer(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(0.5 * sr)
	call = S.glide_tone(0.18, sr, float(rng.uniform(520, 700)), float(rng.uniform(380, 470)), 0.7)
	call = S.formant_filter(call, sr, [600.0, 1400.0], [1.0, 0.4], 0.3)
	call *= S.adsr_env(call.size, sr, 0.02, 0.04, 0.5, 0.09)
	out = np.zeros(n)
	out[: call.size] += call
	for k, (delay, g) in enumerate([(0.14, 0.45), (0.27, 0.2)]):
		pos = int(delay * sr)
		echo = S.pitch_shift(call, -2.0 * (k + 1)) * g
		end = min(n, pos + echo.size)
		if end > pos:
			out[pos:end] += echo[: end - pos]
	air = S.bandpass_band(S.white_noise(0.5, sr, seed + 3), sr, 900.0, 3600.0) * 0.05
	return S.reverb(out + air, sr, 0.5, 0.6)


def g_phantom_silence_sting(seed, dur, sr):
	_ = dur
	_ = seed
	n = int(0.30 * sr)
	t = np.arange(n) / sr
	# Обрыв воздуха: узкая полоса, уходящая в ноль, плюс почти неслышный саб.
	air = S.bandpass_band(S.white_noise(0.30, sr, seed + 1), sr, 300.0, 1600.0)
	air *= np.exp(-t / 0.05)
	sub = np.sin(2.0 * np.pi * 42.0 * t) * np.exp(-t / 0.06) * 0.35
	return air * 0.9 + sub


def g_horror_stinger_soft(seed, dur, sr):
	rng = S._rng(seed)
	n = S.n_samples(dur, sr)
	t = np.arange(n) / float(sr)
	# Диссонансный кластер низких тонов без мелодии + обратный «вдох» в конце.
	cluster = np.zeros(n)
	base = float(rng.uniform(56.0, 72.0))
	for mult, g in [(1.0, 1.0), (1.414, 0.6), (1.93, 0.45), (2.71, 0.3)]:
		cluster += np.sin(2.0 * np.pi * base * mult * t + rng.uniform(0, 6.28)) * g
	cluster = S.lowpass(cluster, sr, 640.0, 2)
	swell = np.clip(t / (dur * 0.65), 0.0, 1.0) ** 1.6
	tail = np.clip((dur - t) / (dur * 0.35), 0.0, 1.0)
	riser = S.bandpass_band(S.white_noise(dur, sr, seed + 2), sr, 400.0, 5000.0) * 0.18
	riser *= np.clip(t / max(dur, 1e-6), 0.0, 1.0) ** 2.2
	return S.reverb(cluster * swell * tail + riser, sr, 0.45, 0.55)


def g_flare_land(seed, dur, sr):
	_ = dur
	rng = S._rng(seed)
	n = int(0.30 * sr)
	out = np.zeros(n)
	pos = int(rng.uniform(0.0, 0.03) * sr)
	impact = S.lowpass(S.white_noise(0.06, sr, seed), sr, 900.0) * S.exp_decay(0.06, sr, 0.015, 0.0008)
	end = min(n, pos + impact.size)
	if end > pos:
		out[pos:end] += impact[: end - pos]
	fizz_len = 0.24
	burn = S.bandpass_band(S.white_noise(fizz_len, sr, seed + 2), sr, 1200.0, 5200.0)
	burn = S.am_mod(burn, 22.0, 0.6, sr)
	burn *= S.exp_decay(fizz_len, sr, 0.09, 0.01) * 0.55
	start = pos + int(0.01 * sr)
	end = min(n, start + burn.size)
	if end > start:
		out[start:end] += burn[: end - start]
	return out


def g_noise_dampener_on(seed, dur, sr):
	_ = seed
	_ = dur
	n = int(0.50 * sr)
	t = np.arange(n) / sr
	hum = 0.35 * np.sin(2.0 * np.pi * 96.0 * t) + 0.18 * np.sin(2.0 * np.pi * 192.0 * t)
	hum *= np.clip(t / 0.04, 0.0, 1.0) * np.clip((0.5 - t) / 0.18, 0.0, 1.0)
	air = S.bandpass_band(S.white_noise(0.5, sr, 7), sr, 400.0, 2600.0) * 0.18
	air *= np.clip((0.5 - t) / 0.3, 0.0, 1.0) ** 2.0
	click = S.bandpass_band(S.white_noise(0.02, sr, 11), sr, 1500.0, 6000.0) * S.exp_decay(0.02, sr, 0.004, 0.0003)
	out = hum + air
	out[: click.size] += click
	return out


GENERATORS = {
	"mite_skitter": g_mite_skitter,
	"mite_chirp": g_mite_chirp,
	"mite_bite": g_mite_bite,
	"bat_flutter": g_bat_flutter,
	"bat_squeak": g_bat_squeak,
	"bat_echo_click": g_bat_echo_click,
	"bat_dive": g_bat_dive,
	"zombie_moan": g_zombie_moan,
	"zombie_shuffle": g_zombie_shuffle,
	"zombie_flashlight_flicker": g_zombie_flashlight_flicker,
	"zombie_death": g_zombie_death,
	"crawler_whisper_count": g_crawler_whisper_count,
	"crawler_finger_twitch": g_crawler_finger_twitch,
	"crawler_scuttle": g_crawler_scuttle,
	"crawler_sniff": g_crawler_sniff,
	"crawler_leap_click": g_crawler_leap_click,
	"crawler_hiss": g_crawler_hiss,
	"crawler_death_rattle": g_crawler_death_rattle,
	"amb_tunnel_air": g_amb_tunnel_air,
	"drip": g_drip,
	"rock_creak": g_rock_creak,
	"rock_tick": g_rock_tick,
	"rock_dust_fall": g_rock_dust_fall,
	"distant_rockfall": g_distant_rockfall,
	"phantom_step_behind": g_phantom_step_behind,
	"phantom_wall_scratch": g_phantom_wall_scratch,
	"phantom_whisper_count": g_phantom_whisper_count,
	"phantom_drag": g_phantom_drag,
	"phantom_echo_answer": g_phantom_echo_answer,
	"phantom_silence_sting": g_phantom_silence_sting,
	"horror_stinger_soft": g_horror_stinger_soft,
	"flare_land": g_flare_land,
	"noise_dampener_on": g_noise_dampener_on,
}


# ═══════════════════════════════════════════════════════════════
#  Производство + отчёт
# ═══════════════════════════════════════════════════════════════
def render_one(group, sound_id, variant, dur_min, dur_max, loop, sr, attempt=0, want_dur=0.0):
	seed = base_seed(sound_id, variant, attempt)
	want = float(want_dur) if want_dur > 0.0 else _jitter(seed, dur_min, dur_max)
	gen = GENERATORS[sound_id]
	# Генерируем с запасом 8%, чтобы фильтры не «съели» край огибающей.
	raw = gen(seed, want if loop or sound_id == "amb_tunnel_air" else want * 1.08, sr)
	audio = S.finalize(raw, sr, loop=loop)
	# Для лупов держим точное число сэмплов до кроссфейда (иначе длина плывёт).
	def loop_render(n_samples: int) -> np.ndarray:
		return gen(seed, float(n_samples) / float(sr), sr)
	if loop:
		audio = S.resize_loop(audio, sr, want, loop_render)
	else:
		audio = S.fit_duration(audio, sr, want)
	path = os.path.join(SFX_ROOT, group, "%s_%02d.wav" % (sound_id, variant))
	peak_db = S.write_wav(path, audio, sr)
	return path, float(S.wav_duration(path)), peak_db, want


def main() -> int:
	only = None
	args = sys.argv[1:]
	if "--only" in args:
		idx = args.index("--only")
		if idx + 1 < len(args):
			only = {a.strip() for a in args[idx + 1].split(",") if a.strip()}

	manifest = []
	problems = []
	total = 0
	for group, sound_id, variants, dur_min, dur_max, loop, sr in SPECS:
		if only is not None and sound_id not in only:
			continue
		for v in range(1, variants + 1):
			attempt = 0
			strict = abs(dur_max - dur_min) < 1e-6 and not loop
			while True:
				path, dur, peak, _want = render_one(group, sound_id, v, dur_min, dur_max, loop, sr, attempt, dur_min if strict else 0.0)
				ok_dur = (dur_min - 1e-3) <= dur <= (dur_max + 1e-3)
				ok_peak = PEAK_LO <= peak <= PEAK_HI
				if (ok_dur and ok_peak) or attempt >= 4:
					break
				problems.append("%s_%02d: dur=%.3f peak=%.2f -> regen" % (sound_id, v, dur, peak))
				attempt += 1
			manifest.append({
				"id": sound_id,
				"group": group,
				"variant": v,
				"file": "res://assets/sfx/%s/%s" % (group, os.path.basename(path)),
				"duration": round(dur, 4),
				"sample_rate": sr,
				"loop": bool(loop),
				"peak_db": round(peak, 2),
			})
			total += 1

	# Отчёт: сортировка по id/варианту, служебные поля для тестов.
	manifest.sort(key=lambda e: (e["id"], e["variant"]))
	ids: dict = {}
	for e in manifest:
		ids.setdefault(e["id"], {"group": e["group"], "variants": 0, "sample_rate": e["sample_rate"],
			"loop": e["loop"], "duration": e["duration"]})
		ids[e["id"]]["variants"] += 1
	report = {
		"generated_by": "tools/gen_sfx_horror.py",
		"project": "March22",
		"peak_target_db": S.TARGET_PEAK_DB,
		"peak_range_db": [PEAK_LO, PEAK_HI],
		"sounds": ids,
		"files": manifest,
		"regenerated": problems,
	}
	os.makedirs(os.path.dirname(MANIFEST), exist_ok=True)
	with open(MANIFEST, "w", encoding="utf-8") as f:
		json.dump(report, f, ensure_ascii=False, indent="\t")
		f.write("\n")

	# ─── Таблица ───
	print("%-28s %-9s %5s %7s %7s %6s %7s" % ("ID", "GROUP", "VAR", "MIN_S", "MAX_S", "SR", "PEAK"))
	by_id: dict = {}
	for e in manifest:
		by_id.setdefault(e["id"], []).append(e)
	bad = 0
	for sid in sorted(by_id):
		rows = by_id[sid]
		durs = [r["duration"] for r in rows]
		peaks = [r["peak_db"] for r in rows]
		print("%-28s %-9s %5d %7.3f %7.3f %6d %7.2f" % (
			sid, rows[0]["group"], len(rows), min(durs), max(durs), rows[0]["sample_rate"], min(peaks)))
	dur_viol = [e for e in manifest if not (e["peak_db"] <= PEAK_HI and e["peak_db"] >= PEAK_LO)]
	if dur_viol:
		bad = len(dur_viol)
		for e in dur_viol:
			print("  !! вне диапазона пика: %s peak=%.2f" % (e["file"], e["peak_db"]))
	print("Готово: %d файлов, %d id, проблем: %d" % (total, len(by_id), bad))
	if problems:
		print("Перегенерировано: %d" % len(problems))
	return 0 if bad == 0 else 1


if __name__ == "__main__":
	sys.exit(main())
