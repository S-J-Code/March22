extends Node3D
# Координатор сессий: держит UI, SaveManager и ровно одну активную локацию.
# База и шахта — раздельные сцены; при переходе старая выгружается целиком.

const BASE_SCENE: PackedScene = preload("res://scenes/base.tscn")
const MINE_SCENE: PackedScene = preload("res://scenes/mine_level.tscn")

var players: Dictionary = {}
var ui_layer: CanvasLayer
var world_hover_ui: WorldHoverUI
var character_window: CharacterWindowUI
var hotbar: HotbarUI
var notification_feed: NotificationFeedUI
var top_buff_bar: TopBuffBarUI
var icon_baker: ItemIconBaker
var progression: ProgressionManager
var _live_doppelganger: PlayerZombie = null
var _previous_level: int = 0
var _session_active: bool = false
var loot_window: LootWindowUI
var inspect_window: ItemInspectWindowUI = null
var inspect_windows: Array[ItemInspectWindowUI] = []
const MAX_INSPECT_WINDOWS: int = 4
var chest_window: BaseChestWindowUI
var sorter_window: OreSorterWindowUI
var charger_window: BatteryChargerWindowUI
var workbench_window: WorkbenchWindowUI
var tooltip_ui: ItemTooltipUI
var context_menu_ui: ItemContextMenuUI
var codex_window: CodexWindowUI
var pause_menu: PauseMenuUI
var pause_input: PauseInputRouter
var window_stack: WindowStackManager

var save_manager: SaveManager
var sound_manager: SoundManager
var save_menu: SaveMenuUI
var elevator_panel: ElevatorPanelUI
var loading_screen: LoadingScreenUI

# ── Активная локация ──
var current_scene_root: Node3D = null
var base_world: BaseWorld = null
var mine_level: MineLevel = null
var mine_return_pad: MineReturnPad = null
var world_manager: WorldManager = null

var current_level: int = 0  # 0 = база, 1..N = уровни шахты
var selected_mine_level: int = 1
var _is_transitioning: bool = false

@onready var player: PlayerController = get_node_or_null("Player") as PlayerController


