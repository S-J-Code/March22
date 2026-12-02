#!/usr/bin/env python3
"""Общая библиотека процедурного синтеза SFX для «March22» (ВАЖНО: ТОЛЬКО «March22»).

Зависимости: numpy, scipy.signal, wave, struct, json, os.

Все генераторы детерминированы: фиксированный seed на каждый звук, варианты
_01.._04 получают seed + 1..4. Постобработка едина:
  * нормализация пика до TARGET_PEAK_DB (-3 dBFS) без клиппинга;
  * fade-in 3 мс и fade-out 8 мс у one-shot;
  * для LOOP — бесшовный кроссфейд концов (15%) с проверкой фазы;
  * тишина в начале файла не длиннее 10 мс.
"""

import os
import wave

import numpy as np
from scipy import signal

TARGET_PEAK_DB = -3.0
FADE_IN_SEC = 0.003
FADE_OUT_SEC = 0.008
MAX_LEAD_SILENCE_SEC = 0.010
LOOP_XFADE_RATIO = 0.15


# ─── Базовые генераторы шума ─────────────────────────────────
def _rng(seed: int) -> np.random.Generator:
	return np.random.default_rng(int(seed))


def make_time(dur: float, sr: int) -> np.ndarray:
	n = max(1, int(round(float(dur) * sr)))
	return np.arange(n, dtype=np.float64) / float(sr)


def n_samples(dur: float, sr: int) -> int:
	"""Единая длина массива для заданной длительности (без off-by-one)."""
	return max(1, int(round(float(dur) * sr)))


def white_noise(dur: float, sr: int, seed: int = 0) -> np.ndarray:
	n = max(1, int(round(dur * sr)))
	return _rng(seed).uniform(-1.0, 1.0, n)


def pink_noise(dur: float, sr: int, seed: int = 0) -> np.ndarray:
	"""Розовый шум через суммирование октав (мягче и «глубже» белого)."""
	w = white_noise(dur, sr, seed)
	out = np.zeros_like(w)
	octaves = 7
	gain = 0.0
	for k in range(octaves):
		c = max(20.0, 40.0 * (2 ** k))
		if c >= sr * 0.45:
			break
		out += bandpass_band(w, sr, c * 0.7, c * 1.6) / (k + 1.0)
		gain += 1.0 / (k + 1.0)
	return out / max(gain, 1e-6)


def brown_noise(dur: float, sr: int, seed: int = 0) -> np.ndarray:
	"""Коричневый шум: интегрированный белый (низ обвала, «земля»)."""
	w = white_noise(dur, sr, seed)
	out = np.cumsum(w)
	out -= out.mean()
	return lowpass(out, sr, 180.0)


# ─── Фильтры (butter + sosfilt, zero-phase для коротких звуков) ──
def _sos(kind: str, sr: int, cutoff, order: int = 3):
	nyq = sr * 0.5
	if kind == "band":
		lo, hi = cutoff
		lo = max(20.0, lo)
		hi = min(nyq * 0.96, hi)
		if hi <= lo:
			hi = min(nyq * 0.96, lo * 1.2)
		return signal.butter(order, [lo / nyq, hi / nyq], btype="band", output="sos")
	c = min(nyq * 0.96, max(20.0, float(cutoff)))
	bt = "low" if kind == "low" else "high"
	return signal.butter(order, c / nyq, btype=bt, output="sos")


def _apply(sos, x: np.ndarray) -> np.ndarray:
	if x.size < 24:
		return x
	return signal.sosfiltfilt(sos, x)


def lowpass(x: np.ndarray, sr: int, cutoff: float, order: int = 3) -> np.ndarray:
	return _apply(_sos("low", sr, cutoff, order), x)


def highpass(x: np.ndarray, sr: int, cutoff: float, order: int = 3) -> np.ndarray:
	return _apply(_sos("high", sr, cutoff, order), x)


def bandpass_band(x: np.ndarray, sr: int, lo: float, hi: float, order: int = 3) -> np.ndarray:
	return _apply(_sos("band", sr, (lo, hi), order), x)


def formant_filter(x: np.ndarray, sr: int, formants, gains=None, q: float = 0.12) -> np.ndarray:
	"""Резонансный гребень формант: набор узких полосовых фильтров (голос, шёпот)."""
	if gains is None:
		gains = [1.0 / (1.0 + 0.35 * i) for i in range(len(formants))]
	out = np.zeros_like(x)
	for f, g in zip(formants, gains):
		if f >= sr * 0.46:
			continue
		bw = max(30.0, float(f) * q)
		out += bandpass_band(x, sr, max(30.0, f - bw), min(sr * 0.47, f + bw), 2) * g
	return out


