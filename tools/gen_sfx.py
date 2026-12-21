#!/usr/bin/env python3
"""Генератор стартового пакета SFX для подземного выживача (без внешних зависимостей)."""
import argparse
import math
import os
import random
import struct
import wave

SR = 22050
OUT_DIR = os.path.join("assets", "sfx")


def write_wav(name: str, samples: list) -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, f"{name}.wav")
    with wave.open(path, "w") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        buf = bytearray()
        for s in samples:
            v = max(-1.0, min(1.0, s))
            buf += struct.pack("<h", int(v * 32767.0))
        wf.writeframes(buf)


def lowpass(samples: list, cutoff: float) -> list:
    rc = 1.0 / (2.0 * math.pi * max(20.0, cutoff))
    dt = 1.0 / SR
    a = dt / (rc + dt)
    out, y = [], 0.0
    for x in samples:
        y += a * (x - y)
        out.append(y)
    return out


def highpass(samples: list, cutoff: float) -> list:
    rc = 1.0 / (2.0 * math.pi * max(20.0, cutoff))
    dt = 1.0 / SR
    a = rc / (rc + dt)
    out, y, px = [], 0.0, 0.0
    for x in samples:
        y = a * (y + x - px)
        px = x
        out.append(y)
    return out


def env_ad(i: int, n: int, atk: float = 0.01) -> float:
    t = i / SR
    dur = n / SR
    if t < atk:
        return t / max(atk, 1e-4)
    return max(0.0, 1.0 - (t - atk) / max(dur - atk, 1e-4))


def gen_footsteps() -> None:
    """Два варианта на покрытие: удар подошвы и отдельный звук материала."""
    rng = random.Random(2203)
    folder = "footsteps"
    os.makedirs(os.path.join(OUT_DIR, folder), exist_ok=True)
    for material, duration, boot_gain, cutoff, texture_gain, attack, decay, level_db in (
        ("rock", 0.13, 0.85, 2400, 0.40, 0.006, 0.025, -30.0),
        ("dirt", 0.17, 0.8, 1750, 0.52, 0.019, 0.046, -29.0),
        ("water", 0.23, 0.35, 5200, 0.85, 0.006, 0.036, -23.0),
    ):
        for variant in (1, 2):
            n = round(duration * SR)
            noise = [rng.uniform(-1.0, 1.0) for _ in range(n)]
            boot = lowpass(noise, 330)
            texture = highpass(lowpass(noise, cutoff), 420 if material == "dirt" else 850)
            boot_decay = rng.uniform(0.014, 0.024)
            samples = [boot_gain * value * math.exp(-i / (SR * boot_decay)) for i, value in enumerate(boot)]

            # Приглушённый контакт с камнем, шорох грунта или короткий всплеск.
            for i, value in enumerate(texture):
                t = i / SR
                samples[i] += texture_gain * value * min(1.0, t / attack) * math.exp(-t / decay)

            if material == "water":
                for _ in range(9):
                    start = round(SR * rng.uniform(0.014, 0.155))
                    freq = rng.uniform(420.0, 1900.0)
                    gain = rng.uniform(0.035, 0.12)
                    for i in range(min(n - start, round(SR * 0.042))):
                        t = i / SR
                        phase = math.tau * freq * t * (1.0 + 8.0 * t)
                        envelope = min(1.0, t / 0.002) * math.exp(-t / 0.007) * (1.0 - t / 0.042)
                        samples[start + i] += gain * math.sin(phase) * envelope

            fade = round(SR * 0.005)
            samples = [value * min(1.0, i / fade, (n - 1 - i) / fade) for i, value in enumerate(samples)]
            rms = math.sqrt(sum(value * value for value in samples) / n)
            peak = max(abs(value) for value in samples)
            gain = min(10 ** (level_db / 20.0) / rms, 0.45 / peak)
            write_wav(os.path.join(folder, f"step_{material}_{variant:02d}"), [value * gain for value in samples])
    print(f"Generated 6 footsteps in {os.path.join(OUT_DIR, folder)}")


