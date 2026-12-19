class_name SquadBlackboard
extends Node

var is_alerted: bool = false
var last_known_pos: Vector3 = Vector3.ZERO
var time_since_seen: float = 0.0
var primary_engager: Node3D = null
var last_known_dir: Vector3 = Vector3.ZERO

func reset() -> void:
	is_alerted = false
	primary_engager = null
	last_known_pos = Vector3.ZERO
	time_since_seen = 999.0
	# Clear any squad/member arrays if you have them

func _process(delta: float) -> void:
	if is_alerted:
		time_since_seen += delta
	if primary_engager != null and not is_instance_valid(primary_engager):
		primary_engager = null

func report_sighting(player: Node3D, reporter: Node3D = null) -> void:
	is_alerted = true
	last_known_pos = player.global_position
	time_since_seen = 0.0
	if reporter != null and (primary_engager == null or not is_instance_valid(primary_engager)):
		primary_engager = reporter
