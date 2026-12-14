class_name BaseChestWindowUI extends DraggableWindow

var current_chest: BaseStationsImpl.BaseChest = null
var _player_inventory: InventoryComponent = null
var _grid: GridContainer
var _slots_ui: Array[InventorySlotUI] = []
var _pending_client_withdrawals: Dictionary = {}
var _pending_client_deposits: Dictionary = {}
var _client_take_all_active: bool = false
var _client_take_all_next_slot: int = 0

signal slot_hovered(slot_data: Dictionary, is_loot: bool)
signal slot_unhovered()
signal slot_context_requested(context: Dictionary, screen_pos: Vector2)


func _init() -> void:
	window_id = "base_chest_window"
	window_title = "Сундук базы"
	super._init()
	visible = false
	custom_minimum_size = Vector2(360, 0)

	_grid = GridContainer.new()
	_grid.columns = 6
	_grid.add_theme_constant_override("h_separation", 6)
	_grid.add_theme_constant_override("v_separation", 6)
	content_box.add_child(_grid)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 8)
	content_box.add_child(btns)

	var deposit_btn := Button.new()
	deposit_btn.text = "Сложить руду"
	deposit_btn.focus_mode = Control.FOCUS_NONE
	deposit_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	deposit_btn.pressed.connect(_on_deposit_ores)
	btns.add_child(deposit_btn)

	var take_all_btn := Button.new()
	take_all_btn.text = "Забрать всё"
	take_all_btn.focus_mode = Control.FOCUS_NONE
	take_all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	take_all_btn.pressed.connect(_on_take_all)
	btns.add_child(take_all_btn)


func bind_player_inventory(inv: InventoryComponent) -> void:
	_player_inventory = inv
	if not Net.base_chest_transaction_result_received.is_connected(_on_network_transaction_result):
		Net.base_chest_transaction_result_received.connect(_on_network_transaction_result)


func open_for_chest(chest: BaseStationsImpl.BaseChest) -> void:
	if current_chest and current_chest.loot_changed.is_connected(refresh):
		current_chest.loot_changed.disconnect(refresh)
	current_chest = chest
	if current_chest != null:
		current_chest.set_meta("chest_window_ui", self)
	if current_chest == null:
		close_window()
		return
	current_chest.loot_changed.connect(refresh)
	_rebuild_slots()
	refresh()
	InventorySlotUI.active_loot_owner = current_chest
	open_window()


func close_window() -> void:
	if InventorySlotUI.active_loot_owner == current_chest:
		InventorySlotUI.active_loot_owner = null
	if current_chest != null and is_instance_valid(current_chest) and current_chest.get_meta("chest_window_ui", null) == self:
		current_chest.remove_meta("chest_window_ui")
	super.close_window()


func _rebuild_slots() -> void:
	for s in _slots_ui:
		s.queue_free()
	_slots_ui.clear()
	if current_chest == null:
		return
	for i in range(current_chest.get_loot_slot_count()):
		var slot_ui := InventorySlotUI.new()
		slot_ui.container_id = "loot"
		slot_ui.slot_index = i
		slot_ui.inventory = _player_inventory
		slot_ui.loot_owner = current_chest
		slot_ui.slot_hovered.connect(func(sd: Dictionary, is_l: bool): slot_hovered.emit(sd, is_l))
		slot_ui.slot_unhovered.connect(func(): slot_unhovered.emit())
		slot_ui.slot_right_clicked.connect(func(ctx: Dictionary, pos: Vector2): slot_context_requested.emit(ctx, pos))
		slot_ui.slot_double_clicked.connect(_on_slot_double_clicked)
		_grid.add_child(slot_ui)
		_slots_ui.append(slot_ui)


func refresh() -> void:
	if current_chest == null or not is_instance_valid(current_chest):
		close_window()
		return
	for s in _slots_ui:
		s.refresh()


func register_client_deposit(request_id: int, container: String, slot_index: int, item_id: String, count: int, meta: Dictionary = {}) -> void:
	if request_id > 0:
		_pending_client_deposits[request_id] = {"container": container, "index": slot_index, "item_id": item_id, "count": count, "meta": meta.duplicate(true)}

