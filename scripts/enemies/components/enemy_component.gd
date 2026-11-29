class_name EnemyComponent extends Node
# База всех компонентов врага. host выставляется в EnemyBase._add_component().

var host: EnemyBase


func setup(h: EnemyBase) -> void:
	host = h
