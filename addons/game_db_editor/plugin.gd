@tool
extends EditorPlugin
# Встроенная вкладка «База игры» в верхней панели Godot 4.
# Редактирует игровые JSON из res://data/.

const TAB_DEFS: Array[Dictionary] = [
	{"key": "player_rpg", "title": "Игрок и RPG", "path": "res://data/player_rpg.json", "mode": "sections"},
	{"key": "items", "title": "Предметы", "path": "res://data/items.json", "mode": "dict_items", "root_key": "items"},
	{"key": "talents", "title": "Таланты", "path": "res://data/talents.json", "mode": "sections"},
	{"key": "ores", "title": "Руды и породы", "path": "res://data/ores.json", "mode": "mixed", "root_key": "ores"},
	{"key": "weapons", "title": "Оружие и инструменты", "path": "res://data/weapons_tools.json", "mode": "sections"},
	{"key": "enemies", "title": "Монстры", "path": "res://data/enemies.json", "mode": "dict_items", "root_key": "enemies"},
	{"key": "levels", "title": "Уровни и мир", "path": "res://data/levels.json", "mode": "mixed", "root_key": "levels"},
	{"key": "recipes", "title": "Крафт и апгрейды", "path": "res://data/recipes.json", "mode": "recipes"},
	{"key": "loc", "title": "Локализация (RU/EN)", "path": "res://data/localization.json", "mode": "loc"},
	{"key": "noise", "title": "Шум и слух", "path": "res://data/noise.json", "mode": "sections"},
	{"key": "dread", "title": "Режиссёр страха", "path": "res://data/dread.json", "mode": "sections"},
	{"key": "surface", "title": "Поверхность", "path": "res://data/surface.json", "mode": "sections"},
	{"key": "base_blueprints", "title": "Строительство базы", "path": "res://data/base_blueprints.json", "mode": "sections"},
]

# Человеческие названия секций в левом списке и заголовке
const SECTION_TITLES: Dictionary = {
	"starter_equipment": "Стартовая экипировка",
	"starter_belt": "Стартовый пояс",
	"starter_backpack": "Стартовый рюкзак",
	"starter_chest": "Стартовый сундук",
	"wall_profiles": "Профили стен шахты",
	"item_repair": "Ремонт предметов",
	"workbench_processes": "Процессы верстака",
	"status_effects": "Эффекты костюма",
	"terrain": "Рельеф поверхности",
	"anomalies": "Аномалии",
	"wrecks": "Обломки и добыча",
	"weather": "Погода",
	"surface_shader": "Шейдер поверхности",
	"blueprints": "Чертежи базы",
	"progression": "Бюджет и смерть",
	"ranks": "Пороги рангов",
	"rewards": "Награды за действия",
	"exoframe": "Сила · Экзорама",
	"echo": "Ловкость · Эхолокация",
	"workshop": "Инженерия · Полевая мастерская",
	"outdoors": "XP · Поверхность",
	"depth_1": "XP · Шахта 1",
	"depth_2": "XP · Шахта 2",
	"depth_3": "XP · Шахта 3",
	"depth_4": "XP · Шахта 4",
	"depth_5": "XP · Шахта 5",
	"movement": "Движение и жидкости",
	"sprint_and_dodge": "Спринт, стамина и восстановление",
	"sneak": "Скрытное передвижение (Ctrl)",
	"rpg_stats": "Характеристики и прокачка (XP)",
	"throw_ballistics": "Баллистика и вес броска",
	"survival": "Выживание, O2, еда и лава",
	"buffs": "Баффы и инъекторы",
	"xp_and_tiers": "Опыт бурения и тиры базы",
	"encumbrance_tiers": "Ступени перегруза (5 тиров)",
	"rock_hardness": "Твёрдость пород",
	"flashlight": "Фонарик",
	"disintegrator": "Дезинтегратор и шлак",
	"laser_pistol": "Лазерный пистолет",
	"pickaxe_hatchet": "Кирка-топорик (ближний бой)",
	"flamethrower": "Огнемёт",
	"dynamite": "Динамит",
	"flare": "Файеры",
	"global": "Общие параметры мира и руд",
	"suit_repair": "Ремонт костюма на верстаке",
	"elevator_unlocks": "Пробитие бур-лифта (ур. 2..5)",
	"base_upgrades": "Апгрейды тиров (бур / костюм / сортировщик)",
	"base_radii": "Радиусы шума (м) по типу действия",
	"surface_multipliers": "Множители шума по покрытию пола",
	"encumbrance_multipliers": "Множители шума по ступеням перегруза",
	"zone_multipliers": "Множители шума по кольцам (ближнее/среднее/дальнее)",
	"tension_weights": "Веса факторов напряжения режиссёра",
	"ring_tension": "Базовое напряжение по кольцам (0..1)",
	"events": "Фантомные события режиссёра страха",
}