func is_client_deposit_source_pending(container: String, slot_index: int) -> bool:
	for pending in _pending_client_deposits.values():
		if str(pending.get("container", "")) == container and int(pending.get("index", -1)) == slot_index:
			return true
	return false

func _on_slot_double_clicked(idx: int) -> void:
	if current_chest == null or _player_inventory == null:
		return
	if Net.mode == Net.MODE_CLIENT:
		_request_client_withdraw_slot(idx)
		return
	var sd: Dictionary = current_chest.get_loot_slot(idx)
	var item: ItemData = sd.get("item") as ItemData
	if item == null:
		return
	var cnt: int = int(sd.get("count", 1))
	var rem: int = _player_inventory.add_item(item, cnt, (sd.get("meta", {}) as Dictionary).duplicate(true))
	if rem <= 0:
		current_chest.set_loot_slot(idx, _player_inventory._empty_slot())
	elif rem < cnt:
		sd["count"] = rem
		current_chest.set_loot_slot(idx, sd)


func _capacity_for_item(item: ItemData, meta: Dictionary) -> int:
	if item == null:
		return 0
	if item.item_type == ItemData.ItemType.BACKPACK and _player_inventory.backpack_equip_slot.get("item") == null:
		return 1
	var capacity := 0
	var stackable := item.max_stack > 1 and meta.is_empty()
	if stackable:
		for container_id in ["belt", "chest", "backpack"]:
			var slots: Array[Dictionary] = _player_inventory.belt_slots if container_id == "belt" else (_player_inventory.chest_slots if container_id == "chest" else _player_inventory.backpack_slots)
			for slot_data in slots:
				var existing: ItemData = slot_data.get("item") as ItemData
				if existing != null and existing.id == item.id and (slot_data.get("meta", {}) as Dictionary).is_empty():
					capacity += maxi(0, item.max_stack - int(slot_data.get("count", 0)))
	for container_id in ["backpack", "belt", "chest"]:
		var slots: Array[Dictionary] = _player_inventory.belt_slots if container_id == "belt" else (_player_inventory.chest_slots if container_id == "chest" else _player_inventory.backpack_slots)
		for slot_data in slots:
			if slot_data.get("item") == null:
				capacity += item.max_stack
	return capacity


func request_client_drag_withdraw(idx: int, target_container: String, target_index: int) -> void:
	if Net.mode != Net.MODE_CLIENT or current_chest == null or _player_inventory == null or _pending_client_withdrawals.size() > 0:
		return
	if target_container not in ["backpack", "belt", "chest", "backpack_equip", "hand_right", "hand_left", "battery", "o2_tank", "ore_canister", "slag_canister"]:
		return
	if idx < 0 or idx >= current_chest.get_loot_slot_count():
		return
	var source: Dictionary = current_chest.get_loot_slot(idx)
	var item: ItemData = source.get("item") as ItemData
	if item == null:
		return
	var meta: Dictionary = (source.get("meta", {}) as Dictionary).duplicate(true)
	var target: Dictionary = _player_inventory.get_slot(target_container, target_index)
	var target_item: ItemData = target.get("item") as ItemData
	var capacity := 0
	if target_item == null:
		capacity = 1 if item.max_stack <= 1 or item.item_type in [ItemData.ItemType.BACKPACK, ItemData.ItemType.BATTERY, ItemData.ItemType.O2_TANK, ItemData.ItemType.ORE_CANISTER, ItemData.ItemType.SLAG_CANISTER] else item.max_stack
	elif target_item.id == item.id and item.max_stack > 1 and meta.is_empty() and (target.get("meta", {}) as Dictionary).is_empty():
		capacity = maxi(0, item.max_stack - int(target.get("count", 0)))
	else:
		return
	var amount := mini(int(source.get("count", 1)), capacity)
	if amount <= 0:
		return
	var request_id := Net.request_base_chest_transaction({
		"type": "chest_withdraw",
		"revision": Net.base_chest_revision,
		"slot": idx,
		"count": amount,
		"item_id": item.id,
		"meta": meta,
	})
	if request_id > 0:
		_pending_client_withdrawals[request_id] = {
			"item": item, "meta": meta, "count": amount, "slot": idx,
			"target_container": target_container, "target_index": target_index,
		}


