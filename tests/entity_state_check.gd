extends Node

var _failures: int = 0
const Director = preload("res://scripts/world/entity_director.gd")


class EpisodeWitness:
	var current_level: int = 1
	var sounds: Array[String] = []
	var flare: bool = false

	func _entity_can_show_reply(_position: Vector3, _distance: float) -> bool:
		return true

	func _entity_flare_near(_position: Vector3, _distance: float) -> bool:
		return flare

	func _emit_entity_episode(sound_id: String, _position: Vector3) -> void:
		sounds.append(sound_id)

	func _entity_record_reply() -> void:
		pass


func _ready() -> void:
	_check_rules()
	_check_migration()
	_check_attention_and_reply()
	var audio := SoundManager.new()
	add_child(audio)
	var wake := audio.get_stream("ent_pod_wake") as AudioStreamRandomizer
	_check(wake != null and wake.streams_count == 2, "both Cocoon wake variants load in SoundManager")
	for id in ["ent_wall_reply", "ent_gravel_flow", "ent_backfill_stop"]:
		_check(audio.has_sound(id), "imported entity sound: " + id)
	print("ENTITY STATE failures=", _failures)
	get_tree().quit(0 if _failures == 0 else 1)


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


func _death(actor: String, life: int, lost_free: int = 0) -> Dictionary:
	return {"actor": actor, "life": life, "kind": "mine", "depth": 1, "lost_free": lost_free}


func _check(ok: bool, description: String) -> void:
	if not ok:
		_failures += 1
		push_error(description)