func _ready() -> void:
	if player == null:
		return

	player.add_to_group("player")
	players[1] = player

	save_manager = SaveManager.new()
	save_manager.name = "SaveManager"
	add_child(save_manager)

	sound_manager = SoundManager.new()
	sound_manager.name = "SoundManager"
	add_child(sound_manager)

	progression = ProgressionManager.new()
	progression.name = "ProgressionManager"
	add_child(progression)

	var inv: InventoryComponent = null
	if not player.has_node("InventoryComponent"):
		inv = load("res://scripts/inventory/inventory_component.gd").new()
		inv.name = "InventoryComponent"
		player.add_child(inv)
		player.inventory = inv
		inv.owner = player
	else:
		inv = player.get_node("InventoryComponent") as InventoryComponent
		player.inventory = inv

	hotbar = load("res://scripts/ui/hotbar_ui.gd").new() as HotbarUI
	hotbar.name = "HotbarUI"
	add_child(hotbar)
	hotbar.bind_inventory(inv)
	player.status_message.connect(_on_player_status_message)
	player.action_progress.connect(hotbar.show_cast_progress)

	if player.survival:
		player.survival.bind_inventory(inv)
		hotbar.bind_survival(player.survival)
	if player.stats:
		hotbar.bind_stats(player.stats)
	if player.survival:
		player.survival.bind_progression(progression)
	player.progression = progression

	ui_layer = CanvasLayer.new()
	ui_layer.layer = 10
	ui_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui_layer)

	world_hover_ui = WorldHoverUI.new()
	ui_layer.add_child(world_hover_ui)
	world_hover_ui.item_dropped_to_world.connect(player.drop_from_drag_data)

	notification_feed = NotificationFeedUI.new()
	notification_feed.name = "NotificationFeedUI"
	ui_layer.add_child(notification_feed)
	hotbar.status_feed = notification_feed

	top_buff_bar = TopBuffBarUI.new()
	top_buff_bar.name = "TopBuffBarUI"
	ui_layer.add_child(top_buff_bar)
	top_buff_bar.bind_sources(player.survival, inv, player.stats)

	character_window = CharacterWindowUI.new()
	character_window.name = "CharacterWindowUI"
	ui_layer.add_child(character_window)
	character_window.bind_inventory(inv)
	if player.survival:
		character_window.bind_survival(player.survival)
	if player.stats:
		character_window.bind_stats(player.stats)

	loot_window = LootWindowUI.new()
	loot_window.name = "LootWindowUI"
	ui_layer.add_child(loot_window)
	loot_window.bind_player_inventory(inv)

	chest_window = BaseChestWindowUI.new()
	chest_window.name = "BaseChestWindowUI"
	ui_layer.add_child(chest_window)
	chest_window.bind_player_inventory(inv)

	sorter_window = OreSorterWindowUI.new()
	sorter_window.name = "OreSorterWindowUI"
	ui_layer.add_child(sorter_window)
	sorter_window.bind_player_inventory(inv)

	charger_window = BatteryChargerWindowUI.new()
	charger_window.name = "BatteryChargerWindowUI"
	ui_layer.add_child(charger_window)
	charger_window.bind_player_inventory(inv)

	workbench_window = WorkbenchWindowUI.new()
	workbench_window.name = "WorkbenchWindowUI"
	ui_layer.add_child(workbench_window)

	elevator_panel = ElevatorPanelUI.new()
	elevator_panel.name = "ElevatorPanelUI"
	elevator_panel.position = Vector2(24, 150)
	elevator_panel.step_requested.connect(_on_elevator_step_requested)
	elevator_panel.descend_requested.connect(_on_elevator_descend_requested)
	elevator_panel.return_base_requested.connect(_on_return_to_base_requested)
	elevator_panel.unlock_requested.connect(_on_elevator_unlock_requested)
	ui_layer.add_child(elevator_panel)

	tooltip_ui = ItemTooltipUI.new()
	ui_layer.add_child(tooltip_ui)

	context_menu_ui = ItemContextMenuUI.new()
	ui_layer.add_child(context_menu_ui)

	loading_screen = LoadingScreenUI.new()
	loading_screen.name = "LoadingScreenUI"
	ui_layer.add_child(loading_screen)

	save_menu = SaveMenuUI.new()
	save_menu.name = "SaveMenuUI"
	save_menu.save_manager = save_manager
	save_menu.start_new_game_requested.connect(_on_start_new_game)
	save_menu.load_game_requested.connect(_on_load_game)
	ui_layer.add_child(save_menu)

	codex_window = CodexWindowUI.new()
	codex_window.name = "CodexWindowUI"
	ui_layer.add_child(codex_window)

	pause_menu = PauseMenuUI.new()
	pause_menu.name = "PauseMenuUI"
	pause_menu.resume_requested.connect(_close_pause_menu)
	pause_menu.codex_requested.connect(func():
		if codex_window:
			codex_window.open_codex()
	)
	pause_menu.save_and_menu_requested.connect(_on_save_and_menu_requested)
	ui_layer.add_child(pause_menu)

	pause_input = PauseInputRouter.new()
	pause_input.name = "PauseInputRouter"
	pause_input.escape_pressed.connect(_on_escape_pressed)
	ui_layer.add_child(pause_input)

	window_stack = WindowStackManager.new()
	for win in [character_window, loot_window, chest_window, sorter_window, charger_window, workbench_window]:
		win.window_opened.connect(window_stack.register_opened.bind(win))
		win.window_closed.connect(window_stack.register_closed.bind(win))

	for win in [character_window, loot_window, chest_window, sorter_window, charger_window]:
		win.slot_hovered.connect(tooltip_ui.show_for_slot)
		win.slot_unhovered.connect(tooltip_ui.hide_tooltip)
		win.slot_context_requested.connect(context_menu_ui.open_for_slot)

	context_menu_ui.action_selected.connect(_on_context_menu_action)

	player.inventory_toggled.connect(func(is_open: bool):
		if is_open:
			character_window.open_window()
		else:
			character_window.close_window()
	)
	character_window.window_closed.connect(func(): player.is_inventory_open = false)
	player.corpse_loot_requested.connect(loot_window.open_for_corpse)
	player.world_hover_changed.connect(_on_world_hover_changed)
	player.player_died_in_mine.connect(_on_player_died_in_mine)

	icon_baker = ItemIconBaker.new()
	icon_baker.name = "ItemIconBaker"
	icon_baker.icons_baked.connect(_on_icons_baked)
	add_child(icon_baker)

	_set_gameplay_active(false)
	save_menu.refresh_slot_info()
	save_menu.visible = true


func _on_player_status_message(text: String, duration: float = 2.0) -> void:
	if notification_feed == null or not is_instance_valid(notification_feed):
		return
	notification_feed.push_message(text, maxf(duration, 1.2), _status_message_color(text))


func _status_message_color(text: String) -> Color:
	var low: String = text.to_lower()
	for word in ["разгермет", "пробо", "опасн", "закрыт", "тревог", "недостаточ", "разряжен", "нет места", "полн"]:
		if low.contains(word):
			return Color(1.0, 0.36, 0.30)
	for word in ["пробит", "открыт", "опыт", "xp", "уровень", "заправлен", "создано"]:
		if low.contains(word):
			return Color(1.0, 0.84, 0.30)
	return Color(0.90, 0.93, 0.98)


func _on_icons_baked() -> void:
	for w in [hotbar, character_window, loot_window, chest_window, sorter_window, charger_window, workbench_window]:
		if w == null or not is_instance_valid(w):
			continue
		if w.has_method("_refresh_all"):
			w.call("_refresh_all")
		elif w.has_method("_refresh"):
			w.call("_refresh")
	for w in inspect_windows:
		if is_instance_valid(w) and w.has_method("_refresh_all"):
			w.call("_refresh_all")


func _set_gameplay_active(active: bool) -> void:
	if player:
		player.set_physics_process(active)
		player.set_process_unhandled_input(active)