# Подсказки к игровым полям
const FIELD_HINTS: Dictionary = {
	"budget_xp": "Общий предел вложений, XP. Синхронизируйте с потолком пятого уровня.",
	"perk_rank": "Ранг открытия единственного перка.",
	"lead_xp": "Сколько XP можно вложить без поддержки.",
	"support_factor": "Множитель меньшей из двух других веток.",
	"death_loss_pct": "Потеря вложений по каждой ветке при смерти, %.",
	"free_loss_pct": "Потеря свободного опыта при смерти, %.",
	"rock_density": "Плотность снятой породы на одну награду.",
	"rock_xp": "XP за одну полную порцию породы.",
	"ore_pct": "Доля награды из вкладки руд, %.",
	"kill_pct": "Доля награды из вкладки монстров, %.",
	"kill_max_xp": "Ограничение за убийство до поправки глубины.",
	"ore_max_xp": "Ограничение за вид руды до поправки глубины.",
	"extra_slots": "Дополнительные ячейки рамы.",
	"frame_kg": "Собственная масса, кг.",
	"carry_kg": "Прибавка к комфортному весу, кг.",
	"inertia_relief_pct": "Снижение штрафа инерции, %.",
	"moving_drain_pct": "Надбавка к расходу батареи в движении, %.",
	"boost_sec": "Длительность усиления по T, с.",
	"boost_cooldown_sec": "Перезарядка усиления, с.",
	"boost_cost_pct": "Стоимость усиления в процентах ёмкости батареи.",
	"boost_relief_pct": "Снижение штрафа скорости при усилении, %.",
	"prepare_sec": "Подготовка без движения, с.",
	"listen_sec": "Прослушивание, с.",
	"range_m": "Радиус обнаружения, м.",
	"near_m": "Граница близкого шума, м.",
	"targets": "Максимум источников звука.",
	"cooldown_sec": "Перезарядка сонара, с.",
	"cost_pct": "Расход заряда батареи, %.",
	"samples_hz": "Проверок источников в секунду.",
	"craft_sec": "Время непрерывной сборки, с.",
	"crafts_per_raid": "Успешных сборок за всю вылазку.",
	"flare_material": "ID материала для огня (flare).",
	"flare_count": "Количество материала для огня.",
	"patch_material": "ID материала для заплаты (patch_kit).",
	"patch_count": "Количество материала для заплаты.",
	"cloth_each": "Дополнительный расход torn_cloth на каждую сборку.",
	"cap_xp": "Потолок суммы свободного и вложенного XP. Выше наград нет.",
	"fade_xp": "Начало плавного снижения награды, XP.",
	"rate_pct": "Начальная награда в процентах базовой.",
	"tail_pct": "Доля начальной ставки у потолка, %.",
	"integrity_ratio_per_step": "Доля максимальной целостности за один оплаченный ремонт костюма. Предел 0.25 (25%).",
	# ── player_rpg.json: movement ──
	"move_speed": "Базовая скорость ходьбы игрока без модификаторов (м/с).",
	"jump_velocity": "Начальная вертикальная скорость прыжка на Space (м/с).",
	"gravity_force": "Сила гравитации для игрока (м/с²).",
	"base_accel": "Базовое ускорение набора скорости при старте движения.",
	"base_friction": "Базовое трение торможения при отпускании WASD.",
	"water_speed_mult": "Множитель скорости и ускорения при ходьбе в воде (в PlayerLocomotion).",
	"lava_speed_mult": "Множитель скорости и ускорения при ходьбе в лаве (в PlayerLocomotion).",
	"water_breach_speed_mult": "Множитель скорости в воде, когда у костюма есть пробоины.",
	"water_no_breach_speed_mult": "Множитель скорости в воде при целом костюме.",
	"lava_walk_speed_mult": "Дополнительный множитель скорости в лаве (в контроллере).",
	"patch_walk_speed_mult": "Множитель скорости игрока во время применения предметов (заплатка, еда, вода, батарея и т.д.).",
	"sneak_step_distance": "Расстояние между звуками шагов при скрытном движении (м).",
	"sprint_step_distance": "Расстояние между звуками шагов при беге (м).",
	"walk_step_distance": "Расстояние между звуками шагов при обычной ходьбе (м).",
	"interact_distance": "Максимальная дистанция взаимодействия ЛКМ с предметами и трупами (м).",

	# ── player_rpg.json: sprint_and_dodge ──
	"sprint_speed_bonus": "Прибавка к скорости при беге на Shift (0.55 = +55%).",
	"sprint_stamina_drain": "Базовый расход стамины в секунду во время спринта.",
	"stamina_regen": "Восстановление стамины в секунду, когда игрок не бежит.",
	"sprint_food_water_mult": "Множитель расхода еды и воды во время бега (2.5 = x2.5).",
	"sprint_o2_mult": "Множитель расхода кислорода во время бега (1.6 = x1.6).",
	"exhaust_recover_ratio": "Доля стамины для снятия статуса «Истощён» (0.20 = 20% от максимума).",

	# ── player_rpg.json: sneak ──
	"speed_mult": "Множитель скорости скрытного передвижения на Ctrl (0.52 = 52% от обычного шага).",
	"aggro_range_mult": "Множитель дальности зрения монстров, пока игрок крадётся (0.65 = -35%).",
	"close_sense_mult": "Множитель чутья сквозь стены, пока игрок крадётся (0.40 = -60%).",
	"flashlight_off_aggro_mult": "Дополнительный множитель зрения монстров при выключенном фонаре (0.75): агро 0.65 * 0.75 = 0.4875.",
	"footstep_db_offset": "Приглушение звука шагов при скрытности в дБ (-8.0 = тише на 8 дБ).",

	# ── player_rpg.json: rpg_stats ──
	"upgrade_base_cost": "Цена прокачки характеристики с 1 на 2 уровень (в XP).",
	"upgrade_cost_growth": "Множитель роста цены XP за каждый следующий уровень (1.45).",
	"base_weight_limit": "Базовый комфортный вес на Силе 1 (кг).",
	"weight_per_str": "Сколько кг комфортного веса даёт +1 уровень Силы.",
	"str_throw_bonus_per_lvl": "Бонус к дальности броска за +1 уровень Силы (0.10 = +10%).",
	"str_penalty_mitigation_per_lvl": "Смягчение штрафов перегруза за +1 Силы (0.08 = -8% к штрафу).",
	"str_penalty_mitigation_min": "Минимальный остаток штрафа перегруза при высокой Силе (0.44 = потолок -56%).",
	"agi_speed_bonus_per_lvl": "Прибавка к скорости передвижения за +1 Ловкости (0.035 = +3.5%).",
	"agi_sprint_cost_reduction_per_lvl": "Снижение расхода стамины/еды/воды/O2 при беге за +1 Ловкости (0.05 = -5%).",
	"agi_sprint_cost_min": "Нижний порог множителя расхода при беге (0.50 = максимум -50%).",
	"crit_chance_per_agi": "Прирост шанса критического удара за +1 Ловкости (0.025 = +2.5%).",
	"crit_chance_max": "Максимальный шанс крита (0.50 = 50%).",
	"crit_damage_mult": "Множитель урона при критическом попадании (2.0 = x2).",
	"base_stamina": "Базовый запас стамины на Выносливости 1.",
	"stamina_per_end": "Прирост максимальной стамины за +1 Выносливости.",
	"end_stamina_regen_per_lvl": "Бонус скорости восстановления стамины за +1 Выносливости (0.08 = +8%).",
	"end_survival_drain_reduction_per_lvl": "Снижение базового расхода еды, воды и O2 за +1 Выносливости (0.04 = -4%).",
	"end_survival_drain_min": "Нижний порог базового расхода выживания (0.55 = максимум -45%).",
	"eng_dig_speed_per_lvl": "Бонус скорости бурения за +1 Инженерии (0.06 = +6%).",
	"eng_battery_reduction_per_lvl": "Снижение расхода батареи за +1 Инженерии (0.04 = -4%).",
	"eng_battery_drain_min": "Нижний порог расхода батареи (0.55 = максимум -45%).",

	# ── player_rpg.json: throw_ballistics ──
	"min_throw_distance": "Минимальная дистанция броска предмета (м).",
	"max_throw_distance": "Максимальная базовая дистанция броска лёгкого предмета (м).",
	"light_weight_threshold_kg": "Масса (кг), ниже которой предмет считается лёгким и летит на 100% дальности.",
	"weight_falloff_factor": "Как быстро падает дальность броска у тяжёлых предметов (больше = летят ближе).",
	"min_weight_dist_mult": "Минимальная доля дальности для самых тяжёлых предметов (0.28 = 28%).",
	"heavy_arc_factor": "Насколько ниже становится дуга броска у тяжёлых предметов.",
	"canister_full_extra_weight_kg": "Сколько дополнительных кг весит полностью заполненная канистра руды или шлака.",

	# ── player_rpg.json: survival ──
	"base_o2_drain": "Базовый расход кислорода в секунду без пробоин.",
	"breach_o2_leak": "Дополнительная утечка O2 в секунду на каждую незаклеенную пробоину.",
	"max_breaches": "Максимальное количество одновременных пробоин в скафандре.",
	"suffocation_grace_sec": "Сколько секунд даётся на спасение после падения O2 до 0%.",
	"food_drain": "Базовый расход сытости в секунду.",
	"water_drain": "Базовый расход гидратации (воды) в секунду.",
	"food_water_penalty_threshold": "Порог голода/жажды (%), ниже которого включаются штрафы скорости и O2.",
	"hungry_speed_mult": "Множитель скорости при голоде или жажде (0.80 = -20%).",
	"hungry_o2_mult": "Множитель расхода O2 при голоде или жажде (1.15 = +15%).",
	"lava_tick_interval": "Как часто лава наносит урон костюму (секунд между тиками).",
	"lava_integrity_damage": "Урон по целостности скафандра за один тик в лаве.",
	"lava_breach_chance": "Базовый шанс получить пробоину за один тик в лаве (0.35 = 35%).",
	"patch_lifetime_sec": "Срок службы заплатки вне базы (сек).",
	"patch_help_range_m": "Дистанция помощи напарнику (м).",
	"patch_duration_sec": "Длительность анимации заклеивания пробоины (сек).",

	# ── player_rpg.json: buffs ──
	"buff_id": "ID временного бонуса предмета из buffs.stat_buffs.",
	"stat_buffs": "Временные бонусы характеристик по ID.",
	"duration_sec": "Длительность эффекта в секундах.",
	"stats": "Бонусы к характеристикам по ID.",
	"adrenaline_duration": "Длительность действия инъектора «Адреналин» (сек).",
	"adrenaline_speed_bonus": "Бонус скорости от Адреналина (0.30 = +30%).",
	"adrenaline_dig_bonus": "Бонус скорости бурения от Адреналина (0.35 = +35%).",
	"coagulant_duration": "Сколько секунд паузы удушья добавляет инъектор «Коагулянт».",

	# ── player_rpg.json: xp_and_tiers & encumbrance ──
	"rock_density_per_1_xp": "Сколько снятой плотности пустой породы даёт +1 XP (меньше = быстрее кач).",
	"max_upgrade_tier": "Максимальный тир улучшений на базе (бур, костюм, сортировщик).",
	"drill_speed_per_tier": "Прибавка скорости бура за каждый тир апгрейда (0.22 = +22%).",
	"drill_battery_reduction_per_tier": "Экономия батареи бура за каждый тир (0.10 = -10%).",
	"drill_battery_min_mult": "Минимальный множитель расхода батареи бура (0.60 = не ниже 60%).",
	"suit_integrity_per_tier": "Прибавка максимальной целостности костюма за каждый тир.",
	"suit_breach_reduction_per_tier": "Снижение шанса пробоины за каждый тир костюма (0.12 = -12%).",
	"suit_breach_min_mult": "Минимальный множитель шанса пробоины (0.55).",
	"suit_lava_reduction_per_tier": "Снижение урона от лавы за каждый тир костюма (0.18 = -18%).",
	"suit_lava_min_mult": "Минимальный множитель урона от лавы (0.45).",
	"sorter_base_speed": "Базовая скорость переработки канистр в сортировщике (ед./сек).",
	"sorter_speed_per_tier": "Бонус скорости сортировщика за каждый тир (0.50 = +50%).",
	"encumbrance_tiers": "JSON-массив 5 ступеней перегруза: tier, name, max_ratio, raw_speed_penalty, raw_stamina_penalty, raw_survival_penalty, inertia, can_sprint, color.",

	# ── items.json ──
	"display_name": "Отображаемое название (русский fallback, перевод задаётся во вкладке «Локализация»).",
	"item_type": "Тип предмета из ItemData.ItemType. Например, GENERIC, BACKPACK, MELEE_PICKAXE.",
	"ore_dig_mult": "Дополнительный множитель скорости кирки при добыче руды (0.35 = втрое медленнее).",
	"ore_drop_threshold": "Количество собранной твёрдой руды для выпадения одного обработанного куска.",
	"allowed_materials_by_level": "JSON-объект уровней кирки (\"0\"..\"4\") -> массив ID материалов ChunkData.MaterialType, которые кирка может копать. Каждый уровень добавляет тир руд.",
	"short_label": "Короткая 3-буквенная метка на иконке (например BUR, FLR, PAT).",
	"icon_color": "Базовый цвет иконки и подсветки названия в тултипе.",
	"max_stack": "Максимум штук в одном слоте рюкзака или сундука.",
	"weight": "Масса 1 единицы предмета в кг (влияет на перегруз и дальность броска).",
	"can_drop": "Можно ли выбросить предмет на пол, переложить в сундук или потерять при смерти.",
	"max_capacity": "Вместимость контейнера (канистры руды или бака шлака).",
	"max_charge": "Максимальный заряд батареи, баллона O2, пистолета или бака огнемёта.",
	"food_restore": "Сколько сытости восстанавливает предмет при употреблении.",
	"water_restore": "Сколько гидратации (воды) восстанавливает предмет при употреблении.",
	"short_description": "Короткое описание в тултипе при наведении мыши.",
	"detailed_description": "Подробное описание в окне осмотра предмета.",
	"usage_hint": "Подсказка по применению (клавиши / на каком станке используется).",

	# ── ores.json ──
	"slag": "Твёрдость застывшего шлака (меньше = быстрее ломается буром).",
	"rock": "Твёрдость обычной породы.",
	"basalt": "Твёрдость базальта (образуется при реакции Вода + Лава).",
	"hard_rock": "Твёрдость укреплённой породы (чаще в дальних кольцах и глубже).",
	"bedrock": "Твёрдость глухой породы (999 = неразрушима).",
	"plain_rock_hardness_mult": "Доп. множитель твёрдости для всей НЕ-рудной породы (2.0 = камень копается вдвое медленнее руды).",
	"material_id": "Системный ID из ChunkData.MaterialType (не менять без правки ChunkData!).",
	"archetype": "3D-силуэт жилы: 0 = кристаллы-шпили, 1 = металл-блоки, 2 = химические натёки.",
	"hardness": "Твёрдость руды (чем выше — тем дольше бурить).",
	"emission_alpha": "Сила собственного свечения руды в темноте (0.0 .. 1.0).",
	"xp_min": "Минимальный опыт (XP) за добычу этой руды.",
	"xp_max": "Максимальный опыт (XP) за добычу этой руды.",
	"color": "Основной цвет кристаллов/блоков руды, её локального света и иконки.",
	"description": "Описание руды для тултипа и Базы знаний.",

	# ── weapons_tools.json ──
	"battery_drain_per_sec": "Расход заряда батареи костюма в секунду при активной работе.",
	"low_battery_threshold": "Порог заряда батареи (%), ниже которого фонарик начинает тускнеть и мигать.",
	"main_energy": "Яркость основного луча фонарика (SpotLight3D).",
	"spill_energy": "Яркость широкой боковой засветки фонарика.",
	"spot_range": "Дальность основного луча фонарика (м).",
	"spot_angle_deg": "Угол раскрытия основного конуса фонарика (градусы).",
	"spill_range": "Дальность боковой засветки фонарика (м).",
	"spill_angle_deg": "Угол раскрытия боковой засветки фонарика (градусы).",
	"dig_radius": "Радиус кисти копания дезинтегратора (м).",
	"dig_strength": "Базовая мощность разрушения породы дезинтегратором (ед./сек).",
	"dig_range": "Дальность действия сопла дезинтегратора перед игроком (м).",
	"ore_intake_rate": "Множитель сбора руды в канистру (1 клетка ≈ 200 плотности; при 0.02 = ~4 ед. в канистру).",
	"slag_radius": "Радиус пятна выплевываемого шлака (м).",
	"slag_strength": "Скорость наращивания плотности стены из шлака (ед./сек).",
	"slag_min_distance": "Минимальная дистанция от игрока, ближе которой шлак не строится (чтобы не замуровать себя).",
	"slag_fill_mult": "Множитель наполнения бака шлака при бурении обычной породы.",
	"slag_dump_speed": "Скорость расхода шлака из бака при строительстве (ед./сек).",
	"vfx_light_energy": "Яркость мягкой подсветки у сопла бура при работе.",
	"vfx_light_range": "Радиус подсветки у сопла бура (м; держи <= 2.0, чтобы не светил сквозь стены).",
	"cooldown": "Пауза между выстрелами (сек).",
	"cost_percent": "Сколько % заряда батареи пистолета тратит 1 выстрел.",
	"damage": "Базовый урон за попадание или взрыв.",
	"bolt_speed": "Скорость полёта лазерного импульса (м/с).",
	"combat_height": "Высота полёта луча над полом (м; должна совпадать с центром тела врагов).",
	"muzzle_forward": "Вынос точки вылета снаряда вперёд от игрока (м).",
	"range": "Дальность струи огнемёта (м).",
	"half_angle_deg": "Половина угла конуса поражения огнемёта (15° = конус 30°).",
	"fuel_per_sec": "Расход топлива огнемёта в секунду.",
	"dps": "Прямой урон струи огнемёта в секунду.",
	"burn_duration": "Длительность эффекта горения на враге после попадания (сек).",
	"burn_dps": "Урон в секунду от эффекта горения.",
	"refuel_amount": "Сколько % топлива огнемёта восстанавливает 1 единица Вязника (клавиша R).",
	"light_energy": "Яркость освещения от струи огня.",
	"fuse_time": "Время горения фитиля динамита до взрыва (сек).",
	"blast_radius": "Радиус разрушения породы взрывом динамита (м).",
	"blast_strength": "Сила разрушения породы динамитом (пробивает твёрдую породу и базальт).",
	"damage_radius": "Радиус поражения врагов взрывом динамита (м).",
	"knockback": "Сила отбрасывания врагов взрывной волной.",
	"self_damage": "Урон по целостности костюма игрока, если оказаться слишком близко к взрыву.",
	"self_radius": "Опасный радиус взрыва для самого игрока (м).",
	"self_breach_chance": "Вероятность пробоины костюма от своего взрыва (0.40 = 40%).",
	"min_lifetime_sec": "Минимальное время горения файера (сек).",
	"max_lifetime_sec": "Максимальное время горения файера (сек).",
	"fade_duration_sec": "Длительность плавного затухания файера перед переходом в маркер (сек).",
	"max_active_flares": "Лимит одновременно горящих файеров на уровне (старые гаснут первыми).",
	"max_spent_flares": "Лимит сохраняемых погасших гильз-маркеров на одном уровне.",
	"throw_weight_kg": "Масса файера для расчёта дальности броска (кг).",

	# ── enemies.json ──
	"max_health": "Максимальное здоровье монстра.",
	"xp_reward": "Опыт (XP), который получает игрок за убийство этого монстра.",
	"move_speed_factor": "Множитель скорости монстра относительно скорости игрока.",
	"base_move_speed": "Базовая скорость монстра (м/с), если не привязана к скорости игрока.",
	"direct_chase_range": "Ближе этой дистанции (при прямой видимости) враг бежит напрямую без A* (м).",
	"hit_knockback": "Сила отбрасывания самого врага при попадании по нему.",
	"aggro_range": "Дистанция обнаружения игрока (м).",
	"lose_range": "Дистанция отрыва, на которой моб теряет игрока (м).",
	"close_sense_range": "Ближе этой дистанции враг чувствует игрока даже без прямой видимости (м).",
	"leash_range": "Как далеко от точки спавна моб готов гнаться, прежде чем убежать домой (м).",
	"wander_radius": "Радиус спокойных прогулок вокруг дома в состоянии IDLE (м).",
	"wander_speed_factor": "Доля от боевой скорости при спокойной прогулке в IDLE (0.35 = 35%).",
	"attack_range": "Дистанция начала атаки ближнего боя (м).",
	"attack_cooldown": "Пауза между ударами врага (сек).",
	"windup_time": "Длительность замаха перед ударом (сек).",
	"integrity_damage": "Урон по целостности скафандра за один удар.",
	"breach_chance": "Вероятность пробить скафандр (0.25 = 25%).",
	"knockback_force": "Сила отталкивания игрока при ударе этого врага.",
	"infected_radius": "Радиус заражённой зоны вокруг зомби-двойника (м).",
	"infected_o2_drain": "Утечка O2 в секунду внутри заражённой зоны при наличии пробоин.",
	"sprint_speed_mult": "Множитель скорости зомби во время рывка на стамине (2.15 = x2.15).",
	"sprint_stamina_max": "Максимальный запас стамины зомби для рывка.",
	"sprint_drain_per_sec": "Расход стамины зомби в секунду во время рывка.",
	"sprint_regen_per_sec": "Восстановление стамины зомби в секунду, когда он не бежит.",
	"light_fear_enabled": "Боится ли враг луча фонарика и горящих файеров.",
	"fear_chance": "Вероятность испугаться и убежать при попадании на свет (0.50 = 50%).",
	"flee_time": "Сколько секунд враг убегает от света (State.FLEE).",
	"brave_time": "Сколько секунд после бегства или смелости враг игнорирует свет.",
	"death_sound_id": "ID звука смерти из SoundManager (например mite_die, bat_die).",
	"loot_table": "JSON-массив дропа: [{\"item_id\": \"...\", \"min\": 1, \"max\": 1, \"chance\": 0.5}].",

	# ── levels.json ──
	"ring_near_radius": "Внешний радиус ближнего кольца от бур-лифта (м).",
	"ring_mid_radius": "Внешний радиус среднего кольца (дальше начинается дальнее кольцо, м).",
	"lift_safe_radius": "Радиус пустой безопасной площадки вокруг бур-лифта (м).",
	"enemy_safe_radius": "Минимальная дистанция от лифта, ближе которой враги не спавнятся (м).",
	"enemy_chunk_chance": "Вероятность, что в чанке вообще заспавнятся враги (0.52 = 52%).",
	"enemy_max_per_chunk": "Максимум врагов в одном чанке 16×16 м.",
	"enemy_spawn_tries": "Число попыток найти свободную клетку для каждого врага в чанке.",
	"ore_sector_size": "Размер сектора моно-жилы в метрах (внутри сектора максимум 1 тип руды).",
	"ore_noise_frequency": "Размер пятен жил: МЕНЬШЕ (0.08–0.11) = крупные широкие жилы, БОЛЬШЕ (0.18–0.25) = мелкие вкрапления.",
	"ore_sector_chance_near": "Доля секторов с рудой в ближнем кольце (0.24 = 24%, остальные — пустой камень).",
	"ore_sector_chance_mid": "Доля секторов с рудой в среднем кольце.",
	"ore_sector_chance_far": "Доля секторов с рудой в дальнем кольце.",
	"ore_threshold_near": "Порог шума жилы в ближнем кольце (меньше = жирнее жилы).",
	"ore_threshold_mid": "Порог шума жилы в среднем кольце (меньше = жирнее жилы).",
	"ore_threshold_far": "Порог шума жилы в дальнем кольце (меньше = жирнее жилы).",
	"base_rock_density": "Базовая плотность породы (выше = меньше пустот, нужно больше бурить).",
	"tunnel_width": "Ширина извилистых природных тоннелей (0.115 ≈ 3–4 м).",
	"ravine_width": "Ширина длинных тектонических расщелин (0.068).",
	"chamber_threshold": "Порог вырезания комнат и залов (меньше = чаще открытые комнаты).",
	"max_floor_rocks_per_chunk": "Лимит камней/щебня декора на полу в одном чанке.",
	"max_floor_dust_per_chunk": "Лимит кучек пыли/осыпей декора на полу в одном чанке.",
	"max_floor_details_per_chunk": "Лимит биомных деталей декора на полу в одном чанке.",
	"ore_emission_crystals": "Яркость собственного свечения кристаллов-шпилей (Люмит, Криолит, Сингулит).",
	"ore_emission_metals": "Яркость собственного свечения металлических жил (Корит, Вальф, Аурит).",
	"ore_emission_blobs": "Яркость собственного свечения химических натёков (Вязник, Некрит).",
	"ore_light_energy_mult": "Множитель яркости локального OmniLight3D вокруг светящихся жил.",
	"ore_light_range": "Радиус мягкой подсветки пола и стен вокруг светящейся жилы (м).",
	"biome_name": "Название подземного уровня (русский fallback для Кодекса и уведомлений).",
	"rock_color": "Цвет обычной породы на этом уровне.",
	"hard_rock_color": "Цвет твёрдой породы на этом уровне.",
	"bedrock_color": "Цвет неразрушимой глухой породы (бедрока).",
	"floor_primary": "Основной цвет каменных плит пола.",
	"floor_secondary": "Вторичный тёмный оттенок пола и трещин.",
	"floor_accent": "Акцентный цвет биома на полу (влага / споры / угли / кристальная пыль).",
	"water_threshold": "Порог шума воды (МЕНЬШЕ = больше воды; > 1.0 = воды нет).",
	"lava_threshold": "Порог шума лавы (МЕНЬШЕ = больше лавы; > 1.0 = лавы нет).",
	"tier_ore": "ID основной тировой руды этого уровня (например ore_korit).",
	"next_tier_ore": "ID руды следующего тира (редко встречается в дальнем кольце).",
	"allow_singulit": "Разрешён ли редкий Сингулит в дальнем кольце этого уровня.",
	"hard_rock_bias": "Сдвиг доли твёрдой породы (+ больше твёрдого камня, - больше мягкого).",
	"cave_openness": "Воздушность уровня (+ шире и чаще тоннели/комнаты, - плотнее монолит).",
	"spawn_table": "JSON-массив весов спавна врагов: [{\"enemy_id\": \"cave_mite\", \"weight\": 3.0}].",

	# ── recipes.json ──
	"id": "Уникальный системный ID рецепта (латиницей, без пробелов).",
	"title": "Заголовок рецепта на Верстаке (русский fallback).",
	"category": "Вкладка-фильтр на Верстаке: Расходники, Контейнеры, Оружие или Био-лаб (плюс новая «Еда и вода» — отдельная вкладка в Этапе 2).",
	"out_item_id": "ID создаваемого предмета из items.json.",
	"out_count": "Сколько штук предмета создаётся за один крафт.",
	"out_meta": "Стартовые метаданные создаваемого предмета (заряд, ёмкость канистры).",
	"ingredients": "JSON-массив ресурсов: [{\"item_id\": \"ore_korit\", \"count\": 2}].",
	"2": "Ресурсы для пробития бур-лифта на уровень -2.",
	"3": "Ресурсы для пробития бур-лифта на уровень -3.",
	"4": "Ресурсы для пробития бур-лифта на уровень -4.",
	"5": "Ресурсы для пробития бур-лифта на уровень -5.",
	"drill": "Рецепты апгрейда дезинтегратора по текущему тиру (\"1\" -> Тир 2, \"2\" -> Тир 3, \"3\" -> Тир 4).",
	"suit": "Рецепты апгрейда скафандра по текущему тиру (\"1\" -> Тир 2, \"2\" -> Тир 3, \"3\" -> Тир 4).",
	"sorter": "Рецепты апгрейда сортировщика по текущему тиру (\"1\" -> Тир 2, \"2\" -> Тир 3, \"3\" -> Тир 4).",
	"workbench_processes": "Настройки сбора росы, заправки O2 и зарядки батарей на верстаке.",
	"dew_collection": "Медленный сбор росы: сколько секунд длится один цикл и сколько задач можно поставить в очередь.",
	"max_queue": "Максимум задач процесса в очереди одновременно.",
	"o2_refill": "Заправка баллона O2 на Верстаке: базовая и ускоренная (за руду) скорость.",
	"base_rate_per_sec": "Скорость заправки O2 в секунду без топлива.",
	"boost_rate_per_sec": "Скорость заправки O2 в секунду при загрузке топливной руды.",
	"boost_ores": "JSON-массив руд, которые можно сжечь для ускоренной заправки O2.",
	"boost_o2_per_ore": "Сколько единиц O2 даёт одна единица топливной руды.",


	# ── enemies.json: слух и голос ──
	"hearing": "JSON-объект слуха: sensitivity, ignore_below, sniff_time, investigate_speed_mult, alert_others_radius.",
	"sensitivity": "Множитель восприятия шума: 1.25 = слышит на 25% дальше базового радиуса события.",
	"ignore_below": "Порог силы шума (0..1), ниже которого событие игнорируется (0.05 = почти всё).",
	"sniff_time": "Сколько секунд моб обнюхивает точку шума перед возвратом (State.INVESTIGATE).",
	"investigate_speed_mult": "Доля боевой скорости при движении к источнику шума (0.85 = 85%).",
	"alert_others_radius": "Радиус переполоха: соседние IDLE-враги идут проверять тот же шум (м).",
	"audio": "JSON-объект голоса: idle, move, alert, attack_windup, pain, death, silence_before_attack.",
	"idle": "ID-звук спокойного голоса (SoundManager, например mite_chirp).",
	"move": "ID-звук шагов/шороха при движении без прямой видимости (mite_skitter).",
	"alert": "ID-звук тревоги, когда враг услышал шум или увидел игрока.",
	"attack_windup": "ID-звук замаха перед ударом (пусто = молча).",
	"pain": "ID-звук реакции на попадание.",
	"death": "ID-звук смерти (на шине Voice/OccludedSFX с высоким приоритетом).",
	"silence_before_attack": "Сколько секунд глушить Ambient перед ударом (эффект «тишины перед атакой»).",

	# ── noise.json ──
	"base_radii": "JSON-объект noise_id -> радиус в метрах (шаг, бур, динамит, лифт...).",
	"step_walk": "Слышимость обычного шага (м).",
	"step_sprint": "Слышимость шага в спринте (м).",
	"step_sneak": "Слышимость крадущегося шага (м): очень тихо, слышно только вплотную.",
	"drill_idle": "Слышимость холостого бурения (м).",
	"drill_rock": "Слышимость бурения породы (м).",
	"drill_ore": "Слышимость бурения руды (м).",
	"pickaxe_hit": "Слышимость удара киркой (м).",
	"item_drop": "Слышимость падения предмета (м).",
	"flare_land": "Слышимость упавшего и шипящего файера (м).",
	"flamer": "Слышимость струи огнемёта (м).",
	"laser": "Слышимость выстрела лазера (м).",
	"dynamite": "Слышимость взрыва динамита (м).",
	"player_hurt": "Слышимость удара по костюму игрока (м).",
	"elevator": "Слышимость уезжающего лифта (м).",
	"surface_multipliers": "JSON-объект покрытие -> множитель шума (камень 1.0, вода 1.4, лава 1.5).",
	"stone": "Множитель шума по камню.", "dirt_dust": "Множитель шума по пыли/рыхлой породе.",
	"slime": "Множитель шума по слизи.", "water": "Множитель шума по воде.",
	"lava": "Множитель шума по лаве.",
	"encumbrance_multipliers": "JSON-массив из 5 множителей шума по тирам перегруза (0 = пустой, 4 = полный перегруз).",
	"zone_multipliers": "JSON-массив из 3 множителей по кольцам вокруг бур-лифта.",
	"noise_dampener_mult": "Множитель радиуса при включённом глушителе шума (0.5 = вдвое тише).",
	"occlusion_meters_per_cell": "Сколько метров слышимости съедает одна твёрдая клетка между источником и слушателем.",
	"continuous_interval": "Минимальный интервал публикации непрерывного шума (бур/огнемёт), сек.",

	# ── dread.json ──
	"tension_weights": "JSON-объект весов: ring, darkness, low_oxygen, low_integrity, silence, low_light.",
	"ring": "Вес кольца в итоговом напряжении.",
	"darkness": "Вес темноты (фонарь выключен, файеры далеко).",
	"low_oxygen": "Вес низкого кислорода (ниже low_oxygen_threshold).",
	"low_integrity": "Вес низкой целостности костюма (ниже low_integrity_threshold).",
	"silence": "Вес длительной тишины без событий (silence_threshold_sec).",
	"low_light": "Вес обычного тусклого света без файеров.",
	"ring_tension": "JSON-массив базового напряжения по кольцам (0, 0.45, 1.0).",
	"low_oxygen_threshold": "Порог O2 (%) для начисления напряжения.",
	"low_integrity_threshold": "Порог целостности костюма (%) для напряжения.",
	"silence_threshold_sec": "Сколько секунд тишины считаются «давящими».",
	"first_deep_grace_sec": "Сколько секунд в дальнем кольце режиссёр молчит после входа.",
	"ring_cooldown_scale": "JSON-массив масштабов кулдауна по кольцам (0 = кольцо спит).",
	"cooldown_sec_min": "Минимальный глобальный кулдаун между фантомами (при высоком напряжении).",
	"cooldown_sec_max": "Максимальный глобальный кулдаун между фантомами (при покое).",
	"real_trigger_chance": "Шанс, что фантом окажется «настоящим» и приманит живого монстра.",
	"real_trigger_lure_radius": "Радиус поиска IDLE-врага для приманки (м).",
	"spawn_enemy_chance": "Шанс заспавнить монстра, если приманить некого.",
	"spawn_enemy_min_ring": "С какого кольца разрешён спавн режиссёром (0 = любое).",
	"min_trigger_tension": "Минимальное напряжение, при котором режиссёр вообще работает.",
	"combat_lockout_radius": "Радиус боя: при таком враге в CHASE/ATTACK режиссёр молчит (м).",
	"point_distance_min": "Минимальная дистанция точки фантома от игрока (м).",
	"point_distance_max": "Максимальная дистанция точки фантома от игрока (м).",
	"point_tries": "Сколько раз пробовать найти проходимую клетку без LOS.",
	"first_visit_bonus_db": "Бонус громкости для первого срабатывания за вылазку (дБ).",
	"first_visit_distance_mult": "Множитель дистанции точки для первого срабатывания (0.75 = ближе).",
	"duck_sec": "Сколько секунд глушить Ambient у события «фантомное молчание».",

	# ── localization.json ──
	"ru": "Русский текст (основной).",
	"en": "English text (если пусто — в игре безопасно покажется русский текст)."
}