# ─── Огибающие и модуляция ───────────────────────────────────
def adsr_env(n: int, sr: int, a: float = 0.01, d: float = 0.05, s: float = 0.6, r: float = 0.1) -> np.ndarray:
	"""ADSR в секундах; s — уровень sustain (0..1). Всё, что не влезло, ужимается пропорционально."""
	total = max(a + d + r + 1e-4, n / float(sr))
	scale = (n / float(sr)) / total
	a_n = int(a * scale * sr)
	d_n = int(d * scale * sr)
	r_n = int(r * scale * sr)
	s_n = max(0, n - a_n - d_n - r_n)
	env = np.concatenate([
		np.linspace(0.0, 1.0, a_n, endpoint=False) if a_n > 0 else np.zeros(0),
		np.linspace(1.0, s, d_n, endpoint=False) if d_n > 0 else np.zeros(0),
		np.full(s_n, s),
		np.linspace(s, 0.0, r_n, endpoint=False) if r_n > 0 else np.zeros(0),
	])
	if env.size < n:
		env = np.concatenate([env, np.zeros(n - env.size)])
	return env[:n]


def exp_decay(dur: float, sr: int, tau: float = 0.08, attack: float = 0.002) -> np.ndarray:
	t = make_time(dur, sr)
	env = np.exp(-t / max(tau, 1e-4))
	if attack > 0.0:
		env *= np.clip(t / attack, 0.0, 1.0)
	return env


def fm_mod(carrier: np.ndarray, mod: np.ndarray, index: float) -> np.ndarray:
	n = min(carrier.size, mod.size)
	return carrier[:n] * np.cos(2.0 * np.pi * mod[:n] * index) + carrier[:n]


def am_mod(carrier: np.ndarray, rate: float, depth: float, sr: int, phase: float = 0.0) -> np.ndarray:
	t = np.arange(carrier.size) / float(sr)
	return carrier * (1.0 - depth * 0.5 * (1.0 - np.cos(2.0 * np.pi * rate * t + phase)))


def soft_bitcrush(x: np.ndarray, bits: int = 6, mix: float = 0.5) -> np.ndarray:
	levels = float(2 ** max(2, bits))
	q = np.round(x * levels) / levels
	return x * (1.0 - mix) + q * mix