func _save_all_state() -> void:
	if save_manager == null or save_manager.data.is_empty():
		return
	if player and player.inventory:
		save_manager.capture_player_inventory(player.inventory)
	if player and player.stats:
		save_manager.capture_player_stats(player.stats)
	if player and player.survival:
		save_manager.capture_player_survival(player.survival)
	if progression:
		save_manager.capture_progression(progression)
	if base_world and is_instance_valid(base_world):
		save_manager.capture_base_stations(base_world)
	if current_level > 0 and world_manager and is_instance_valid(world_manager):
		save_manager.capture_level_flares(current_level, world_manager)
		save_manager.capture_level_entities(current_level, world_manager)
	save_manager.save_game()


func _on_terrain_modified(pos: Vector3, radius: float, strength: float, mat_id: int) -> void:
	if current_level <= 0:
		return
	save_manager.record_dig_event(current_level, pos, radius, strength, mat_id)


# ─── Escape: база знаний -> пауза -> снятие паузы ─────────────
func _on_escape_pressed() -> void:
	if _is_transitioning or player == null:
		return
	if save_menu != null and save_menu.visible:
		return
	if loading_screen != null and loading_screen.visible:
		return
	if codex_window != null and codex_window.visible:
		codex_window.close_codex()
		return
	if window_stack != null and window_stack.pop_top_window():
		if tooltip_ui != null:
			tooltip_ui.hide_tooltip()
		return
	if pause_menu != null and pause_menu.visible:
		_close_pause_menu()
	else:
		_open_pause_menu()


func _open_pause_menu() -> void:
	get_tree().paused = true
	pause_menu.open_pause(current_level > 0, current_level)


func _close_pause_menu() -> void:
	pause_menu.close_pause()
	get_tree().paused = false


func _on_save_and_menu_requested() -> void:
	if _session_active:
		_save_all_state()
	_session_active = false
	get_tree().paused = false
	pause_menu.close_pause()
	if codex_window != null:
		codex_window.close_codex()
	if character_window != null and character_window.visible:
		character_window.close_window()
	_unload_current_location()
	if save_manager != null:
		save_manager.data.clear()
	current_level = 0
	_previous_level = 0
	_live_doppelganger = null
	_set_gameplay_active(false)
	save_menu.refresh_slot_info()
	save_menu.visible = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _session_active:
			_save_all_state()


func _on_start_new_game(slot: String) -> void:
	save_manager.create_new_game(slot)
	# Полный сброс состояния игрока, чтобы ничего не перетекло из предыдущего слота
	if player and player.inventory:
		player.inventory.reset_to_starter()
	if player and player.stats:
		player.stats.load_save_data({})
	if progression:
		progression.load_save_data({})
	_apply_progression()
	if player and player.survival:
		player.survival.reset_suit()
	selected_mine_level = 1
	current_level = 0
	_previous_level = 0
	_live_doppelganger = null
	_session_active = true
	save_menu.visible = false
	_enter_level_session(0, false)


func _on_load_game(slot: String) -> void:
	if not save_manager.load_game(slot):
		return
	if player and player.inventory:
		save_manager.restore_player_inventory(player.inventory)
	if player and player.stats:
		save_manager.restore_player_stats(player.stats)
	if progression:
		save_manager.restore_progression(progression)
	_apply_progression()
	if player and player.survival:
		save_manager.restore_player_survival(player.survival)
	_live_doppelganger = null
	_session_active = true
	save_menu.visible = false
	var saved_lvl: int = clampi(int(save_manager.data.get("current_level", 0)), 0, SaveManager.MAX_MINE_LEVEL)
	var max_unlocked: int = progression.max_unlocked_level if progression else 1
	selected_mine_level = clampi(int(save_manager.data.get("selected_level", 1)), 1, max_unlocked)
	# Ставим current_level = saved_lvl до входа, чтобы при загрузке в шахте не срабатывало _heal_tunnels()
	current_level = saved_lvl
	_enter_level_session(saved_lvl, false)


# ─── Переход между локациями ──────────────────────────────────
func _enter_level_session(target_level: int, save_before_leave: bool = true) -> void:
	if _is_transitioning:
		return
	if save_before_leave and _session_active:
		_save_all_state()
	_is_transitioning = true
	_set_gameplay_active(false)
	elevator_panel.visible = false

	var clean_lvl: int = maxi(0, target_level)
	var session_title: String = "СЕССИЯ: БАЗА" if clean_lvl == 0 else "СЕССИЯ: ПОДЗЕМЕЛЬЕ (УР. %d)" % clean_lvl
	loading_screen.show_loading(session_title, "Сохранение состояния...", 15.0)
	await get_tree().process_frame

	_previous_level = current_level
	current_level = clean_lvl
	save_manager.data["current_level"] = current_level
	if progression:
		save_manager.data["max_unlocked_level"] = progression.max_unlocked_level

	loading_screen.set_progress("Выгрузка предыдущей локации...", 35.0)
	_unload_current_location()
	await get_tree().process_frame

	if current_level == 0:
		loading_screen.set_progress("Загрузка базы...", 55.0)
		await get_tree().process_frame
		_load_base_world()
	else:
		loading_screen.set_progress("Генерация чанков и восстановление мира...", 55.0)
		await get_tree().process_frame
		_load_mine_level(current_level)

	# Сразу фиксируем актуальное состояние нового/загруженного слота на диск
	_save_all_state()
	loading_screen.set_progress("Готово", 95.0)
	await get_tree().process_frame

	_sync_elevator_ui()
	loading_screen.hide_loading()
	_set_gameplay_active(true)
	_is_transitioning = false