var _root: PanelContainer
var _status_lbl: Label
var _tabs: TabContainer
var _db_cache: Dictionary = {}
var _tab_uis: Dictionary = {}
var _dirty_files: Dictionary = {}   # path -> bool (файл правился в плагине, но ещё не сохранён)
var _file_hashes: Dictionary = {}
var _load_errors: Dictionary = {}
const GAME_DB := preload("res://scripts/data/game_db.gd")


func _enter_tree() -> void:
	_build_ui()
	_reload_all_data()
	EditorInterface.get_editor_main_screen().add_child(_root)
	_make_visible(false)


func _exit_tree() -> void:
	if is_instance_valid(_root):
		_root.queue_free()


func _has_main_screen() -> bool:
	return true


func _get_plugin_name() -> String:
	return "База игры"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon("ResourcePreloader", "EditorIcons")


func _make_visible(visible: bool) -> void:
	if is_instance_valid(_root):
		_root.visible = visible
		if visible:
			_sync_external_changes()


func _section_title(sec_key: String) -> String:
	return str(SECTION_TITLES.get(sec_key, sec_key))


# ── Трекинг изменённых файлов (не перезаписываем чужие правки) ──

static func _path_for_key(tab_key: String) -> String:
	for td in TAB_DEFS:
		if str(td["key"]) == tab_key:
			return str(td["path"])
	return ""