def gen_drill(rng: random.Random) -> None:
    """Мягкий гул дезинтегратора, бесшовная петля длиной 6 секунд."""
    duration = 6
    n = SR * duration
    # Растягиваем секунду шума, сохраняя последовательность RNG остальных эффектов.
    noise = [rng.uniform(-1.0, 1.0) for _ in range(SR)]
    texture = [value for value in noise for _ in range(duration)]
    # Прогреваем фильтры концом петли, чтобы на стыке не было скачка.
    texture = highpass(texture[-SR // 10:] + texture, 90)
    for _ in range(3):
        texture = lowpass(texture, 360)
    texture = texture[-n:]

    samples = []
    for i, air in enumerate(texture):
        t = i / SR
        cycle = math.tau * t / duration
        phase = math.tau * 63 * t + 0.42 * math.sin(2 * cycle) + 0.10 * math.sin(5 * cycle)
        pulse = math.sin(27 * cycle + 0.9 * math.sin(3 * cycle))
        body = math.sin(phase) + 0.22 * math.sin(1.5 * phase + 0.3 * math.sin(cycle))
        warmth = 0.55 * math.sin(2 * phase) + 0.24 * math.sin(3 * phase) + 0.09 * math.sin(4 * phase)
        hum = body + (1.0 + 0.12 * pulse + 0.08 * math.sin(cycle)) * warmth
        samples.append((1.0 + 0.045 * pulse) * hum + 0.85 * air)

    # Половина RMS исходного drill_loop (-10.24 dBFS) для локального и 3D-звука.
    rms = math.sqrt(sum(s * s for s in samples) / n)
    gain = 0.5 * 10 ** (-10.24 / 20) / rms
    write_wav("drill_loop", [s * gain for s in samples])


def gen_all() -> None:
    rng = random.Random(42)
    gen_drill(rng)

    # 2. Струя огнемёта (луп 1.0 с: плотный рёв пламени)
    s = [rng.uniform(-0.85, 0.85) * (0.7 + 0.3 * math.sin(2 * math.pi * 9 * i / SR)) for i in range(SR)]
    write_wav("flamer_loop", lowpass(s, 950))

    # 3. Шипение пробоины костюма (луп 1.0 с: резкая струя воздуха)
    s = [rng.uniform(-0.6, 0.6) * (0.85 + 0.15 * math.sin(2 * math.pi * 5 * i / SR)) for i in range(SR)]
    write_wav("suit_hiss_loop", highpass(lowpass(s, 5500), 2200))

    # 4. Тяжёлое дыхание в шлеме (луп 1.6 с)
    n = int(SR * 1.6)
    s = []
    for i in range(n):
        t = (i / SR) / 1.6
        breath = math.sin(math.pi * t) ** 2 if t < 0.45 else (math.sin(math.pi * (t - 0.5) / 0.45) ** 2 if 0.5 < t < 0.95 else 0.0)
        s.append(rng.uniform(-0.55, 0.55) * breath)
    write_wav("o2_breath_loop", lowpass(highpass(s, 280), 1100))

    # 5. Подземный эмбиент-дрон (луп 4.0 с)
    n = SR * 4
    s = []
    for i in range(n):
        t = i / SR
        drone = 0.28 * math.sin(2 * math.pi * 42 * t) + 0.18 * math.sin(2 * math.pi * 63 * t + 0.7)
        swell = 0.65 + 0.35 * math.sin(2 * math.pi * 0.25 * t)
        s.append((drone + rng.uniform(-0.08, 0.08)) * swell)
    write_wav("cave_ambient_loop", lowpass(s, 260))

    # 6. Выстрел лазера (0.18 с: быстрый спуск частоты)
    n = int(SR * 0.18)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 1450 * ((1.0 - t) ** 2.2) + 180
        phase += 2 * math.pi * freq / SR
        s.append((0.65 * math.sin(phase) + 0.25 * math.sin(phase * 2.0) + rng.uniform(-0.1, 0.1)) * env_ad(i, n, 0.004))
    write_wav("laser_shot", s)

    # 7. Фитиль динамита (0.45 с)
    n = int(SR * 0.45)
    s = [rng.uniform(-0.55, 0.55) * (0.6 + 0.4 * (rng.random() > 0.85)) * env_ad(i, n, 0.02) for i in range(n)]
    write_wav("dynamite_fuse", highpass(s, 1800))

    # 8. Взрыв динамита (0.85 с: саб-удар + грохот породы)
    n = int(SR * 0.85)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 120 * ((1.0 - t) ** 2.5) + 28
        phase += 2 * math.pi * freq / SR
        boom = 0.7 * math.sin(phase) + rng.uniform(-0.9, 0.9) * ((1.0 - t) ** 1.4)
        s.append(boom * env_ad(i, n, 0.005))
    write_wav("dynamite_boom", lowpass(s, 650))

    # 9. Зажигание файера (0.28 с)
    n = int(SR * 0.28)
    s = [rng.uniform(-0.7, 0.7) * env_ad(i, n, 0.015) for i in range(n)]
    write_wav("flare_ignite", highpass(lowpass(s, 4200), 900))

    # 10. Шаг по камню (0.09 с)
    n = int(SR * 0.09)
    s = [rng.uniform(-0.7, 0.7) * (env_ad(i, n, 0.003) ** 1.8) for i in range(n)]
    write_wav("step_rock", lowpass(s, 750))

    # 11. Шаг по воде (0.14 с)
    n = int(SR * 0.14)
    s = [rng.uniform(-0.65, 0.65) * env_ad(i, n, 0.012) for i in range(n)]
    write_wav("step_water", highpass(lowpass(s, 2800), 700))

    # 12. Отскок / рывок (0.18 с)
    n = int(SR * 0.18)
    s = [rng.uniform(-0.6, 0.6) * math.sin(math.pi * i / n) for i in range(n)]
    write_wav("dodge_whoosh", lowpass(s, 900))

    # 13. Удар по костюму (0.16 с)
    n = int(SR * 0.16)
    s = [(0.6 * math.sin(2 * math.pi * 150 * i / SR) + rng.uniform(-0.5, 0.5)) * (env_ad(i, n, 0.003) ** 1.5) for i in range(n)]
    write_wav("suit_hit", lowpass(s, 900))

    # 14. Пробоина костюма (0.30 с: металлический хруст + резкий пшик)
    n = int(SR * 0.30)
    s = [(0.5 * math.sin(2 * math.pi * 240 * i / SR) + rng.uniform(-0.85, 0.85)) * env_ad(i, n, 0.005) for i in range(n)]
    write_wav("suit_breach", highpass(s, 600))

    # 15. Заплатка (0.25 с: плотный вакуумный хлопок)
    n = int(SR * 0.25)
    s = [(0.4 * math.sin(2 * math.pi * (280 + 300 * i / n) * i / SR) + rng.uniform(-0.25, 0.25)) * env_ad(i, n, 0.02) for i in range(n)]
    write_wav("patch_apply", lowpass(s, 1800))

    # 16. Инъектор (0.22 с: пневмо-пшик)
    n = int(SR * 0.22)
    s = [rng.uniform(-0.65, 0.65) * env_ad(i, n, 0.006) for i in range(n)]
    write_wav("injector_use", highpass(s, 2000))

    # 17. Прыжок клеща (0.22 с: резкий хитиновый визг вверх)
    n = int(SR * 0.22)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 320 + 620 * t + 90 * math.sin(2 * math.pi * 32 * t)
        phase += 2 * math.pi * freq / SR
        s.append(0.55 * math.sin(phase) * env_ad(i, n, 0.015))
    write_wav("mite_leap", s)

    # 18. Смерть клеща (0.26 с)
    n = int(SR * 0.26)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        phase += 2 * math.pi * (500 * (1.0 - t) + 110) / SR
        s.append((0.45 * math.sin(phase) + rng.uniform(-0.35, 0.35)) * env_ad(i, n, 0.01))
    write_wav("mite_die", lowpass(s, 1500))

    # 19. Писк нетопыря (0.16 с: ультразвуковой чирп)
    n = int(SR * 0.16)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 2100 - 950 * t + 200 * math.sin(2 * math.pi * 24 * t)
        phase += 2 * math.pi * freq / SR
        s.append(0.45 * math.sin(phase) * math.sin(math.pi * t))
    write_wav("bat_chirp", s)

    # 20. Смерть нетопыря (0.24 с)
    n = int(SR * 0.24)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        phase += 2 * math.pi * (1600 * ((1.0 - t) ** 1.7) + 260) / SR
        s.append(0.45 * math.sin(phase) * env_ad(i, n, 0.01))
    write_wav("bat_die", s)

    # 21. Подбор предмета (0.10 с: мягкий двойной тон)
    n = int(SR * 0.10)
    s = [0.4 * math.sin(2 * math.pi * (520 if i < n // 2 else 740) * i / SR) * env_ad(i, n, 0.005) for i in range(n)]
    write_wav("pickup", s)

    # 22. Клик UI (0.045 с)
    n = int(SR * 0.045)
    s = [0.35 * math.sin(2 * math.pi * 880 * i / SR) * (env_ad(i, n, 0.002) ** 2.0) for i in range(n)]
    write_wav("ui_click", s)

    # 23. ore_ping: мягкий, тёплый, приглушённый отклик сбора руды (0.14 с)
    n = int(SR * 0.14)
    s = []
    for i in range(n):
        t = i / n
        # Плавная атака 8 мс + мягкий экспоненциальный спад
        attack = min(1.0, (i / SR) / 0.008)
        env = attack * ((1.0 - t) ** 2.6)
        # Мягкая квинта (587 Гц + 880 Гц) с низкой амплитудой, без жёстких верхних гармоник
        tone = (
            0.34 * math.sin(2.0 * math.pi * 587.3 * (i / SR))
            + 0.18 * math.sin(2.0 * math.pi * 880.0 * (i / SR))
            + 0.08 * math.sin(2.0 * math.pi * 1174.6 * (i / SR))
        )
        s.append(tone * env)
    write_wav("ore_ping", lowpass(s, 2100))

    # 24. mite_step: слабый, не шумный хитиновый бег клеща по полу (0.085 с)
    n = int(SR * 0.085)
    s = [0.0] * n
    # 2 коротких сухих микро-клика лапок внутри одного шага
    for start_t, dur_t, amp in [(0.004, 0.022, 0.34), (0.038, 0.024, 0.26)]:
        st = int(start_t * SR)
        ln = int(dur_t * SR)
        for k in range(ln):
            idx = st + k
            if idx < n:
                u = k / max(ln, 1)
                env = math.sin(math.pi * u) * ((1.0 - u) ** 1.6)
                click = rng.uniform(-1.0, 1.0) * 0.75 + math.sin(2.0 * math.pi * 1650.0 * (k / SR)) * 0.25
                s[idx] += click * amp * env
    write_wav("mite_step", highpass(lowpass(s, 3100), 850))

    # 24. Запуск бур-лифта (0.55 с)
    n = int(SR * 0.55)
    s = [(0.5 * math.sin(2 * math.pi * (55 + 45 * i / n) * i / SR) + rng.uniform(-0.2, 0.2)) * math.sin(math.pi * i / n) for i in range(n)]
    write_wav("elevator_hum", lowpass(s, 420))

    # --- Новые покрытия (шаги и падение предметов) ---
    # step_dirt: глуховатый шуршащий шаг по пыли/грязи
    n = int(SR * 0.13)
    s = [rng.uniform(-0.55, 0.55) * math.sin(math.pi * i / n) for i in range(n)]
    write_wav("step_dirt", lowpass(highpass(s, 180), 950))

    # step_slime: вязкое чавканье/хлюп по слизи
    n = int(SR * 0.16)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 240 + 380 * math.sin(math.pi * t) + 70 * math.sin(2 * math.pi * 28 * t)
        phase += 2 * math.pi * freq / SR
        s.append((0.45 * math.sin(phase) + 0.35 * rng.uniform(-1.0, 1.0)) * math.sin(math.pi * t))
    write_wav("step_slime", lowpass(s, 1250))

    # step_lava: шипение/треск при контакте с лавой
    n = int(SR * 0.18)
    s = [rng.uniform(-0.85, 0.85) * (env_ad(i, n, 0.004) ** 1.4) for i in range(n)]
    write_wav("step_lava", highpass(lowpass(s, 3600), 850))

    # Звуки падения предметов на поверхности (чуть более выраженный удар/отклик)
    write_wav("drop_rock", lowpass([rng.uniform(-0.85, 0.85) * (env_ad(i, int(SR * 0.12), 0.002) ** 2.0) for i in range(int(SR * 0.12))], 1100))
    write_wav("drop_dirt", lowpass(highpass([rng.uniform(-0.65, 0.65) * math.sin(math.pi * i / int(SR * 0.15)) for i in range(int(SR * 0.15))], 160), 850))
    write_wav("drop_slime", lowpass([0.5 * math.sin(2 * math.pi * (190 + 220 * (i / (SR * 0.18))) * i / SR) * (1.0 - i / (SR * 0.18)) for i in range(int(SR * 0.18))], 900))
    write_wav("drop_water", highpass(lowpass([rng.uniform(-0.75, 0.75) * env_ad(i, int(SR * 0.17), 0.01) for i in range(int(SR * 0.17))], 3200), 750))
    write_wav("drop_lava", highpass(lowpass([rng.uniform(-0.9, 0.9) * env_ad(i, int(SR * 0.20), 0.003) for i in range(int(SR * 0.20))], 3800), 900))

    # --- Технический "чик-чик-щёлк" для перезарядки аккумулятора и блоков ---
    n = int(SR * 0.36)
    s = [0.0] * n
    # Три чётких импульса на 0.02 с, 0.12 с и 0.25 с: чик (высокий), чик (чуть выше), щёлк (ниже и плотнее)
    pulses = [
        (int(0.02 * SR), int(0.016 * SR), 1950.0, 0.65),
        (int(0.12 * SR), int(0.016 * SR), 2250.0, 0.70),
        (int(0.25 * SR), int(0.032 * SR), 620.0,  0.85),
    ]
    for start_i, length_i, freq, amp in pulses:
        for k in range(length_i):
            idx = start_i + k
            if idx < n:
                env = (1.0 - k / max(length_i, 1)) ** 2.2
                carrier = math.sin(2 * math.pi * freq * (k / SR)) + 0.45 * rng.uniform(-1.0, 1.0)
                s[idx] += carrier * amp * env
    write_wav("battery_click_sequence", s)

    # --- Кирка-топорик (взмах, удар по врагу, скол камня, отскок от твёрдой породы) ---
    # 1. pickaxe_swing: короткий плотный свист
    n = int(SR * 0.16)
    s = [rng.uniform(-0.75, 0.75) * (math.sin(math.pi * i / n) ** 1.4) for i in range(n)]
    write_wav("pickaxe_swing", highpass(lowpass(s, 1850), 320))

    # 2. pickaxe_hit_flesh: глухой удар + короткий хруст хитина
    n = int(SR * 0.15)
    s, phase = [], 0.0
    for i in range(n):
        t = i / n
        freq = 145.0 - 80.0 * t
        phase += 2 * math.pi * freq / SR
        body = 0.72 * math.sin(phase) * ((1.0 - t) ** 1.8)
        crunch = 0.45 * rng.uniform(-1.0, 1.0) * (env_ad(i, n, 0.004) ** 2.2)
        s.append(body + crunch)
    write_wav("pickaxe_hit_flesh", lowpass(s, 1400))

    # 3. pickaxe_hit_rock: резкий скол + осыпание гравия
    n = int(SR * 0.18)
    s = []
    for i in range(n):
        t = i / n
        crack = 0.85 * rng.uniform(-1.0, 1.0) * ((1.0 - t) ** 4.0)
        gravel = 0.35 * rng.uniform(-1.0, 1.0) * math.sin(math.pi * t)
        s.append(crack + gravel)
    write_wav("pickaxe_hit_rock", highpass(lowpass(s, 2800), 260))

    # 4. pickaxe_clang: звонкий металлический отскок от твёрдой породы
    n = int(SR * 0.26)
    s = []
    for i in range(n):
        t = i / n
        env = (1.0 - t) ** 2.6
        ring = (
            0.50 * math.sin(2 * math.pi * 1120.0 * i / SR)
            + 0.35 * math.sin(2 * math.pi * 1870.0 * i / SR)
            + 0.22 * math.sin(2 * math.pi * 2740.0 * i / SR)
        )
        s.append(ring * env)
    write_wav("pickaxe_clang", highpass(s, 600))

    print(f"Generated 37 SFX files in {OUT_DIR}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--footsteps", action="store_true", help="Создать только варианты шагов")
    group.add_argument("--drill", action="store_true", help="Создать только гул дезинтегратора")
    args = parser.parse_args()
    if args.drill:
        gen_drill(random.Random(42))
    elif args.footsteps:
        gen_footsteps()
    else:
        gen_all()
