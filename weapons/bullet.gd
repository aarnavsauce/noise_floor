class_name Bullet
extends Node3D

@export var sfx_impact: AudioStream

var velocity: Vector3 = Vector3.ZERO
var damage: float = 35.0
var gravity_scale: float = 1.0
var shooter: Node3D = null
var _lifetime: float = 3.0

func setup(start_pos: Vector3, initial_velocity: Vector3, base_damage: float, grav_scale: float, owner_node: Node3D) -> void:
	global_position = start_pos
	velocity = initial_velocity
	damage = base_damage
	gravity_scale = grav_scale
	shooter = owner_node
	if velocity.length_squared() > 0.001:
		look_at(global_position + velocity, Vector3.UP)

	# Broadcast gunshot noise if fired by the player
	if shooter and shooter.has_method("emit_noise"):
		shooter.emit_noise(32.0)

func _physics_process(delta: float) -> void:
	_lifetime -= delta
	if _lifetime <= 0.0:
		queue_free()
		return

	var next_pos := global_position + velocity * delta
	velocity.y -= 9.8 * gravity_scale * delta

	var query := PhysicsRayQueryParameters3D.create(global_position, next_pos)
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.collision_mask = 1 | 2 | 4
	if shooter:
		query.exclude = [shooter.get_rid()]

	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		var collider = hit.collider
		if collider is HitboxComponent:
			collider.apply_hit(damage)
		_spawn_impact_sound(hit.position)
		queue_free()
		return

	global_position = next_pos
	if velocity.length_squared() > 0.001:
		look_at(global_position + velocity, Vector3.UP)
		
func _spawn_impact_sound(pos: Vector3) -> void:
	if not sfx_impact:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = sfx_impact
	p.max_distance = 30.0
	p.pitch_scale = randf_range(0.9, 1.1)
	get_tree().current_scene.add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()