static func _tab_index_for_key(tab_key: String) -> int:
	for i in range(TAB_DEFS.size()):
		if str(TAB_DEFS[i]["key"]) == tab_key:
			return i
	return -1


func _dirty_count() -> int:
	var n: int = 0
	for p in _dirty_files.keys():
		if _dirty_files[p]:
			n += 1
	return n


# Помечаем ТОЛЬКО файл той вкладки, в которой пользователь реально правил поле
func _mark_dirty_key(tab_key: String) -> void:
	var path: String = _path_for_key(tab_key)
	if path.is_empty():
		return
	if not _dirty_files.get(path, false):
		_dirty_files[path] = true
		_set_status("Изменено файлов: %d — нажми «Сохранить всё (JSON)»" % _dirty_count(), Color(1.0, 0.88, 0.45))


# Подхватываем внешние правки (агент / другой редактор) для файлов, которые
# в плагине НЕ правились. Файлы с несохранёнными правками не трогаем.
func _sync_external_changes() -> void:
	if _tab_uis.is_empty():
		return
	var reloaded := PackedStringArray()
	for td in TAB_DEFS:
		var path: String = td["path"]
		if _dirty_files.has(path):
			continue
		var hash: String = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
		if hash == _file_hashes.get(path, "") and not _load_errors.has(path):
			continue
		var key: String = td["key"]
		if _load_tab(key, path):
			reloaded.append(path.get_file())
		_refresh_list(key)
	if not _load_errors.is_empty():
		_set_status("\n".join(_load_errors.values()), Color.ORANGE)
	elif not reloaded.is_empty():
		_set_status("Подхвачены внешние правки (%d). Несохранённых файлов: %d" % [reloaded.size(), _dirty_count()], Color.SKY_BLUE)