func _unload_current_location() -> void:
	if loot_window != null and loot_window.visible:
		loot_window.close_window()
	for win in [chest_window, sorter_window, charger_window, workbench_window]:
		if win != null and win.visible:
			win.close_window()
	if tooltip_ui != null:
		tooltip_ui.hide_tooltip()
	if world_hover_ui != null:
		world_hover_ui.hide_world_hint()
	if player != null:
		player.world_manager = null

	if current_scene_root != null and is_instance_valid(current_scene_root):
		current_scene_root.queue_free()
	current_scene_root = null
	base_world = null
	mine_level = null
	mine_return_pad = null
	world_manager = null
	if sound_manager:
		sound_manager.bind_context(null, player)
		sound_manager.set_loop_active("ambient", false)
		sound_manager.set_loop_active("drill", false)
		sound_manager.set_loop_active("flamer", false)
	elevator_panel.visible = false


func _load_base_world() -> void:
	var instance: Node = BASE_SCENE.instantiate()
	base_world = instance as BaseWorld
	if base_world == null:
		push_error("base.tscn: корневой узел должен быть BaseWorld")
		instance.queue_free()
		return

	base_world.name = "BaseWorld"
	current_scene_root = base_world
	add_child(base_world)

	if base_world.chest != null:
		base_world.chest.open_ui_requested.connect(func(ch):
			chest_window.open_for_chest(ch)
			character_window.open_window()
		)
	if base_world.ore_sorter != null:
		base_world.ore_sorter.open_ui_requested.connect(func(sr):
			sorter_window.open_for_sorter(sr)
			character_window.open_window()
		)
	if base_world.battery_charger != null:
		base_world.battery_charger.open_ui_requested.connect(func(bg):
			charger_window.open_for_charger(bg)
			character_window.open_window()
		)

	if base_world.workbench != null:
		base_world.workbench.open_ui_requested.connect(func(_wb):
			workbench_window.open_workbench(player.inventory, player.survival, base_world.chest, progression)
			character_window.open_window()
		)

	if base_world.elevator_pad != null:
		base_world.elevator_pad.level_selected_changed.connect(_on_pad_level_changed)
		base_world.elevator_pad.descend_requested.connect(_on_elevator_descend_requested)
		base_world.elevator_pad.return_to_base_requested.connect(_on_return_to_base_requested)

	save_manager.restore_base_stations(base_world)
	_apply_progression()
	if base_world.elevator_pad != null:
		selected_mine_level = clampi(base_world.elevator_pad.selected_level, 1, SaveManager.MAX_MINE_LEVEL)

	if sound_manager:
		sound_manager.bind_context(null, player)
		sound_manager.set_loop_active("ambient", false)

	if player:
		player.world_manager = null
		player.velocity = Vector3.ZERO
		player.global_position = base_world.get_spawn_position()
		player.status_message.emit("Вы на базе", 1.8)


func _load_mine_level(level_num: int) -> void:
	var lvl_seed: int = save_manager.get_level_seed(level_num)

	var instance: Node = MINE_SCENE.instantiate()
	mine_level = instance as MineLevel
	if mine_level == null:
		push_error("mine_level.tscn: корневой узел должен быть MineLevel")
		instance.queue_free()
		return

	mine_level.name = "MineLevel"
	mine_level.configure_level(level_num, lvl_seed)
	current_scene_root = mine_level
	add_child(mine_level)

	world_manager = mine_level.world_manager
	world_manager.terrain_modified.connect(_on_terrain_modified)
	world_manager.enemy_killed.connect(_on_enemy_killed)
	mine_return_pad = mine_level.return_pad
	mine_level.return_to_base_requested.connect(_on_return_to_base_requested)

	if _previous_level == 0:
		_heal_tunnels(level_num)
	save_manager.apply_saved_deltas_to_world(level_num, world_manager)
	save_manager.restore_level_flares(level_num, world_manager)
	save_manager.restore_level_entities(level_num, world_manager)
	_spawn_doppelganger(level_num)

	if sound_manager:
		sound_manager.bind_context(world_manager, player)
		sound_manager.set_loop_active("ambient", true, 1.0)

	if player:
		player.world_manager = world_manager
		player.velocity = Vector3.ZERO
		player.global_position = mine_level.get_spawn_position()
		world_manager.update_chunks_around([player.global_position])
		player.status_message.emit("Уровень %d (сид %d)" % [level_num, lvl_seed], 2.2)


# ─── Бур-лифт ─────────────────────────────────────────────────
func _on_pad_level_changed(lvl: int, _depth_m: float) -> void:
	selected_mine_level = lvl
	_sync_elevator_ui()


