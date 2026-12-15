extends NavigationRegion3D

func _ready() -> void:
	# Force NavigationServer3D to rebuild/sync this region cleanly after reload_current_scene()
	if navigation_mesh:
		var mesh_copy := navigation_mesh
		navigation_mesh = null
		call_deferred("set", "navigation_mesh", mesh_copy)
