class_name SquadBlackboard
extends Node

var is_alerted: bool = false
var last_known_pos: Vector3 = Vector3.ZERO
var time_since_seen: float = 999.0
var target: Node3D = null

func report_sighting(player: Node3D) -> void:
	is_alerted = true
	target = player
	last_known_pos = player.global_position
	time_since_seen = 0.0

func _process(delta: float) -> void:
	if is_alerted:
		time_since_seen += delta
