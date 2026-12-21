extends MeshInstance3D

@export var drift_speed := Vector2(0.015, 0.008)

func _process(delta: float) -> void:
	var mat := get_surface_override_material(0) as StandardMaterial3D
	if mat:
		mat.uv1_offset += Vector3(drift_speed.x, drift_speed.y, 0.0) * delta