func _on_elevator_step_requested(delta_lvl: int) -> void:
	if current_level == 0 and base_world != null and is_instance_valid(base_world) and base_world.elevator_pad != null:
		base_world.elevator_pad.step_level(delta_lvl)
		selected_mine_level = base_world.elevator_pad.selected_level
	else:
		selected_mine_level = clampi(selected_mine_level + delta_lvl, 1, SaveManager.MAX_MINE_LEVEL)
	_sync_elevator_ui()


func _on_elevator_descend_requested(target_level: int) -> void:
	if _is_transitioning:
		return
	if sound_manager:
		sound_manager.play_2d("elevator_hum", -12.0, 0.04, 200)
	selected_mine_level = clampi(target_level, 1, SaveManager.MAX_MINE_LEVEL)
	if progression != null and selected_mine_level > progression.max_unlocked_level:
		if player:
			player.status_message.emit("Уровень -%d закрыт: пробейте бур-лифт." % selected_mine_level, 2.5)
		return
	_enter_level_session(selected_mine_level)


func _on_return_to_base_requested() -> void:
	if _is_transitioning:
		return
	if sound_manager:
		sound_manager.play_2d("elevator_hum", -12.0, 0.04, 200)
	_enter_level_session(0)


func _sync_elevator_ui() -> void:
	if elevator_panel == null or _is_transitioning or player == null:
		return

	var near_pad: bool = false
	if current_level == 0:
		if base_world != null and is_instance_valid(base_world) and base_world.elevator_pad != null:
			var pad := base_world.elevator_pad
			selected_mine_level = clampi(pad.selected_level, 1, SaveManager.MAX_MINE_LEVEL)
			var dist_xz: float = Vector2(
				player.global_position.x - pad.global_position.x,
				player.global_position.z - pad.global_position.z
			).length()
			near_pad = pad.player_on_pad or (dist_xz <= 2.0)
	else:
		if mine_return_pad != null and is_instance_valid(mine_return_pad):
			var dist_xz: float = Vector2(
				player.global_position.x - mine_return_pad.global_position.x,
				player.global_position.z - mine_return_pad.global_position.z
			).length()
			near_pad = dist_xz <= 2.0

	elevator_panel.visible = near_pad
	if near_pad:
		var shown_lvl: int = selected_mine_level if current_level == 0 else current_level
		var max_unlocked: int = progression.max_unlocked_level if progression else 1
		elevator_panel.update_state(shown_lvl, current_level > 0, max_unlocked)
		if current_level == 0 and progression != null and player != null and player.inventory != null:
			var nxt: int = progression.get_next_unlock_level()
			if nxt > 0:
				var chest: BaseStationsImpl.BaseChest = base_world.chest if (base_world != null and is_instance_valid(base_world)) else null
				var recipe: Array = progression.get_elevator_unlock_recipe(nxt)
				var avail: Dictionary = {}
				for ing in recipe:
					avail[str(ing["item_id"])] = CraftRecipes.count_item_available(str(ing["item_id"]), player.inventory, chest)
				elevator_panel.update_unlock_info(recipe, avail)
			else:
				elevator_panel.update_unlock_info([], {})


func _process(_delta: float) -> void:
	if _is_transitioning:
		return

	if player and world_manager and current_level > 0:
		world_manager.update_chunks_around([player.global_position])

	_sync_elevator_ui()
	_update_beacon()

	if loot_window and loot_window.visible:
		var corpse: Node = loot_window.current_corpse
		if corpse == null or not is_instance_valid(corpse):
			loot_window.close_window()
			tooltip_ui.hide_tooltip()
		else:
			var dist: float = player.global_position.distance_to((corpse as Node3D).global_position)
			if dist > player.interact_distance + 0.5:
				loot_window.close_window()
				tooltip_ui.hide_tooltip()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("item_drop"):
		if player is PlayerController:
			player.drop_selected_item()


func _on_enemy_killed(enemy_id: String, xp_reward: int) -> void:
	if player == null or player.stats == null:
		return
	player.stats.add_xp(xp_reward if xp_reward > 0 else 25, "kill:" + enemy_id)


# ── Цена смерти: потеря снаряжения, двойник, Резонанс Сущности ──

func _on_player_died_in_mine(death_pos: Vector3) -> void:
	if _is_transitioning or player == null or player.inventory == null:
		return
	var lvl: int = current_level
	var inv: InventoryComponent = player.inventory

	var loot: Array[Dictionary] = _collect_droppable_gear(inv)
	_clear_droppable_gear(inv)
	_give_emergency_kit(inv)
	if player.survival:
		player.survival.reset_suit()
	_set_equipped_charge_ratio(inv, 0.5)

	var respawn_note: String = ""
	if Vector2(death_pos.x, death_pos.z).length() > 8.0:
		save_manager.set_doppelganger(lvl, death_pos, loot)
		respawn_note = " Ваш оживший труп бродит на уровне -%d." % lvl
	save_manager.add_resonance(1)

	player.status_message.emit("Разгерметизация! Сущность вернула вас на базу." + respawn_note, 4.0)
	_enter_level_session(0)


