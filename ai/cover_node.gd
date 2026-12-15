class_name CoverNode
extends Marker3D

@export var is_crouch_cover: bool = true # True for waist-high barriers, false for standing corners
var occupant: Node3D = null

func _ready() -> void:
	add_to_group("cover_nodes")
	# Snap CoverNode flush onto the walkable floor surface below it
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 1.0,
		global_position + Vector3.DOWN * 3.0
	)
	query.collision_mask = 1 # World layer
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		global_position.y = hit.position.y

func is_available() -> bool:
	if occupant != null and is_instance_valid(occupant):
		return false
	# Ensure this cover point sits on a valid baked NavMesh (once synced)
	var nav_map := get_world_3d().navigation_map
	if nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
		var closest := NavigationServer3D.map_get_closest_point(nav_map, global_position)
		if closest.distance_to(global_position) > 0.6:
			return false
	return true

func claim(bot: Node3D) -> void:
	occupant = bot

func release(bot: Node3D) -> void:
	if occupant == bot:
		occupant = null

# Direction-agnostic check: returns true if any Layer 1 wall/barrier blocks
# the line between a crouched/chest height at this marker and the threat's eyes
func protects_from(threat_pos: Vector3) -> bool:
	var chest_pos := global_position + Vector3.UP * 0.85
	var query := PhysicsRayQueryParameters3D.create(chest_pos, threat_pos + Vector3.UP * 1.2)
	query.collision_mask = 1 # World layer only
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty()