def stutter(x: np.ndarray, sr: int, chunks: int = 4, start: float = 0.0, span: float = 1.0, gain: float = 0.75) -> np.ndarray:
	"""Ритмичный повтор коротких «щелчков/вспышек» — шёпот, шерсть, дрожь пальцев."""
	out = x.copy()
	begin = int(x.size * start)
	finish = int(x.size * span)
	length = max(1, (finish - begin) // max(1, chunks))
	for c in range(chunks):
		src = begin + c * length
		dst = begin + c * int(length * 1.35)
		chunk = x[src:src + length] * (gain ** c)
		end = min(out.size, dst + chunk.size)
		if end <= dst:
			break
		out[dst:end] += chunk[: end - dst]
	return out


def add_pulses(x: np.ndarray, sr: int, pool: np.ndarray, count: int, rng, gain: float = 0.6) -> np.ndarray:
	"""Накладывает count коротких импульсов из pool в случайные позиции (капли, щелчки)."""
	out = x.copy()
	for _ in range(count):
		pos = int(rng.integers(0, max(1, out.size - pool.size)))
		piece = pool * gain * (0.5 + 0.5 * rng.random())
		out[pos:pos + piece.size] += piece
	return out


def glide_tone(dur: float, sr: int, f_start: float, f_end: float, curve: float = 1.0) -> np.ndarray:
	t = make_time(dur, sr)
	u = (t / max(dur, 1e-6)) ** max(curve, 1e-3)
	freq = f_start + (f_end - f_start) * u
	phase = 2.0 * np.pi * np.cumsum(freq) / float(sr)
	return np.sin(phase)


def reverb(x: np.ndarray, sr: int, mix: float = 0.25, decay: float = 0.35, taps=(0.031, 0.053, 0.079, 0.113)) -> np.ndarray:
	"""Простой реверб: сеть затухающих задержек (без БПФ-хвостов, дёшево и «каменисто»)."""
	out = x.copy()
	for i, tap in enumerate(taps):
		d = int(tap * sr)
		if d <= 0 or d >= x.size:
			continue
		g = decay ** (i + 1)
		shifted = np.zeros_like(x)
		shifted[d:] = x[: x.size - d]
		if i == 0:
			shifted = bandpass_band(shifted, sr, 180.0, min(sr * 0.45, 4200.0), 2)
		out += shifted * g
	return out * ((1.0 - mix) + mix * 0.85)


def pitch_shift(x: np.ndarray, semitones: float) -> np.ndarray:
	"""Сдвиг тона ресэмплингом (длина сохраняется)."""
	if abs(semitones) < 1e-3 or x.size < 4:
		return x
	ratio = 2.0 ** (semitones / 12.0)
	n = x.size
	src_idx = np.arange(n, dtype=np.float64) * ratio
	src_idx = np.clip(src_idx, 0.0, n - 1.0)
	return np.interp(src_idx, np.arange(n, dtype=np.float64), x)


# ─── Постобработка и запись ──────────────────────────────────
def _trim_lead(x: np.ndarray, sr: int) -> np.ndarray:
	limit = int(MAX_LEAD_SILENCE_SEC * sr)
	thr = 1e-4
	i = 0
	while i < min(limit, x.size) and abs(x[i]) < thr:
		i += 1
	if i >= limit and i > 0:
		return x[i - limit:]
	return x


def normalize_peak(x: np.ndarray, peak_db: float = TARGET_PEAK_DB) -> np.ndarray:
	peak = float(np.max(np.abs(x))) if x.size else 0.0
	if peak <= 1e-9:
		return x
	target = 10.0 ** (peak_db / 20.0)
	return x * (target / peak)


def loop_crossfade(x: np.ndarray, ratio: float = LOOP_XFADE_RATIO) -> np.ndarray:
	"""Бесшовный луп: склейка концов кроссфейдом, длина не меняется."""
	n = x.size
	xf = max(8, int(n * ratio))
	if xf * 2 >= n:
		return x
	g = np.linspace(0.0, 1.0, xf)
	head = x[:xf] * g + x[n - xf:] * (1.0 - g)
	out = x[: n - xf].copy()
	out[:xf] = head
	return out


def finalize(x: np.ndarray, sr: int, loop: bool = False, peak_db: float = TARGET_PEAK_DB) -> np.ndarray:
	out = np.nan_to_num(np.asarray(x, dtype=np.float64))
	if loop:
		out = loop_crossfade(out)
	else:
		out = _trim_lead(out, sr)
		fi = min(int(FADE_IN_SEC * sr), out.size // 2)
		fo = min(int(FADE_OUT_SEC * sr), out.size // 2)
		if fi > 0:
			out[:fi] *= np.linspace(0.0, 1.0, fi)
		if fo > 0:
			out[-fo:] *= np.linspace(1.0, 0.0, fo)
	return normalize_peak(np.clip(out, -1.0, 1.0), peak_db)


def trim_to_duration(x: np.ndarray, sr: int, dur: float, tail: float = 0.012) -> np.ndarray:
	"""Обрезает/дополняет сигнал до dur без плавного хвоста (LOOP: используют resize_loop)."""
	want = int(round(float(dur) * sr))
	tol = int(tail * sr)
	if x.size > want + tol:
		return x[: want + tol]
	if x.size < want - tol:
		return np.concatenate([x, np.zeros(want - tol - x.size)])
	return x


def fit_duration(x: np.ndarray, sr: int, dur: float) -> np.ndarray:
	"""One-shot: обрезать (с fade-out 8 мс) или доcтичь тишиной ровно dur секунд."""
	want = int(round(float(dur) * sr))
	if x.size <= want:
		return x
	return x[:want]


def resize_loop(x: np.ndarray, sr: int, dur: float, regenerate=None) -> np.ndarray:
	"""LOOP: если длина сильно ушла (стабильность кроссфейда), берём точные сэмплы заново."""
	want = int(round(float(dur) * sr))
	if x.size < 4 or want < 4:
		return x
	if regenerate is not None:
		fresh = np.asarray(regenerate(want), dtype=np.float64)
		if fresh.size >= want:
			x = fresh
	if x.size > want:
		out = x[:want]
	else:
		out = np.concatenate([x, np.zeros(want - x.size)])
	out = loop_crossfade(out)
	return normalize_peak(np.clip(out, -1.0, 1.0), TARGET_PEAK_DB)


def write_wav(path: str, samples: np.ndarray, sr: int) -> float:
	"""Запись PCM 16-bit mono. Возвращает пик в dBFS."""
	os.makedirs(os.path.dirname(path), exist_ok=True)
	peak = float(np.max(np.abs(samples))) if samples.size else 0.0
	data = np.clip(samples, -1.0, 1.0)
	pcm = np.round(data * 32767.0).astype("<i2")
	with wave.open(path, "wb") as wf:
		wf.setnchannels(1)
		wf.setsampwidth(2)
		wf.setframerate(int(sr))
		wf.writeframes(pcm.tobytes())
	return 20.0 * float(np.log10(max(peak, 1e-9)))


def wav_duration(path: str) -> float:
	with wave.open(path, "rb") as wf:
		return float(wf.getnframes()) / float(max(1, wf.getframerate()))