func _collect_droppable_gear(inv: InventoryComponent) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if inv == null:
		return out

	# 1. Предметы из рюкзака, пояса и нагрудных карманов
	for c_id in ["backpack", "belt", "chest"]:
		var arr: Array[Dictionary] = inv.backpack_slots if c_id == "backpack" \
			else (inv.belt_slots if c_id == "belt" else inv.chest_slots)
		for sd in arr:
			var it: ItemData = sd.get("item") as ItemData
			if it != null and it.can_drop:
				out.append({
					"item": it,
					"count": int(sd.get("count", 1)),
					"meta": (sd.get("meta", {}) as Dictionary).duplicate(true),
				})

	# 2. Экипировка вокруг персонажа, руки и сам рюкзак
	for cid in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
		var es: Dictionary = inv.get_slot(cid, 0)
		var eit: ItemData = es.get("item") as ItemData
		if eit != null and eit.can_drop:
			var meta_copy: Dictionary = (es.get("meta", {}) as Dictionary).duplicate(true)
			# Вещи из рюкзака уже собраны выше — очищаем внутренние слоты, чтобы не было дюпа
			if cid == "backpack_equip":
				meta_copy["slots"] = []
			out.append({
				"item": eit,
				"count": int(es.get("count", 1)),
				"meta": meta_copy,
			})

	return out


func _clear_droppable_gear(inv: InventoryComponent) -> void:
	if inv == null:
		return

	# Сохраняем несбрасываемые предметы (например, Дезинтегратор), если они лежали внутри рюкзака
	var saved_undroppable: Array[Dictionary] = []
	for i in range(inv.backpack_slots.size()):
		var sd: Dictionary = inv.backpack_slots[i]
		var it: ItemData = sd.get("item") as ItemData
		if it == null:
			continue
		if it.can_drop:
			inv.backpack_slots[i] = inv._empty_slot()
			inv._relink_or_clear_empty_ref("backpack", i, it.id)
		else:
			saved_undroppable.append({
				"item": it,
				"count": int(sd.get("count", 1)),
				"meta": (sd.get("meta", {}) as Dictionary).duplicate(true),
			})

	# Очищаем пояс и нагрудные карманы
	for c_id in ["belt", "chest"]:
		var arr: Array[Dictionary] = inv.belt_slots if c_id == "belt" else inv.chest_slots
		for i in range(arr.size()):
			var it: ItemData = arr[i].get("item") as ItemData
			if it != null and it.can_drop:
				arr[i] = inv._empty_slot()
				inv._relink_or_clear_empty_ref(c_id, i, it.id)

	# Очищаем экипировку, руки и слот рюкзака
	for cid in InventoryComponent.SINGLE_EQUIP_CONTAINERS:
		var eit: ItemData = inv.get_slot(cid, 0).get("item") as ItemData
		if eit == null or not eit.can_drop:
			continue
		inv.set_slot_direct(cid, 0, inv._empty_slot())
		inv._relink_or_clear_empty_ref(cid, 0, eit.id)

	# Возвращаем спасённые несбрасываемые предметы (в пустую руку или на пояс)
	for sd in saved_undroppable:
		var it: ItemData = sd["item"] as ItemData
		if InventoryComponent.is_hand_weapon_type(it.item_type) and inv.hand_right_slot.get("item") == null:
			inv.set_slot_direct("hand_right", 0, sd)
		else:
			inv.add_item(it, int(sd["count"]), sd["meta"])

	inv.inventory_changed.emit()
	inv.canisters_changed.emit(inv.get_ore_fill(), inv.get_slag_fill())


func _give_emergency_kit(inv: InventoryComponent) -> void:
	if inv == null:
		return
	var ore := ItemData.new()
	ore.id = "ore_canister"
	ore.display_name = "Канистра руды"
	ore.item_type = ItemData.ItemType.ORE_CANISTER
	ore.max_stack = 1
	ore.weight = 1.0
	ore.icon_color = Color(0.2, 0.6, 0.9)
	ore.short_label = "ORE"
	ore.short_description = "Аварийная канистра со склада базы."
	inv.ore_canister_slot = {"item": ore, "count": 1, "meta": {"capacity": 100.0, "total": 0.0, "ores": {}}}

	var slag := ItemData.new()
	slag.id = "slag_canister"
	slag.display_name = "Бак шлака"
	slag.item_type = ItemData.ItemType.SLAG_CANISTER
	slag.max_stack = 1
	slag.weight = 0.9
	slag.icon_color = Color(0.9, 0.45, 0.15)
	slag.short_label = "SLG"
	slag.short_description = "Аварийный бак со склада базы."
	inv.slag_canister_slot = {"item": slag, "count": 1, "meta": {"capacity": 100.0, "slag": 0.0}}

	var o2 := ItemData.new()
	o2.id = "o2_tank"
	o2.display_name = "Баллон O2"
	o2.item_type = ItemData.ItemType.O2_TANK
	o2.max_stack = 1
	o2.weight = 1.2
	o2.max_charge = 100.0
	o2.icon_color = Color(0.3, 0.85, 1.0)
	o2.short_label = "O2"
	o2.short_description = "Аварийный баллон, заправлен наполовину."
	inv.o2_tank_slot = {"item": o2, "count": 1, "meta": {"charge": 50.0, "max_charge": 100.0}}

	var bat := ItemData.new()
	bat.id = "battery"
	bat.display_name = "Аккумулятор"
	bat.item_type = ItemData.ItemType.BATTERY
	bat.max_stack = 1
	bat.weight = 1.0
	bat.max_charge = 100.0
	bat.icon_color = Color(1.0, 0.85, 0.2)
	bat.short_label = "BAT"
	bat.short_description = "Аварийная ячейка, заряжена наполовину."
	inv.battery_slot = {"item": bat, "count": 1, "meta": {"charge": 50.0, "max_charge": 100.0}}

	inv.inventory_changed.emit()
	inv.canisters_changed.emit(inv.get_ore_fill(), inv.get_slag_fill())