func _notification(what: int) -> void:
	# Возврат в окно Godot — самый частый момент после правок агента
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_sync_external_changes()


func _build_ui() -> void:
	_root = PanelContainer.new()
	_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_root.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var outer := VBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.add_child(outer)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	outer.add_child(toolbar)

	var save_btn := Button.new()
	save_btn.text = "Сохранить всё (JSON)"
	save_btn.pressed.connect(_save_all_data)
	toolbar.add_child(save_btn)

	var reload_btn := Button.new()
	reload_btn.text = "Перезагрузить с диска"
	var reload_dialog := ConfirmationDialog.new()
	reload_dialog.dialog_text = "Отменить несохранённые правки и перечитать данные с диска?"
	_root.add_child(reload_dialog)
	reload_dialog.confirmed.connect(_reload_all_data)
	reload_btn.pressed.connect(func():
		if _dirty_files.is_empty():
			_reload_all_data()
		else:
			reload_dialog.popup_centered()
	)
	toolbar.add_child(reload_btn)

	var val_btn := Button.new()
	val_btn.text = "Проверить ошибки"
	val_btn.pressed.connect(_validate_and_report)
	toolbar.add_child(val_btn)

	var sync_loc_btn := Button.new()
	sync_loc_btn.text = "Синхронизировать ключи локализации"
	sync_loc_btn.pressed.connect(_sync_loc_keys_from_db)
	toolbar.add_child(sync_loc_btn)

	_status_lbl = Label.new()
	_status_lbl.text = "Готово к редактированию res://data/*.json"
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(_status_lbl)

	_tabs = TabContainer.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Переключение вкладки — удобный момент подхватить внешние правки
	_tabs.tab_changed.connect(func(_idx: int): _sync_external_changes())
	outer.add_child(_tabs)

	for td in TAB_DEFS:
		var split := HSplitContainer.new()
		split.name = str(td["title"])
		split.split_offset = 280
		split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		split.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_tabs.add_child(split)

		var left := VBoxContainer.new()
		left.custom_minimum_size = Vector2(260, 0)
		split.add_child(left)

		var search := LineEdit.new()
		search.placeholder_text = "Поиск..."
		left.add_child(search)

		var list := ItemList.new()
		list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		left.add_child(list)

		var btn_row := HBoxContainer.new()
		left.add_child(btn_row)
		var add_btn := Button.new()
		add_btn.text = "+ Добавить"
		add_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var del_btn := Button.new()
		del_btn.text = "Удалить"
		btn_row.add_child(add_btn)
		btn_row.add_child(del_btn)

		var mode: String = str(td["mode"])
		btn_row.visible = _allows_entry_changes(td["key"], mode)

		var scroll := ScrollContainer.new()
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		split.add_child(scroll)

		var form_box := VBoxContainer.new()
		form_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		form_box.add_theme_constant_override("separation", 8)
		scroll.add_child(form_box)

		var key: String = str(td["key"])
		_tab_uis[key] = {
			"def": td,
			"search": search,
			"list": list,
			"form_box": form_box,
			"selected": {},
		}
		search.text_changed.connect(func(_t: String): _refresh_list(key))
		list.item_selected.connect(func(idx: int): _on_item_selected(key, idx))
		add_btn.pressed.connect(func(): _on_add_entry(key))
		del_btn.pressed.connect(func(): _on_delete_entry(key))


