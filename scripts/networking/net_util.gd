# res://scripts/networking/net_util.gd
class_name NetUtil
extends RefCounted

# Общие helpers сетевого режима.
# Скрипт безопасно работает до добавления Autoload Net и в headless-тестах.

const MODE_OFFLINE: int = 0
const MODE_HOST: int = 1
const MODE_CLIENT: int = 2
const RAID_STEP_LOADING: int = 2
const RAID_STEP_COMMITTING: int = 3


static func net() -> Node:
	var loop: MainLoop = Engine.get_main_loop()
	if not (loop is SceneTree):
		return null
	var tree: SceneTree = loop as SceneTree
	if tree.root == null:
		return null
	return tree.root.get_node_or_null("Net")


static func is_offline() -> bool:
	var n: Node = net()
	if n == null:
		return true
	if n.has_method("is_offline"):
		return bool(n.call("is_offline"))
	return int(n.get("mode")) == MODE_OFFLINE


static func is_client() -> bool:
	var n: Node = net()
	if n == null:
		return false
	if n.has_method("is_client"):
		return bool(n.call("is_client"))
	return int(n.get("mode")) == MODE_CLIENT


static func is_authority() -> bool:
	# OFFLINE и HOST выполняют авторитетную симуляцию.
	return not is_client()


static func local_player() -> Node3D:
	var n: Node = net()
	if n != null:
		var candidate: Variant = n.get("local_player")
		if candidate is Node3D and is_instance_valid(candidate):
			return candidate as Node3D

	# Fallback нужен только до миграции Main на Net.local_player
	# и для старых headless-проверок. В сетевом режиме код должен
	# использовать явную ссылку, а не случайного участника группы.
	var loop: MainLoop = Engine.get_main_loop()
	if loop is SceneTree:
		var tree: SceneTree = loop as SceneTree
		return tree.get_first_node_in_group("player") as Node3D
	return null


static func in_barrier() -> bool:
	var n: Node = net()
	if n == null:
		return false
	var raid: Variant = n.get("raid")
	if not (raid is Node):
		return false
	var raid_step: int = int((raid as Node).get("step"))
	return raid_step == RAID_STEP_LOADING or raid_step == RAID_STEP_COMMITTING
