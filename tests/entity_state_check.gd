extends Node

var _failures: int = 0
const Director = preload("res://scripts/world/entity_director.gd")
const Backfill = preload("res://scripts/world/entity_backfill.gd")
const Nodes = preload("res://scripts/world/entity_nodes.gd")
const Finale = preload("res://scripts/world/entity_finale.gd")
const Main = preload("res://scripts/main.gd")


class PocketWorld:
	var active_chunks: Dictionary = {Vector2i(1, 1): true}
	var openings: Dictionary = {Vector2i(20, 20): true, Vector2i(21, 20): true}
	var wet: bool = false

	func _get_cached_density(x: int, z: int) -> int:
		return 0 if openings.has(Vector2i(x, z)) else 255

	func _get_cached_liquid(_x: int, _z: int) -> Vector2i:
		return Vector2i(0, 10 if wet else 0)

	func is_cell_walkable_cached(x: int, z: int) -> bool:
		return openings.has(Vector2i(x, z))


class EpisodeWitness:
	var current_level: int = 1
	var sounds: Array[String] = []
	var flare: bool = false
	var filled: Array[Vector3] = []

	func _entity_can_show_reply(_position: Vector3, _distance: float) -> bool:
		return true

	func _entity_flare_near(_position: Vector3, _distance: float) -> bool:
		return flare

	func _emit_entity_episode(sound_id: String, _position: Vector3) -> void:
		sounds.append(sound_id)

	func _entity_record_reply() -> void:
		pass

	func _try_entity_reply_fill(position: Vector3) -> void:
		filled.append(position)