func _load_tab(key: String, path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	var parser := JSON.new()
	if file == null:
		_load_errors[path] = "%s: %s" % [path.get_file(), error_string(FileAccess.get_open_error())]
	else:
		var bytes := file.get_buffer(file.get_length())
		if parser.parse(bytes.get_string_from_utf8()) != OK:
			_load_errors[path] = "%s:%d — %s" % [path.get_file(), parser.get_error_line(), parser.get_error_message()]
		elif not (parser.data is Dictionary):
			_load_errors[path] = "%s: корень должен быть JSON-объектом" % path.get_file()
		else:
			var context := HashingContext.new()
			context.start(HashingContext.HASH_SHA256)
			context.update(bytes)
			_file_hashes[path] = context.finish().hex_encode()
			_db_cache[key] = parser.data
			_load_errors.erase(path)
			return true
	if not _dirty_files.has(path):
		_db_cache.erase(key)
	return false


func _reload_all_data() -> void:
	for td in TAB_DEFS:
		var path: String = td["path"]
		var key: String = td["key"]
		if _load_tab(key, path):
			_dirty_files.erase(path)
		_refresh_list(key)
	if _load_errors.is_empty():
		_set_status("Данные загружены из res://data/", Color.PALE_GREEN)
	else:
		_set_status("\n".join(_load_errors.values()), Color.ORANGE)


func _save_all_data() -> void:
	_sync_external_changes()
	if _dirty_files.has(_path_for_key("talents")):
		var problem := _check_talent_balance()
		if not problem.is_empty():
			_set_status("Сохранение отменено. Таланты — " + problem, Color.ORANGE)
			return
	var saved: int = 0
	var problems := PackedStringArray()
	for td in TAB_DEFS:
		var key: String = td["key"]
		var path: String = td["path"]
		if not _dirty_files.has(path):
			continue
		if FileAccess.get_sha256(path) != _file_hashes.get(path, ""):
			problems.append("%s изменён извне" % path.get_file())
			continue
		var contents := JSON.stringify(_db_cache[key], "\t", false, true) + "\n"
		var temp := "%s.%d.gamedb.tmp" % [path, OS.get_process_id()]
		var file := FileAccess.open(temp, FileAccess.WRITE)
		var result := FileAccess.get_open_error()
		if file != null:
			var written := file.store_string(contents)
			file.close()
			if not written:
				result = ERR_FILE_CANT_WRITE
			elif FileAccess.get_sha256(path) != _file_hashes[path]:
				result = ERR_BUSY
			else:
				result = DirAccess.rename_absolute(temp, path)
			if result != OK:
				DirAccess.remove_absolute(temp)
		if result != OK:
			problems.append("%s: %s" % [path.get_file(), error_string(result)])
			continue
		_file_hashes[path] = contents.sha256_text()
		_dirty_files.erase(path)
		_load_errors.erase(path)
		saved += 1
	if saved > 0:
		EditorInterface.get_resource_filesystem().scan()
	var message := "Сохранено файлов: %d. Несохранённых: %d" % [saved, _dirty_count()]
	if not problems.is_empty():
		message += "\n" + "\n".join(problems)
	_set_status(message, Color.PALE_GREEN if problems.is_empty() else Color.ORANGE)


func _sync_loc_keys_from_db() -> void:
	_sync_external_changes()
	if not _load_errors.is_empty():
		return
	var loc: Dictionary = _db_cache["loc"]
	var changed: Array[String] = []

	var ensure := func(k: String, ru_text: String):
		if ru_text.is_empty():
			return
		if not loc.has(k):
			loc[k] = {"ru": ru_text, "en": ""}
			changed.append(k)
		elif loc[k] is Dictionary and str((loc[k] as Dictionary).get("ru", "")).is_empty():
			(loc[k] as Dictionary)["ru"] = ru_text
			changed.append(k)

	var items: Dictionary = _db_cache.get("items", {}).get("items", {})
	for id in items.keys():
		var d: Dictionary = items[id]
		var uk: String = str(id).to_upper()
		ensure.call("ITEM_%s_NAME" % uk, str(d.get("display_name", "")))
		ensure.call("ITEM_%s_SHORT" % uk, str(d.get("short_description", "")))
		ensure.call("ITEM_%s_DETAIL" % uk, str(d.get("detailed_description", "")))
		ensure.call("ITEM_%s_HINT" % uk, str(d.get("usage_hint", "")))

	var ores: Dictionary = _db_cache.get("ores", {}).get("ores", {})
	for oid in ores.keys():
		var od: Dictionary = ores[oid]
		var uk: String = str(oid).to_upper()
		ensure.call("ORE_%s_NAME" % uk, str(od.get("display_name", "")))
		ensure.call("ORE_%s_DESC" % uk, str(od.get("description", "")))

	var enemies: Dictionary = _db_cache.get("enemies", {}).get("enemies", {})
	for eid in enemies.keys():
		var ed: Dictionary = enemies[eid]
		ensure.call("ENEMY_%s_NAME" % str(eid).to_upper(), str(ed.get("display_name", "")))

	var lvls: Dictionary = _db_cache.get("levels", {}).get("levels", {})
	for lk in lvls.keys():
		var ld: Dictionary = lvls[lk]
		ensure.call("BIOME_%s_NAME" % str(lk), str(ld.get("biome_name", "")))

	for rec in _db_cache.get("recipes", {}).get("workbench", []):
		var rid: String = str(rec.get("id", "")).to_upper()
		if not rid.is_empty():
			ensure.call("RECIPE_%s_TITLE" % rid, str(rec.get("title", "")))

	if not changed.is_empty():
		_mark_dirty_key("loc")
		_refresh_list("loc")
	_set_status("Добавлено или дополнено ключей: %d" % changed.size(), Color.SKY_BLUE)


func _validate_and_report() -> void:
	_sync_external_changes()
	if not _load_errors.is_empty():
		return
	var errors := _validate_snapshot(_db_cache)
	var talent_problem := _check_talent_balance()
	if not talent_problem.is_empty():
		errors.append("talents.json: " + talent_problem)

	var loc: Dictionary = _db_cache.get("loc", {})
	var missing_en: int = 0
	for k in loc.keys():
		if loc[k] is Dictionary and str((loc[k] as Dictionary).get("en", "")).is_empty():
			missing_en += 1

	if errors.is_empty():
		_set_status("Ошибок ссылок нет! (без EN перевода: %d строк)" % missing_en, Color(0.50, 0.95, 0.65))
	else:
		_set_status("Найдено ошибок: %d (подробности в Output)" % errors.size(), Color(1.0, 0.45, 0.40))
		for e in errors:
			push_warning("GameDB Validator: " + e)


static func _validate_snapshot(snapshot: Dictionary) -> PackedStringArray:
	var db := GAME_DB.new()
	db.items_db = snapshot["items"]
	db.ores_db = snapshot["ores"]
	db.enemies_db = snapshot["enemies"]
	db.levels_db = snapshot["levels"]
	db.recipes_db = snapshot["recipes"]
	db.player_rpg = snapshot["player_rpg"]
	db.noise_db = snapshot["noise"]
	db.dread_db = snapshot["dread"]
	db.surface_db = snapshot["surface"]
	var errors: PackedStringArray = db.validate_all()
	db.free()

	var items: Dictionary = snapshot["items"].get("items", {})
	var ores: Dictionary = snapshot["ores"].get("ores", {})
	var item_ids := items.merged(ores)
	var levels: Dictionary = snapshot["levels"]
	var wall_profiles: Dictionary = levels.get("wall_profiles", {})
	for level_id in levels.get("levels", {}):
		var profile: String = str(levels["levels"][level_id].get("wall_profile", ""))
		if not profile.is_empty() and not wall_profiles.has(profile):
			errors.append("levels.json: уровень %s ссылается на неизвестный профиль '%s'" % [level_id, profile])
	for enemy_id in snapshot["enemies"].get("enemies", {}):
		if not EnemyRegistry.SCRIPTS.has(enemy_id):
			errors.append("enemies.json: '%s' отсутствует в EnemyRegistry" % enemy_id)
	for section: String in ["starter_equipment", "starter_belt", "starter_backpack", "starter_chest"]:
		var entries: Variant = snapshot["items"].get(section, [])
		if entries is Dictionary:
			entries = entries.values()
		_check_item_entries(errors, "items.json." + section, entries, "id", item_ids)
	_check_item_entries(errors, "recipes.json.suit_repair.ingredients",
		snapshot["recipes"].get("suit_repair", {}).get("ingredients", []), "item_id", item_ids)
	var processes: Dictionary = snapshot["recipes"].get("workbench_processes", {})
	for process_id in processes:
		var process: Variant = processes[process_id]
		if not process is Dictionary:
			errors.append("recipes.json.workbench_processes.%s: ожидался объект" % process_id)
			continue
		if process.has("out_item_id") and not item_ids.has(str(process["out_item_id"])):
			errors.append("recipes.json.%s: неизвестный результат '%s'" % [process_id, process["out_item_id"]])
		var boost_ores: Variant = process.get("boost_ores", [])
		if boost_ores is Array:
			for ore_id in boost_ores:
				if not ores.has(str(ore_id)):
					errors.append("recipes.json.%s: неизвестная руда '%s'" % [process_id, ore_id])
		else:
			errors.append("recipes.json.%s: boost_ores должен быть массивом" % process_id)
	var effects: Dictionary = snapshot["player_rpg"].get("status_effects", {})
	for effect_id in effects:
		if not effects[effect_id] is Dictionary:
			continue
		for field: String in ["name_key", "description_key"]:
			var key: String = str(effects[effect_id].get(field, ""))
			if not key.is_empty() and not snapshot["loc"].has(key):
				errors.append("player_rpg.json.status_effects.%s: ключ '%s' отсутствует в локализации" % [effect_id, key])

	var blueprints: Variant = snapshot["base_blueprints"].get("blueprints")
	if blueprints is Array:
		var blueprint_ids: Dictionary = {}
		for bp in blueprints:
			if not bp is Dictionary:
				errors.append("base_blueprints.json: чертёж должен быть объектом")
				continue
			var id: String = str(bp.get("id", ""))
			if id.is_empty() or blueprint_ids.has(id):
				errors.append("base_blueprints.json: пустой или повторяющийся ID '%s'" % id)
			blueprint_ids[id] = true
			_check_item_entries(errors, "base_blueprints.json." + id, bp.get("ingredients", []), "item_id", item_ids)
	else:
		errors.append("base_blueprints.json: blueprints должен быть массивом")
	return errors


static func _check_item_entries(errors: PackedStringArray, path: String, entries: Variant, field: String, item_ids: Dictionary) -> void:
	if not entries is Array:
		errors.append("%s: ожидался массив" % path)
		return
	for i in range(entries.size()):
		var entry: Variant = entries[i]
		if not entry is Dictionary:
			errors.append("%s[%d]: ожидался объект" % [path, i])
		elif not item_ids.has(str(entry.get(field, ""))):
			errors.append("%s[%d]: неизвестный предмет '%s'" % [path, i, entry.get(field, "")])


func _set_status(msg: String, col: Color) -> void:
	if is_instance_valid(_status_lbl):
		_status_lbl.text = msg
		_status_lbl.modulate = col


# ── Список записей слева ──────────────────────────────────────

static func _section_keys(tab: Dictionary, data: Dictionary) -> PackedStringArray:
	var keys := PackedStringArray()
	var expanded_root: String = str(tab.get("root_key", "workbench" if tab["mode"] == "recipes" else ""))
	for key in data:
		if key != expanded_root:
			keys.append(key)
	return keys


func _refresh_list(tab_key: String) -> void:
	var ui: Dictionary = _tab_uis[tab_key]
	var td: Dictionary = ui["def"]
	var list: ItemList = ui["list"] as ItemList
	var query: String = (ui["search"] as LineEdit).text.strip_edges().to_lower()
	list.clear()

	var data: Dictionary = _db_cache.get(tab_key, {})
	var mode: String = str(td["mode"])

	if mode != "loc":
		for ks in _section_keys(td, data):
			var label: String = _section_title(ks)
			if query.is_empty() or label.to_lower().contains(query) or ks.to_lower().contains(query):
				var idx: int = list.add_item(label)
				list.set_item_metadata(idx, {"kind": "section", "id": ks})
	if mode == "loc":
		var keys: Array = data.keys()
		keys.sort()
		for k in keys:
			var ks: String = str(k)
			var entry: Dictionary = data[k] if data[k] is Dictionary else {}
			var en_empty: bool = str(entry.get("en", "")).is_empty()
			var mark: String = "[!EN] " if en_empty else "[OK] "
			var label: String = mark + ks
			var ru_low: String = str(entry.get("ru", "")).to_lower()
			if query.is_empty() or label.to_lower().contains(query) or ru_low.contains(query):
				var idx: int = list.add_item(label)
				list.set_item_metadata(idx, {"kind": "loc", "id": ks})
	elif mode in ["dict_items", "mixed"]:
		var root_key: String = str(td["root_key"])
		var dict: Dictionary = data.get(root_key, {})
		var keys: Array = dict.keys()
		keys.sort()
		for k in keys:
			var label: String = str(k)
			if dict[k] is Dictionary and dict[k].has("display_name"):
				label = "%s (%s)" % [str(dict[k]["display_name"]), str(k)]
			elif dict[k] is Dictionary and dict[k].has("biome_name"):
				label = "%s (%s)" % [str(dict[k]["biome_name"]), str(k)]
			if query.is_empty() or label.to_lower().contains(query):
				var idx: int = list.add_item(label)
				list.set_item_metadata(idx, {"kind": "dict", "root": root_key, "id": str(k)})
	elif mode == "recipes":
		var wb: Array = data.get("workbench", [])
		for i in range(wb.size()):
			var r: Dictionary = wb[i] if wb[i] is Dictionary else {}
			var label: String = "%s [%s]" % [str(r.get("title", r.get("id", i))), str(r.get("id", i))]
			if query.is_empty() or label.to_lower().contains(query):
				var idxr: int = list.add_item(label)
				list.set_item_metadata(idxr, {"kind": "wb", "index": i})

	if list.item_count > 0:
		var selected: int = 0
		for i in range(list.item_count):
			if list.get_item_metadata(i) == ui["selected"]:
				selected = i
				break
		list.select(selected)
		_on_item_selected(tab_key, selected)
	else:
		ui["selected"] = {}
		_clear_form(ui["form_box"] as VBoxContainer)


func _on_item_selected(tab_key: String, idx: int) -> void:
	var ui: Dictionary = _tab_uis[tab_key]
	var list: ItemList = ui["list"] as ItemList
	var meta: Dictionary = list.get_item_metadata(idx)
	ui["selected"] = meta
	var form: VBoxContainer = ui["form_box"] as VBoxContainer
	_clear_form(form)

	var data: Dictionary = _db_cache.get(tab_key, {})
	var target: Variant = null
	var header_text: String = ""

	match str(meta.get("kind", "")):
		"section":
			var sid: String = str(meta["id"])
			target = data.get(sid)
			header_text = "%s (%s)" % [_section_title(sid), sid]
		"loc":
			var lk: String = str(meta["id"])
			target = data.get(lk)
			header_text = "Ключ: " + lk
		"dict":
			var rkey: String = str(meta["root"])
			var did: String = str(meta["id"])
			target = (data.get(rkey, {}) as Dictionary).get(did)
			header_text = "%s / %s" % [rkey, did]
		"wb":
			var wb_idx: int = int(meta["index"])
			var arr: Array = data.get("workbench", [])
			if wb_idx >= 0 and wb_idx < arr.size():
				target = arr[wb_idx]
				header_text = "Рецепт: %s" % str(target.get("id", wb_idx) if target is Dictionary else wb_idx)

	var hdr := Label.new()
	hdr.text = header_text
	hdr.add_theme_font_size_override("font_size", 16)
	form.add_child(hdr)

	if target is Dictionary:
		if tab_key == "talents":
			_build_talent_preview(form, str(meta["id"]))
		_build_dict_form(form, target as Dictionary, str(meta.get("kind", "")) == "loc", tab_key)
	elif meta["kind"] == "section":
		var fields := {meta["id"]: target}
		_build_dict_form(form, fields, false, tab_key, func(): data[meta["id"]] = fields[meta["id"]])


static func _allows_entry_changes(tab_key: String, mode: String) -> bool:
	return tab_key == "items" or mode in ["recipes", "loc"]


static func _unused_id(prefix: String, entries: Dictionary) -> String:
	var suffix: int = entries.size() + 1
	while entries.has(prefix + str(suffix)):
		suffix += 1
	return prefix + str(suffix)


func _on_add_entry(tab_key: String) -> void:
	var ui: Dictionary = _tab_uis[tab_key]
	var td: Dictionary = ui["def"]
	var mode: String = str(td["mode"])
	var data: Dictionary = _db_cache.get(tab_key, {})

	if not _db_cache.has(tab_key) or not _allows_entry_changes(tab_key, mode):
		return
	var added: Dictionary
	if mode == "loc":
		var new_key := _unused_id("UI_CUSTOM_", data)
		data[new_key] = {"ru": "", "en": ""}
		added = {"kind": "loc", "id": new_key}
	elif mode == "dict_items":
		var dict: Dictionary = data.get("items", {})
		var new_id := _unused_id("new_items_", dict)
		dict[new_id] = {
			"display_name": "Новый предмет", "item_type": "GENERIC", "short_label": "NEW",
			"icon_color": "#ffffff", "max_stack": 16, "weight": 0.2, "can_drop": true,
			"max_capacity": 100.0, "max_charge": 100.0,
			"short_description": "", "detailed_description": "", "usage_hint": ""
		}
		data["items"] = dict
		added = {"kind": "dict", "root": "items", "id": new_id}
	elif mode == "recipes":
		var arr: Array = data.get("workbench", [])
		var ids: Dictionary = {}
		for entry in arr:
			if entry is Dictionary:
				ids[str(entry.get("id", ""))] = true
		added = {"kind": "wb", "index": arr.size()}
		arr.append({
			"id": _unused_id("craft_new_", ids),
			"title": "Новый рецепт",
			"category": "Расходники",
			"out_item_id": "flare",
			"out_count": 1,
			"ingredients": [{"item_id": "ore_korit", "count": 1}]
		})
		data["workbench"] = arr

	ui["selected"] = added
	(ui["search"] as LineEdit).clear()
	_mark_dirty_key(tab_key)
	_refresh_list(tab_key)
	_set_status("Добавлена новая запись (не забудь нажать «Сохранить всё»)", Color(1.0, 0.88, 0.45))


func _on_delete_entry(tab_key: String) -> void:
	var ui: Dictionary = _tab_uis[tab_key]
	var meta = ui.get("selected")
	if typeof(meta) != TYPE_DICTIONARY:
		return
	if not _db_cache.has(tab_key) or not _allows_entry_changes(tab_key, ui["def"]["mode"]):
		return
	var data: Dictionary = _db_cache[tab_key]
	var kind: String = str(meta.get("kind", ""))
	if kind == "loc":
		data.erase(str(meta["id"]))
	elif kind == "dict":
		(data.get(str(meta["root"]), {}) as Dictionary).erase(str(meta["id"]))
	elif kind == "wb":
		var arr: Array = data.get("workbench", [])
		var i: int = int(meta["index"])
		if i >= 0 and i < arr.size():
			arr.remove_at(i)
		else:
			return
	else:
		return
	ui["selected"] = {}
	_mark_dirty_key(tab_key)
	_refresh_list(tab_key)
	_set_status("Запись удалена (не забудь нажать «Сохранить всё»)", Color(1.0, 0.72, 0.45))


# ── Генератор полей формы ─────────────────────────────────────

func _clear_form(box: VBoxContainer) -> void:
	for ch in box.get_children():
		box.remove_child(ch)
		ch.queue_free()


func _check_talent_balance() -> String:
	var cfg: Dictionary = _db_cache.get("talents", {})
	var problem: String = preload("res://scripts/data/talent_rules.gd").validate(cfg)
	if not problem.is_empty():
		return problem
	for material in [cfg.workshop.flare_material, cfg.workshop.patch_material]:
		if not _db_cache.get("items", {}).get("items", {}).has(material):
			return "Неизвестный материал " + str(material)
	return ""


func _build_talent_preview(form: VBoxContainer, section: String) -> void:
	var output := Label.new()
	output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var check := Button.new()
	check.text = "Проверить баланс и пересчитать пример"
	form.add_child(check)
	form.add_child(output)
	var refresh := func() -> void:
		var problem := _check_talent_balance()
		output.text = problem
		output.modulate = Color.ORANGE
		if not problem.is_empty():
			return
		var cfg: Dictionary = _db_cache.talents
		var rules := preload("res://scripts/data/talent_rules.gd")
		var goal := roundi(cfg.ranks["rank_%d" % int(cfg.progression.perk_rank)] * 1000)
		var support: int = rules.support_milli(cfg, goal)
		output.modulate = Color.AQUAMARINE
		output.text = "Перк от %.3f XP суммарно. Поддержка каждой ветки от %.3f XP." % [(goal + support * 2) / 1000.0, support / 1000.0]
		if section in rules.AREAS:
			for fraction: float in [0.0, 0.9, 1.0]:
				var held := roundi(cfg[section].cap_xp * fraction * 1000)
				output.text += "\nПри %.1f XP • порода %.3f • руда (1) %.3f • враг (25) %.3f" % [held / 1000.0, rules.reward(cfg, section, held, "rock", 1) / 1000.0, rules.reward(cfg, section, held, "ore", 1) / 1000.0, rules.reward(cfg, section, held, "kill", 25) / 1000.0]
	check.pressed.connect(refresh)
	refresh.call()


func _build_dict_form(parent: VBoxContainer, dict: Dictionary, multiline_strings: bool = false, owner_key: String = "", on_change: Callable = Callable()) -> void:
	var touch := func():
		if on_change.is_valid():
			on_change.call()
		_mark_dirty_key(owner_key)
	for k in dict.keys():
		var key_str: String = str(k)
		var val: Variant = dict[k]

		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 2)
		parent.add_child(card)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		card.add_child(row)

		var lbl := Label.new()
		lbl.text = key_str
		lbl.custom_minimum_size = Vector2(240, 0)
		row.add_child(lbl)

		if typeof(val) == TYPE_BOOL:
			var cb := CheckBox.new()
			cb.button_pressed = bool(val)
			cb.toggled.connect(func(v: bool):
				dict[k] = v
				touch.call()
			)
			row.add_child(cb)
		elif typeof(val) == TYPE_INT or typeof(val) == TYPE_FLOAT:
			var sp := SpinBox.new()
			sp.min_value = -9999.0
			sp.max_value = 99999.0
			sp.step = 0.0
			sp.allow_greater = true
			sp.allow_lesser = true
			sp.value = float(val)
			sp.custom_minimum_size = Vector2(160, 0)
			sp.value_changed.connect(func(v: float):
				dict[k] = v
				touch.call()
			)
			row.add_child(sp)
		elif typeof(val) == TYPE_STRING and (val as String).begins_with("#") and (val as String).length() in [7, 9]:
			var cp := ColorPickerButton.new()
			cp.color = Color(val as String)
			cp.edit_alpha = (val as String).length() == 9
			cp.custom_minimum_size = Vector2(120, 26)
			cp.color_changed.connect(func(c: Color):
				dict[k] = "#" + c.to_html(cp.edit_alpha)
				touch.call()
			)
			row.add_child(cp)
		elif typeof(val) == TYPE_STRING:
			if multiline_strings or key_str.contains("description") or key_str.contains("hint"):
				var te := TextEdit.new()
				te.text = str(val)
				te.custom_minimum_size = Vector2(420, 68)
				te.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				te.text_changed.connect(func():
					dict[k] = te.text
					touch.call()
				)
				row.add_child(te)
			else:
				var le := LineEdit.new()
				le.text = str(val)
				le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				le.text_changed.connect(func(t: String):
					dict[k] = t
					touch.call()
				)
				row.add_child(le)
		else:
			_add_json_field(card, key_str, val, func(new_val: Variant):
				dict[k] = new_val
				touch.call()
			)

		if FIELD_HINTS.has(key_str):
			var hint := Label.new()
			hint.text = "  ↳ " + str(FIELD_HINTS[key_str])
			hint.modulate = Color(0.62, 0.68, 0.76)
			hint.add_theme_font_size_override("font_size", 11)
			hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			card.add_child(hint)


