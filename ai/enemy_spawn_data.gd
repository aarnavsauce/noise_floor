class_name EnemySpawnData
extends Resource

@export var enemy_name: String = "Rifleman"
@export var scene: PackedScene
@export var cost: int = 1
@export var weight: float = 1.0 # Higher = more likely to be picked when budget allows
