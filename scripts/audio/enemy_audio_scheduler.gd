class_name EnemyAudioScheduler extends Node
# Один узел на WorldManager, который тикает голоса врагов НЕЗАВИСИМО от их
# visible/!set_process: мобы за стеной, спрятанные FogVisibility, продолжают
# звучать (иначе тоннель «выключается» вместе с туманом войны).
#
# Регистрация — из EnemyVoiceComponent.setup(); слабые ссылки чистятся сами.

var voices: Array = []
var ticks: int = 0
var last_trigger_count: int = 0


func register(voice: EnemyVoiceComponent) -> void:
	if voice == null:
		return
	if not voices.has(voice):
		voices.append(voice)


func unregister(voice: EnemyVoiceComponent) -> void:
	voices.erase(voice)


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _prune() -> void:
	var live: Array = []
	for v in voices:
		# queue_free() снимает объект сразу: проверка на freed — ПЕРВОЙ, до любого as/.
		if not is_instance_valid(v):
			continue
		var voice := v as EnemyVoiceComponent
		if voice == null:
			continue
		var host := voice.host
		if host == null or not is_instance_valid(host):
			continue
		if host.is_dead():
			continue
		live.append(voice)
	voices = live


func _process(delta: float) -> void:
	if voices.is_empty():
		return

	_prune()

	if voices.is_empty():
		return

	ticks += 1
	last_trigger_count = 0

	var budget: int = _max_triggers_per_tick()

	# Важно: тикаем ВСЕХ врагов, даже если лимит звуков исчерпан.
	# Иначе таймеры не обновляются и голоса скапливаются.
	for v in voices:
		if not is_instance_valid(v):
			continue

		var voice := v as EnemyVoiceComponent
		if voice == null:
			continue

		var played: bool = voice.tick(delta, budget > 0)

		if played:
			last_trigger_count += 1
			budget -= 1


# Лимит одновременных голосов за кадр: толпа не должна звучать как один громкий скрежет.
func _max_triggers_per_tick() -> int:
	var db: Variant = _db()
	if db != null and "noise_db" in db:
		var cfg: Variant = db.get("noise_db")
		if cfg is Dictionary:
			return maxi(1, int((cfg as Dictionary).get("max_voice_triggers_per_tick", 3)))
	return 3