func _add_json_field(parent: VBoxContainer, key_str: String, val: Variant, on_commit: Callable) -> void:
	var te := TextEdit.new()
	te.text = JSON.stringify(val, "\t", false, true)
	te.custom_minimum_size = Vector2(480, 120)
	te.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(te)

	var apply_btn := Button.new()
	apply_btn.text = "Применить JSON для «%s»" % key_str
	apply_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	apply_btn.pressed.connect(func():
		var parser := JSON.new()
		if parser.parse(te.text) != OK:
			_set_status("%s, строка %d — %s" % [key_str, parser.get_error_line(), parser.get_error_message()], Color.ORANGE)
			return
		var problem := _check_json_types(val, parser.data, key_str)
		if not problem.is_empty():
			_set_status(problem, Color.ORANGE)
			return
		on_commit.call(parser.data)
		_set_status("Поле «%s» обновлено (нажми «Сохранить всё»)" % key_str, Color(0.65, 0.92, 0.72))
	)
	parent.add_child(apply_btn)

static func _check_json_types(previous: Variant, updated: Variant, path: String) -> String:
	if typeof(previous) != typeof(updated):
		return "%s: ожидался тип %s" % [path, type_string(typeof(previous))]
	if previous is Dictionary:
		for key in previous:
			if updated.has(key):
				var problem := _check_json_types(previous[key], updated[key], path + "." + str(key))
				if not problem.is_empty():
					return problem
	elif previous is Array and not previous.is_empty():
		for i in range(updated.size()):
			var problem := _check_json_types(previous[mini(i, previous.size() - 1)], updated[i], "%s[%d]" % [path, i])
			if not problem.is_empty():
				return problem
	return ""
