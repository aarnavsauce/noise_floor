class_name WeaponManager
extends Node

@export var weapon_data: WeaponData
@export var bullet_scene: PackedScene
@export var camera: Camera3D
@export var muzzle_point: Marker3D

var current_ammo: int
var _fire_timer: float = 0.0
var _is_reloading: bool = false

func _ready() -> void:
	if weapon_data:
		current_ammo = weapon_data.magazine_size

func _process(delta: float) -> void:
	if not weapon_data or _is_reloading:
		return

	_fire_timer = maxf(0.0, _fire_timer - delta)

	if Input.is_action_just_pressed("reload") and current_ammo < weapon_data.magazine_size:
		_start_reload()
		return

	if Input.is_action_pressed("fire") and _fire_timer <= 0.0:
		if current_ammo > 0:
			_shoot()
		else:
			_start_reload()

func _shoot() -> void:
	_fire_timer = weapon_data.fire_interval
	current_ammo -= 1

	# 1. Raycast from exact center of camera to find what the crosshair is pointing at
	var cam_origin := camera.global_position
	var cam_forward := -camera.global_transform.basis.z
	var aim_target := cam_origin + cam_forward * 200.0

	var query := PhysicsRayQueryParameters3D.create(cam_origin, aim_target)
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.collision_mask = 1 | 4 # World + Enemy_Hurtbox
	if get_parent() is CollisionObject3D:
		query.exclude = [get_parent().get_rid()]

	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		aim_target = hit.position

	# 2. Aim from MuzzlePoint toward that exact aim_target, then apply weapon spread
	var aim_dir := (aim_target - muzzle_point.global_position).normalized()
	var spread_rad := deg_to_rad(weapon_data.spread_deg)
	aim_dir = aim_dir.rotated(camera.global_transform.basis.x, randf_range(-spread_rad, spread_rad))
	aim_dir = aim_dir.rotated(camera.global_transform.basis.y, randf_range(-spread_rad, spread_rad))

	var bullet := bullet_scene.instantiate() as Bullet
	get_tree().current_scene.add_child(bullet)
	bullet.setup(
		muzzle_point.global_position,
		aim_dir.normalized() * weapon_data.muzzle_velocity,
		weapon_data.damage,
		weapon_data.gravity_scale,
		get_parent()
	)

	# Simple camera kick
	camera.get_parent().get_parent().rotate_x(deg_to_rad(weapon_data.recoil_pitch_deg))

func _start_reload() -> void:
	_is_reloading = true
	await get_tree().create_timer(weapon_data.reload_time).timeout
	current_ammo = weapon_data.magazine_size
	_is_reloading = false
