extends Path3D

@export var listener: Node3D
@export var follow_speed: float = 12.0
@export var full_pan_distance: float = 8.0

@onready var player: AudioStreamPlayer3D = $AudioStreamPlayer3D

func _ready() -> void:
	if listener == null:
		listener = get_viewport().get_audio_listener_3d()
	if listener == null:
		listener = get_viewport().get_camera_3d()
	if listener:
		player.global_position = _closest_world_point(listener.global_position)

func _process(delta: float) -> void:
	if not listener or not curve:
		return
	var target: Vector3 = _closest_world_point(listener.global_position)
	var weight: float = 1.0 - exp(-follow_speed * delta)
	player.global_position = player.global_position.lerp(target, weight)

	var dist: float = listener.global_position.distance_to(target)
	player.panning_strength = clampf(dist / full_pan_distance, 0.0, 1.0)

func _closest_world_point(world_pos: Vector3) -> Vector3:
	return to_global(curve.get_closest_point(to_local(world_pos)))
