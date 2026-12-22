@tool
extends Path3D

@export_flags_3d_physics var ground_mask: int = 1
@export var ray_start_height: float = 50.0
@export var ray_depth: float = 100.0
@export var height_offset: float = 0.05
@export var snap_now: bool = false:
	set(value):
		if value and is_inside_tree():
			snap_points_to_ground()
		snap_now = false

func snap_points_to_ground() -> void:
	if curve == null:
		return
	var space_state := get_world_3d().direct_space_state
	for i in curve.point_count:
		var world_pos := to_global(curve.get_point_position(i))
		var from := world_pos + Vector3.UP * ray_start_height
		var to := world_pos + Vector3.DOWN * ray_depth
		var query := PhysicsRayQueryParameters3D.create(from, to, ground_mask)
		var hit := space_state.intersect_ray(query)
		if not hit.is_empty():
			var snapped_world: Vector3 = hit.position + Vector3.UP * height_offset
			curve.set_point_position(i, to_local(snapped_world))