func _request_client_withdraw_slot(idx: int) -> void:
	if current_chest == null or _player_inventory == null or _pending_client_withdrawals.size() > 0:
		return
	if idx < 0 or idx >= current_chest.get_loot_slot_count():
		return
	var slot_data: Dictionary = current_chest.get_loot_slot(idx)
	var item: ItemData = slot_data.get("item") as ItemData
	if item == null:
		return
	var meta: Dictionary = (slot_data.get("meta", {}) as Dictionary).duplicate(true)
	var amount := mini(int(slot_data.get("count", 0)), _capacity_for_item(item, meta))
	if amount <= 0:
		return
	var request_id := Net.request_base_chest_transaction({
		"type": "chest_withdraw",
		"revision": Net.base_chest_revision,
		"slot": idx,
		"count": amount,
		# Keep item identity in the durable client operation record so a
		# committed withdrawal can be reconstructed after client restart.
		"item_id": item.id,
		"meta": meta.duplicate(true),
	})
	if request_id > 0:
		_pending_client_withdrawals[request_id] = {"item": item, "meta": meta, "count": amount, "slot": idx}


func _on_network_transaction_result(request_id: int, accepted: bool, _snapshot: Dictionary, _revision: int, _reason: String) -> void:
	if _pending_client_deposits.has(request_id):
		var deposit: Dictionary = _pending_client_deposits[request_id]
		_pending_client_deposits.erase(request_id)
		if accepted and _player_inventory != null:
			var source_container: String = str(deposit.get("container", ""))
			var source_index: int = int(deposit.get("index", -1))
			var source_slot: Dictionary = _player_inventory.get_slot(source_container, source_index)
			var source_item: ItemData = source_slot.get("item") as ItemData
			var moved_count: int = int(deposit.get("count", 0))
			var current_count: int = int(source_slot.get("count", 0))
			if current_count <= 0 and source_container in ["battery", "o2_tank", "ore_canister", "slag_canister", "backpack_equip", "hand_right", "hand_left"] and source_item != null:
				current_count = 1
			var current_meta: Dictionary = (source_slot.get("meta", {}) as Dictionary).duplicate(true)
			var expected_meta: Dictionary = (deposit.get("meta", {}) as Dictionary).duplicate(true)
			if source_item != null and source_item.id == str(deposit.get("item_id", "")) and current_count >= moved_count and current_meta == expected_meta and moved_count > 0:
				var remaining_count: int = current_count - moved_count
				var old_item_id: String = source_item.id
				if remaining_count <= 0:
					_player_inventory.set_slot_direct(source_container, source_index, _player_inventory._empty_slot())
					_player_inventory._relink_or_clear_empty_ref(source_container, source_index, old_item_id)
				else:
					source_slot["count"] = remaining_count
				_player_inventory.inventory_changed.emit()
				Net.notify_base_chest_inventory_transaction_applied(request_id)
			else:
				push_error("Client chest deposit result could not reconcile source slot; item state changed while request was pending.")
		else:
			# Host rejected the deposit; no client inventory delta was applied.
			Net.notify_base_chest_inventory_transaction_applied(request_id)
		return
	if not _pending_client_withdrawals.has(request_id):
		return
	var pending: Dictionary = _pending_client_withdrawals[request_id]
	_pending_client_withdrawals.erase(request_id)
	if accepted and _player_inventory != null:
		var withdrawn_item: ItemData = pending.get("item") as ItemData
		var withdrawn_meta: Dictionary = pending.get("meta", {}) as Dictionary
		var remaining: int = 0
		if pending.has("target_container"):
			var target_container: String = str(pending.get("target_container", ""))
			var target_index: int = int(pending.get("target_index", -1))
			var target_slot: Dictionary = _player_inventory.get_slot(target_container, target_index)
			var target_item: ItemData = target_slot.get("item") as ItemData
			var moved_count: int = int(pending.get("count", 1))
			if target_item == null:
				var placed := {"item": withdrawn_item, "count": moved_count, "meta": withdrawn_meta.duplicate(true)}
				_player_inventory.set_slot_direct(target_container, target_index, placed)
			elif target_item.id == withdrawn_item.id and withdrawn_item.max_stack > 1 and withdrawn_meta.is_empty() and (target_slot.get("meta", {}) as Dictionary).is_empty():
				target_slot["count"] = int(target_slot.get("count", 0)) + moved_count
				_player_inventory.set_slot_direct(target_container, target_index, target_slot)
			else:
				remaining = moved_count
		else:
			remaining = _player_inventory.add_item(withdrawn_item, int(pending.get("count", 1)), withdrawn_meta)
		_player_inventory.inventory_changed.emit()
		_player_inventory.canisters_changed.emit(_player_inventory.get_ore_fill(), _player_inventory.get_slag_fill())
		# Commit inventory and operation ID together before any recovery request
		# returns overflow to the authoritative chest.
		Net.notify_base_chest_inventory_transaction_applied(request_id)
		if remaining > 0 and withdrawn_item != null:
			# Inventory changed while the RPC was in flight. Return the unaccepted
			# remainder to the exact authoritative chest slot instead of dropping it.
			var recovery_id := Net.request_base_chest_transaction({
				"type": "chest_withdraw_recovery",
				"revision": Net.base_chest_revision,
				"slot": int(pending.get("slot", -1)),
				"item_id": withdrawn_item.id,
				"count": remaining,
				"meta": withdrawn_meta.duplicate(true),
			})
			if recovery_id <= 0:
				push_error("Chest withdrawal recovery request could not be queued; %d item(s) remain unplaced" % remaining)
	else:
		# Rejected withdrawal did not alter inventory; persist the no-op and clear its journal.
		Net.notify_base_chest_inventory_transaction_applied(request_id)
	if _client_take_all_active:
		_client_take_all_next_slot += 1
		_continue_client_take_all()