func _set_equipped_charge_ratio(inv: InventoryComponent, ratio: float) -> void:
	if inv == null:
		return
	if inv.o2_tank_slot.get("item") != null:
		inv.o2_tank_slot.meta["charge"] = float(inv.o2_tank_slot.meta.get("max_charge", 100.0)) * ratio
	if inv.battery_slot.get("item") != null:
		inv.battery_slot.meta["charge"] = float(inv.battery_slot.meta.get("max_charge", 100.0)) * ratio
	inv.inventory_changed.emit()


# ── Зашивание тоннелей и оживший двойник ─────────────────────

func _heal_tunnels(level_num: int) -> void:
	var all: Dictionary = save_manager.data.get("world_deltas", {})
	var deltas: Array = all.get(str(level_num), [])
	if deltas.is_empty():
		return
	var resonance: int = save_manager.get_resonance()
	var seed_val: int = level_num * 7919 + int(save_manager.data.get("master_seed", 0)) + resonance * 104729
	var res: Dictionary = TunnelHealer.heal_level_deltas(deltas, resonance, seed_val)
	var healed: int = int(res["healed_count"])
	if healed <= 0:
		return
	all[str(level_num)] = res["deltas"]
	save_manager.data["world_deltas"] = all
	if player:
		player.status_message.emit("Сущность затянула часть старых тоннелей (%d ходов)." % healed, 3.5)


func _spawn_doppelganger(level_num: int) -> void:
	_live_doppelganger = null
	if world_manager == null or not save_manager.has_doppelganger():
		return
	var rec: Dictionary = save_manager.get_doppelganger()
	if int(rec.get("level", 0)) != level_num:
		return
	var pos := Vector3(float(rec.get("x", 0.0)), 0.0, float(rec.get("z", 0.0)))
	var z: PlayerZombie = world_manager.spawn_enemy_at(pos, "", "player_zombie") as PlayerZombie
	if z == null:
		return
	var slots: Array[Dictionary] = SaveManager.deserialize_slot_array(rec.get("slots", []), PlayerZombie.DOUBLE_LOOT_SLOTS)
	z.set_carried_loot(slots)
	z.doppelganger_killed.connect(_on_doppelganger_killed)
	_live_doppelganger = z
	if player:
		player.status_message.emit("Маячок костюма ловит сигнал: ваш труп где-то рядом.", 3.0)


func _on_doppelganger_killed(_level_num: int) -> void:
	_live_doppelganger = null
	save_manager.clear_doppelganger()
	save_manager.add_resonance(-1)
	save_manager.save_game()
	if player:
		player.status_message.emit("Двойник уничтожен. Резонанс Сущности ослаб.", 3.0)


func _update_beacon() -> void:
	if hotbar == null:
		return
	if _live_doppelganger == null or not is_instance_valid(_live_doppelganger):
		_live_doppelganger = null
		hotbar.update_beacon(null, player)
		return
	hotbar.update_beacon(_live_doppelganger, player)


func _apply_progression() -> void:
	if progression == null:
		return
	if player and player.survival:
		player.survival.bind_progression(progression)
	if base_world != null and is_instance_valid(base_world) and base_world.ore_sorter != null:
		base_world.ore_sorter.sort_speed = progression.get_sorter_speed()


func _on_elevator_unlock_requested() -> void:
	if progression == null or player == null or player.inventory == null:
		return
	var chest: BaseStationsImpl.BaseChest = base_world.chest if (base_world != null and is_instance_valid(base_world)) else null
	if not progression.unlock_next_level(player.inventory, chest):
		player.status_message.emit("Недостаточно ресурсов для пробития бур-лифта.", 2.5)
		return
	save_manager.data["max_unlocked_level"] = progression.max_unlocked_level
	save_manager.save_game()
	selected_mine_level = progression.max_unlocked_level
	player.status_message.emit("Бур-лифт пробит! Открыт уровень -%d." % progression.max_unlocked_level, 3.0)
	_sync_elevator_ui()


