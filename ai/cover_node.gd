class_name CoverNode
extends Marker3D

@export var is_crouch_cover: bool = false
@export var max_cover_dot: float = 0.55 # Lower = wider protective cone (0.35 ≈ ~70° each side)

var occupant: Node3D = null

func _ready() -> void:
	occupant = null

func is_available() -> bool:
	return occupant == null

func claim(bot: Node3D) -> void:
	occupant = bot

func release(bot: Node3D) -> void:
	if occupant == bot:
		occupant = null

func protects_from(threat_pos: Vector3) -> bool:
	var to_threat := threat_pos - global_position
	to_threat.y = 0.0
	if to_threat.length_squared() < 0.01:
		return false
	to_threat = to_threat.normalized()

	# Blue arrow (-Z) of the Marker3D MUST point INTO the cover wall / toward the threat
	var cover_normal := -global_transform.basis.z
	cover_normal.y = 0.0
	cover_normal = cover_normal.normalized()

	return cover_normal.dot(to_threat) >= max_cover_dot