func _continue_client_take_all() -> void:
	if not _client_take_all_active or current_chest == null:
		_client_take_all_active = false
		return
	while _client_take_all_next_slot < current_chest.get_loot_slot_count():
		var idx := _client_take_all_next_slot
		var slot_data: Dictionary = current_chest.get_loot_slot(idx)
		if slot_data.get("item") != null and _capacity_for_item(slot_data.get("item") as ItemData, slot_data.get("meta", {}) as Dictionary) > 0:
			_request_client_withdraw_slot(idx)
			return
		_client_take_all_next_slot += 1
	_client_take_all_active = false


func _on_deposit_ores() -> void:
	if Net.mode == Net.MODE_CLIENT:
		return
	if current_chest == null or _player_inventory == null:
		return
	var moved_any: bool = false
	for c_id in ["backpack", "belt", "chest"]:
		var arr: Array[Dictionary] = _player_inventory.backpack_slots if c_id == "backpack" \
			else (_player_inventory.belt_slots if c_id == "belt" else _player_inventory.chest_slots)
		for i in range(arr.size()):
			var sd: Dictionary = arr[i]
			var it: ItemData = sd.get("item") as ItemData
			if it != null and it.item_type == ItemData.ItemType.ORE_CHUNK:
				var cnt: int = int(sd.get("count", 1))
				var rem: int = current_chest._add_to_chest(it, cnt, {})
				if rem < cnt:
					moved_any = true
					if rem <= 0:
						var old_id: String = it.id
						arr[i] = _player_inventory._empty_slot()
						_player_inventory._relink_or_clear_empty_ref(c_id, i, old_id)
					else:
						sd["count"] = rem
	if moved_any:
		current_chest._update_label()
		_player_inventory.inventory_changed.emit()
		current_chest.loot_changed.emit()


func _on_take_all() -> void:
	if Net.mode == Net.MODE_CLIENT:
		if current_chest == null or _player_inventory == null or _client_take_all_active or _pending_client_withdrawals.size() > 0:
			return
		_client_take_all_active = true
		_client_take_all_next_slot = 0
		_continue_client_take_all()
		return
	if current_chest and _player_inventory:
		current_chest.withdraw_all_to_inventory(_player_inventory)