func _on_world_hover_changed(target: Node, in_range: bool) -> void:
	if target == null or not is_instance_valid(target):
		world_hover_ui.hide_world_hint()
		return
	if target.is_in_group("lootable_corpses"):
		var title: String = str(target.get("corpse_display_name"))
		var has_loot: bool = target.has_any_loot()
		if not has_loot:
			world_hover_ui.show_world_hint(title + " (пусто)", "", "")
		elif in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — облутать", "🎒")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")
	elif target.is_in_group("world_pickups"):
		var title: String = target.get_hover_title()
		if in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — подобрать", "✋")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")
	elif target.is_in_group("base_stations"):
		var title: String = target.get_hover_title() if target.has_method("get_hover_title") else str(target.get("display_name"))
		if in_range:
			world_hover_ui.show_world_hint(title, "ЛКМ — использовать", "⚙")
		else:
			world_hover_ui.show_world_hint(title, "Подойдите ближе", "")


# ── Окна осмотра: своё окно на каждый предмет, открытые не закрываются ──

func _open_inspect(slot_data: Dictionary) -> void:
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null or ui_layer == null:
		return
	for w in inspect_windows:
		if is_instance_valid(w) and w.get_inspected_item_id() == item.id:
			w.inspect_slot(slot_data)
			inspect_window = w
			return
	while inspect_windows.size() >= MAX_INSPECT_WINDOWS:
		var oldest: ItemInspectWindowUI = inspect_windows.pop_front()
		if is_instance_valid(oldest):
			oldest.close_window()
			oldest.queue_free()
	_create_inspect_window().inspect_slot(slot_data)


func _create_inspect_window() -> ItemInspectWindowUI:
	var slot: int = 0
	while slot < MAX_INSPECT_WINDOWS:
		var wid: String = _inspect_window_id(slot)
		var busy: bool = false
		for w in inspect_windows:
			if is_instance_valid(w) and w.window_id == wid:
				busy = true
				break
		if not busy:
			break
		slot += 1
	var win := ItemInspectWindowUI.new()
	win.name = "ItemInspectWindowUI"
	win.window_id = _inspect_window_id(slot)
	win.cascade_index = slot
	ui_layer.add_child(win)
	if window_stack != null:
		win.window_opened.connect(window_stack.register_opened.bind(win))
		win.window_closed.connect(window_stack.register_closed.bind(win))
	win.window_closed.connect(func(): inspect_windows.erase(win))
	inspect_windows.append(win)
	inspect_window = win
	return win


func _inspect_window_id(slot: int) -> String:
	return "item_inspect" if slot == 0 else "item_inspect_%d" % (slot + 1)


func _take_slot_from_loot_owner(owner: Node, slot_idx: int) -> void:
	if player == null or player.inventory == null:
		return
	var sd: Dictionary = owner.get_loot_slot(slot_idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = player.inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		owner.set_loot_slot(slot_idx, player.inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		owner.set_loot_slot(slot_idx, sd)


func _on_context_menu_action(action_id: int, ctx: Dictionary) -> void:
	if tooltip_ui:
		tooltip_ui.hide_tooltip()
	if player == null or player.inventory == null:
		return
	var container_id: String = str(ctx.get("container_id", ""))
	var slot_idx: int = int(ctx.get("slot_index", -1))
	var slot_data: Dictionary = ctx.get("slot_data", {})

	match action_id:
		ItemContextMenuUI.ActionId.INSPECT:
			_open_inspect(slot_data)
		ItemContextMenuUI.ActionId.TAKE_LOOT:
			var loot_owner: Node = ctx.get("loot_owner") as Node
			if loot_owner != null and is_instance_valid(loot_owner) and loot_owner.has_method("get_loot_slot"):
				_take_slot_from_loot_owner(loot_owner, slot_idx)
			elif loot_window:
				loot_window.take_single_slot(slot_idx)
		ItemContextMenuUI.ActionId.EAT_DRINK, ItemContextMenuUI.ActionId.USE:
			if player.has_method("use_slot_item"):
				player.use_slot_item(container_id, slot_idx)
		ItemContextMenuUI.ActionId.EQUIP:
			var tc: String = container_id
			var ti: int = slot_idx
			if tc == "hotbar":
				var t: Dictionary = player.inventory.get_hotbar_target(slot_idx)
				tc = str(t["container"]); ti = int(t["index"])
			if not tc.is_empty():
				player.inventory.quick_swap_equipment_from(tc, ti)
		ItemContextMenuUI.ActionId.UNEQUIP:
			if player.inventory.has_method("unequip_to_backpack"):
				player.inventory.unequip_to_backpack(container_id)
		ItemContextMenuUI.ActionId.DROP:
			if player.has_method("drop_specific_slot"):
				player.drop_specific_slot(container_id, slot_idx)
		ItemContextMenuUI.ActionId.CLEAR_HOTBAR:
			player.inventory.clear_hotbar_link(slot_idx)
		ItemContextMenuUI.ActionId.UNLOAD:
			var uc: String = container_id
			var ui: int = slot_idx
			if uc == "hotbar":
				var tu: Dictionary = player.inventory.get_hotbar_target(slot_idx)
				uc = str(tu["container"]); ui = int(tu["index"])
			if not uc.is_empty():
				var res: Dictionary = player.inventory.unload_weapon_ref(uc, ui)
				player.status_message.emit(str(res.get("msg", "")), 1.6)
