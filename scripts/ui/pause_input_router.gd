class_name PauseInputRouter extends Node
# Ловит Escape независимо от паузы (main.gd в паузе не обрабатывает ввод).
# Живёт в ui_layer, который стоит в PROCESS_MODE_ALWAYS.

signal escape_pressed()


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		escape_pressed.emit()
		get_viewport().set_input_as_handled()