func _ready() -> void:
	_check_rules()
	_check_mine_kill_power()
	_check_migration()
	_check_attention_and_reply()
	_check_attention_raid_transitions()
	_check_backfill()
	_check_network_fill_versions()
	_check_tide_and_nodes()
	_check_finale()
	var audio := SoundManager.new()
	add_child(audio)
	var wake := audio.get_stream("ent_pod_wake") as AudioStreamRandomizer
	_check(wake != null and wake.streams_count == 2, "both Cocoon wake variants load in SoundManager")
	for id in ["ent_wall_reply", "ent_gravel_flow", "ent_backfill_stop"]:
		_check(audio.has_sound(id), "imported entity sound: " + id)
	for id in ["ent_possession_seek", "ent_possession_bind", "ent_possession_leave",
			"ent_possession_break", "ent_flare_starve_mid", "ent_flare_out", "ent_flare_saved"]:
		_check(audio.has_sound(id), "imported entity sound: " + id)
	for id in ["ent_tide_warning", "ent_tide_wave", "ent_node_extract", "ent_node_shatter",
			"ent_cargo_step", "ent_altar_burn", "ent_surface_breath", "ent_second_breath"]:
		_check(audio.has_sound(id), "E-5 sound: " + id)
	for aspect: String in Nodes.ASPECTS:
		_check(audio.has_sound("ent_node_pulse_" + aspect) and audio.has_sound("ent_seal_set_" + aspect),
			"aspect sounds: " + aspect)
	var station := preload("res://scripts/world/entity_node_station.gd").new()
	station.aspect = "reaper"
	add_child(station)
	station.set_trial_active(true)
	_check(station.get_child_count() > 2, "node and predecessor trial visuals instantiate")
	station.set_trial_active(false)
	station.queue_free()
	_check_possession_health()
	print("ENTITY STATE failures=", _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _check_finale() -> void:
	for power: int in [20, 39, 40, 59, 60, 79, 80, 100]:
		for mask in 16:
			var state := EntityState.migrate({})
			state.power = power
			state.deepest_unlocked = 5
			state["seals"] = {}
			for index in Nodes.ASPECTS.size():
				if mask & (1 << index):
					state.seals[Nodes.ASPECTS[index]] = true
			var profile := Finale.preview(state)
			var threats: Array = profile.threats
			var budget := int(power >= 40) + int(power >= 60) + int(power >= 80)
			if threats.is_empty():
				budget = 0
			_check(threats.size() + (profile.seals as Array).size() == 4, "all aspects accounted for")
			_check(int(profile.repeat_budget) == budget and bool(profile.base_task), "repeat budget and base task")
			_check(bool(profile.reaper_heal) == (power >= 80 and not state.seals.has("reaper")), "Reaper healing gate")
			var runtime := Finale.new_runtime(profile)
			var first: Array[String] = []
			for i in threats.size() + budget:
				var aspect := Finale.next_aspect(runtime)
				_check(threats.has(aspect), "only unsealed threats")
				if i < threats.size():
					_check(not first.has(aspect), "unseen threats have priority")
					first.append(aspect)
			_check(Finale.next_aspect(runtime).is_empty(), "no extra replacements")
	var campaign := EntityState.migrate({})
	_check(not Finale.begin(campaign), "locked depth prevents entry")
	campaign.deepest_unlocked = 5
	campaign.power = 20
	_check(Finale.begin(campaign) and not Finale.begin(campaign), "one attempt at a time")
	var frozen: Dictionary = (campaign.final_attempt as Dictionary).duplicate(true)
	campaign.power = 100
	campaign["seals"] = {"reaper": true}
	var copy := Finale.new_runtime(campaign.final_attempt)
	Finale.next_aspect(copy)
	Finale.close_runtime(copy)
	_check(Finale.next_aspect(copy).is_empty() and not Finale.can_reaper_heal(copy), "combat can end early")
	_check(campaign.final_attempt == frozen, "combat copy cannot mutate campaign snapshot")
	_check(Finale.retreat(campaign) and Finale.begin(campaign), "retreat allows a fresh attempt")
	_check(int(campaign.final_attempt.power) == 100 and not bool(campaign.final_attempt.reaper_heal),
		"next attempt uses current campaign")
	campaign["seals"] = {}
	Finale.retreat(campaign)
	Finale.begin(campaign)
	_check(Finale.can_reaper_heal(Finale.new_runtime(campaign.final_attempt)), "unsealed Reaper healing at high Power")


func _check_tide_and_nodes() -> void:
	var state := EntityState.migrate({})
	state.power = 92
	state.stage = EntityState.stage_for(92, 0)
	EntityState.enter_raid(state)
	_check(EntityState.tide_warning(state), "high Power warns once")
	_check(not EntityState.tide_warning(state), "warning is not repeated")
	state.raid.active_seconds.a = 180.0
	EntityState.return_to_base(state)
	EntityState.enter_raid(state)
	_check(EntityState.tide_ready(state), "qualified warning arms next raid")
	state.power = 84
	_check(not EntityState.tide_ready(state) and state.tide.phase == "idle", "lower Power cancels tide")
	state.power = 50
	_check(Nodes.place(state, "strata", 2, Vector3(20, 0, 0)), "node placed")
	var key := Nodes.key(2, "strata")
	_check(Nodes.reward_preview(state, state.nodes[key], "destroy") == 6, "destruction preview")
	_check(Nodes.reward_preview(state, state.nodes[key], "burn") == 10, "burn preview")
	var extracted := Nodes.choose(state, key, "extract")
	_check(not extracted.is_empty() and Nodes.choose(state, key, "destroy").is_empty(), "node choices exclusive")
	var meta := {"node_key": key, "aspect": "strata", "cargo_id": extracted.cargo_id,
		"generation": extracted.generation}
	_check(Nodes.valid_cargo(state, meta) and not Nodes.can_place(state, "strata", 3), "one active cargo")
	var recovered := Nodes.recover(state, key)
	_check(not Nodes.valid_cargo(state, meta) and Nodes.valid_cargo(state, recovered), "recovery invalidates old cargo")
	meta = recovered
	_check(Nodes.burn(state, meta) and state.power == 40 and Nodes.seals(state).has("strata"), "burn grants seal and reward")
	_check(Nodes.reward_preview(state, state.nodes[key], "burn") == 0, "reward cannot be previewed twice")
	_check(not Nodes.burn(state, meta), "cargo cannot be burned twice")
	_check(Nodes.place(state, "parasite", 2, Vector3(0, 0, 20)), "second aspect placed")
	Nodes.choose(state, Nodes.key(2, "parasite"), "destroy")
	_check(state.power == 34 and Nodes.can_place(state, "parasite", 3), "destroy permits deeper seal")
	Nodes.place(state, "parasite", 3, Vector3(0, 0, 30))
	extracted = Nodes.choose(state, Nodes.key(3, "parasite"), "extract")
	meta = {"node_key": Nodes.key(3, "parasite"), "aspect": "parasite", "cargo_id": extracted.cargo_id,
		"generation": extracted.generation}
	_check(Nodes.burn(state, meta) and state.power == 34, "deeper seal grants no second reward")


func _check_rules() -> void:
	var state := EntityState.migrate({})
	EntityState.enter_raid(state)
	state.raid.entered_mine = true
	var deaths: Array[Dictionary] = [_death("c", 1), _death("b", 1), _death("a", 1, 100000)]
	EntityState.death_batch(state, deaths)
	_check(state.power == 20 and state.raid.death_gain == 20, "simultaneous deaths share the cap")
	_check(deaths[0].actor == "a" and deaths[0].gain == 9 and deaths[1].gain == 6 and deaths[2].gain == 5,
		"allocation is proportional with stable UUID remainder")
	var revision := int(state.revision)
	EntityState.death_batch(state, deaths)
	_check(state.revision == revision and deaths[0].gain == 9, "replayed death preserves its recorded result")
	_check(EntityState.refund(state, 9, 1) == 6 and state.power == 14, "refund uses actual credited gain")
	EntityState.return_to_base(state)
	EntityState.enter_raid(state)
	_check(float(state.raid.grace) == 300.0, "next raid starts with grace")
	EntityState.return_to_base(state)
	EntityState.enter_raid(state)
	_check(float(state.raid.grace) == 300.0, "surface-only trip keeps pending mine grace")
	state.raid.entered_mine = true
	var second := _death("a", 2)
	EntityState.death_batch(state, [second])
	_check(second.gain == 6 and not second.first_mine_death, "second death uses the streak multiplier")
	EntityState.return_to_base(state)
	EntityState.enter_raid(state)
	state.raid.active_seconds.a = 180.0
	EntityState.return_to_base(state)
	_check(state.participants.a.streak == 0, "qualified living return clears streak")
	EntityState.unlock(state, 5)
	_check(state.minimum == 20 and EntityState.refund(state, 10, 1) == 0, "unlocked depth protects its minimum")
	_check(EntityState.stage_for(38, 2) == 2 and EntityState.stage_for(37, 2) == 1, "stage hysteresis")
	_check(EntityState.stage_for(100, 0) == 4, "maximum belongs to the fifth stage")


func _check_mine_kill_power() -> void:
	var world := WorldManager.new()
	var save: Dictionary = {}
	var state := EntityState.migrate(save)
	EntityState.enter_raid(state)
	world.ordinary_mine_enemy_killed.connect(func() -> void:
		EntityState.record_mine_kill(state, 1))
	var ordinary := EnemyBase.new()
	var doppelganger := PlayerZombie.new()
	world._on_enemy_died("first", ordinary)
	world._on_enemy_died("first", ordinary)
	world._on_enemy_died("doppelganger", doppelganger)
	ordinary.entity_possessed = true
	world._on_enemy_died("possessed", ordinary)
	ordinary.entity_possessed = false
	ordinary.is_debug_spawn = true
	world._on_enemy_died("", ordinary)
	_check(int(state.raid.ordinary_kills) == 1 and int(state.power) == 0,
		"only distinct ordinary kills count")
	ordinary.is_debug_spawn = false
	world._on_enemy_died("", ordinary)
	_check(int(state.power) == 0, "two kills do not grant Power")
	world._on_enemy_died("third", ordinary)
	_check(int(state.power) == 1 and str(state.journal.back().reason) == "mine_kills",
		"third kill grants and records one Power")
	for i in 8:
		world._on_enemy_died("later_%d" % i, ordinary)
	_check(int(state.power) == 2 and int(state.raid.ordinary_kills) == 6, "kill Power is capped per raid")
	EntityState.return_to_base(state)
	EntityState.enter_raid(state)
	world._on_enemy_died("next_raid", ordinary)
	_check(int(state.raid.ordinary_kills) == 1 and int(state.power) == 2, "new raid resets kill progress")
	_check(int(GameDB.entity_db.possession.min_depth) == 1, "possession opens on the first mine level")
	ordinary.free()
	doppelganger.free()
	world.free()


func _check_possession_health() -> void:
	var mite := CaveMite.new()
	add_child(mite)
	mite.health.health = mite.health.max_health * 0.4
	var original := mite.health.max_health
	mite.set_entity_possessed(true)
	_check(is_equal_approx(mite.health.max_health, original * 1.25)
		and is_equal_approx(mite.health.get_ratio(), 0.4), "possession preserves health ratio")
	mite.set_entity_possessed(false)
	_check(is_equal_approx(mite.health.max_health, original)
		and is_equal_approx(mite.health.get_ratio(), 0.4), "release restores original maximum")
	mite.queue_free()


func _check_migration() -> void:
	var world := {"entity_resonance": 2, "max_unlocked_level": 5}
	var state := EntityState.migrate(world)
	_check(state.power == 40 and state.minimum == 20 and state.surface_generation_resonance == 2
		and not world.has("entity_resonance"), "legacy resonance migrates once and keeps terrain input")
	var maximum := EntityState.migrate({"entity_resonance": 5})
	_check(maximum.power == 100 and maximum.journal.is_empty() and not maximum.reached_maximum,
		"migration at maximum has no gameplay event")
	var saves := SaveManager.new()
	add_child(saves)
	saves.data = {
		"level_entities": {},
		"doppelganger": {"spawn_key": "old", "level": 1, "slots": [{"count": 2}]},
		"doppelgangers": [{"spawn_key": "newer", "level": 1, "slots": [{"count": 4}]}],
	}
	saves._migrate_legacy_doppelganger()
	saves._migrate_legacy_doppelganger()
	var bodies := saves.get_doppelgangers_for_level(1)
	_check(bodies.size() == 2 and bodies[1].slots[0].count == 2 and not bodies[1].has("entity_death"),
		"legacy and current bodies retain their own loot without a fabricated refund")
	saves.data.doppelganger = {"spawn_key": "newer", "level": 1, "slots": []}
	saves._migrate_legacy_doppelganger()
	_check(bodies.size() == saves.get_doppelgangers_for_level(1).size(), "legacy migration ignores a duplicate key")


func _check_attention_and_reply() -> void:
	var director := Director.new()
	var witness := EpisodeWitness.new()
	var raid := {"attention": 0}
	director.hear(Vector3.ZERO, "drill_idle", 1.0, 1)
	director.hear(Vector3.ZERO, "drill_ore", 1.0, 1)
	director.hear(Vector3.ZERO, "drill_ore", 1.0, 1)
	director.hear(Vector3.ZERO, "drill_rock", 1.0, 2)
	director.tick(witness, raid, 1.0)
	_check(raid.attention == 6, "attention combines the strongest pulse per participant")
	for i in 3:
		director.tick(witness, raid, 1.0)
	_check(raid.attention == 4, "attention decays after the quiet delay")

	director = Director.new()
	raid = {"attention": 0}
	var cut := Vector3(12.0, 1.0, 4.0)
	for i in 10:
		director.cut(cut)
		director.hear(cut, "drill_rock", 1.0, 2)
		director.tick(witness, raid, 0.4)
	director.tick(witness, raid, 0.41)
	_check(witness.sounds == ["ent_wall_reply"], "wall answers a sustained cut after the drill stops")
	for i in 3:
		director.tick(witness, raid, 0.4)
	_check(witness.sounds == ["ent_wall_reply", "ent_gravel_flow"], "reply leads to gravel at the same cut")
	witness.flare = true
	director.tick(witness, raid, 0.1)
	_check(witness.sounds.back() == "ent_backfill_stop" and bool(raid.first_reply_seen), "flare stops the episode")
	director.tick(witness, raid, 5.0)
	_check(witness.filled.is_empty(), "stopped gravel never tries to fill the cut")

	director = Director.new()
	raid = {"attention": 0}
	witness.flare = false
	for i in 10:
		director.cut(cut)
		director.hear(cut, "drill_rock", 1.0, 2)
		director.tick(witness, raid, 0.4)
	director.tick(witness, raid, 0.41)
	director.tick(witness, raid, 1.0)
	director.tick(witness, raid, 5.0)
	director.tick(witness, raid, 0.5)
	_check(witness.filled == [cut], "completed gravel checks the original cut exactly once")


func _check_attention_raid_transitions() -> void:
	var game := Main.new()
	game.add_child(game.lift_beacon)
	game.add_child(game.talents)
	game.talents.add_child(game.talents.ability_hint)
	game.talents.add_child(game.talents.echo_label)
	game.save_manager = SaveManager.new()
	game.add_child(game.save_manager)
	game.elevator_panel = ElevatorPanelUI.new()
	game.add_child(game.elevator_panel)
	game._session_active = true
	game.current_location = Main.Location.MINE
	game.current_level = 2
	game._commit_entity_location(-1, false)
	var raid: Dictionary = game.save_manager.data.entity.raid
	var noise_position := Vector3(12.0, 1.0, 4.0)
	game._entity_director.hear(noise_position, "drill_ore", 1.0, 1, 2)
	game._entity_director.tick(game, raid, 1.0)
	game._entity_node_check = 61.0
	game.current_location = Main.Location.SURFACE
	game.current_level = 0
	game._unload_current_location()
	game._commit_entity_location(-1, false)
	game._tick_entity_raid(60.0)
	_check(raid.attention == 5 and game._entity_director.has_recent_threat_noise(2),
		"surface pauses attention and threat noise age")
	game.current_location = Main.Location.MINE
	game.current_level = 2
	game._unload_current_location()
	game._commit_entity_location(-1, false)
	_check(game._entity_director.threat_noise_position(2) == noise_position
		and not game._entity_director.has_recent_threat_noise(3), "noise remains tied to its mine depth")
	for i in 11:
		game._entity_director.tick(game, raid, 1.0)
	_check(game._entity_director.has_recent_threat_noise(2), "noise is recent at twelve mine seconds")
	game._entity_director.tick(game, raid, 0.1)
	_check(not game._entity_director.has_recent_threat_noise(2), "noise expires after resuming mine time")
	game._entity_director.hear(noise_position, "dynamite", 1.0, 1, 2)
	game._commit_entity_location(Main.Location.BASE, false)
	game._commit_entity_location(Main.Location.MINE, false)
	raid = game.save_manager.data.entity.raid
	game._entity_director.tick(game, raid, 1.0)
	_check(raid.attention == 0 and not game._entity_director.has_recent_threat_noise(2),
		"ending a raid clears pending noise and its threat timestamp")
	game.free()


func _check_backfill() -> void:
	var fill := Backfill.new()
	var world := PocketWorld.new()
	var cell := Vector2i(20, 20)
	fill.record_cells([cell])
	var occupied: Array[Vector3] = []
	_check(fill.safe_pocket(world, cell, occupied), "dead end pocket can be filled")
	occupied.append(Vector3(21, 0, 20))
	_check(not fill.safe_pocket(world, cell, occupied), "occupied pocket is rejected")
	occupied.clear()
	world.openings[Vector2i(19, 20)] = true
	_check(not fill.safe_pocket(world, cell, occupied), "through passage is rejected")
	world.openings.erase(Vector2i(19, 20))
	world.wet = true
	_check(not fill.safe_pocket(world, cell, occupied), "liquid is rejected")
	world.wet = false
	fill.consume(cell)
	_check(not fill.safe_pocket(world, cell, occupied), "consumed cut cannot be filled again")
	var actors: Array[Vector3] = [Vector3(21, 0, 20)]
	_check(not fill.routes_preserved(world, Vector3(20, 0, 20), actors, cell),
		"blocking the route to a living actor is rejected")
	_check(fill.routes_preserved(world, Vector3(20, 0, 20), actors, Vector2i(22, 20)),
		"unaffected route remains available")


func _check_network_fill_versions() -> void:
	var world := WorldManager.new()
	var coord := Vector2i.ZERO
	var chunk := ChunkData.new(coord)
	world.active_chunks[coord] = true
	world.chunk_data_map[coord] = chunk
	var point := Vector3(4.0, 0.0, 4.0)
	world.apply_network_entity_fill(point, 123, {"0,0": 2})
	_check(chunk.get_density(4, 4) == 0 and chunk.chunk_version == 0,
		"fill with a missing predecessor does not change terrain")
	world.apply_network_entity_fill(point, 123, {"0,0": 1})
	_check(chunk.get_density(4, 4) == 255 and chunk.chunk_version == 1,
		"fill applies once at the expected chunk version")
	world.apply_network_entity_fill(point, 123, {"0,0": 1})
	_check(chunk.chunk_version == 1 and world.chunk_data_map.size() == 1,
		"repeated fill neither changes the chunk version nor generates chunks")
	world.free()


func _death(actor: String, life: int, lost_free: int = 0) -> Dictionary:
	return {"actor": actor, "life": life, "kind": "mine", "depth": 1, "lost_free": lost_free}


func _check(ok: bool, description: String) -> void:
	if not ok:
		_failures += 1
		push_error(description)
