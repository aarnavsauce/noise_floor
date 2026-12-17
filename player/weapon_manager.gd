class_name WeaponManager
extends Node

signal ammo_changed(current: int, max_ammo: int, is_reloading: bool)
signal fire_mode_changed(is_full_auto: bool)

@export var weapon_data: WeaponData
@export var bullet_scene: PackedScene
@export var camera: Camera3D
@export var muzzle_point: Marker3D
@export var viewmodel: Node3D # Assign LeanPivot/WeaponViewmodel in Inspector

@onready var weapon_audio: AudioStreamPlayer = $WeaponAudio

var current_ammo: int
var is_auto_mode: bool = true
var is_ads: bool = false

var _fire_timer: float = 0.0
var _is_reloading: bool = false
var _default_fov: float = 75.0
var _recoil_offset: Vector3 = Vector3.ZERO
var _recoil_rot_x: float = 0.0
var _bob_time: float = 0.0

var _muzzle_light: OmniLight3D = null
var _muzzle_quad: MeshInstance3D = null
var _muzzle_flash_timer: float = 0.0

func _ready() -> void:
	if camera:
		_default_fov = camera.fov
	if weapon_data:
		current_ammo = weapon_data.magazine_size
		is_auto_mode = weapon_data.is_automatic
	if not muzzle_point and viewmodel:
		muzzle_point = viewmodel.find_child("MuzzlePoint", true, false) as Marker3D
	if muzzle_point:
		_muzzle_light = muzzle_point.find_child("MuzzleLight", true, false) as OmniLight3D
		_muzzle_quad = muzzle_point.find_child("MuzzleQuad", true, false) as MeshInstance3D

	if weapon_data:
		ammo_changed.emit(current_ammo, weapon_data.magazine_size, false)
	fire_mode_changed.emit(is_auto_mode)

func _process(delta: float) -> void:
	if not weapon_data:
		return

	_fire_timer = maxf(0.0, _fire_timer - delta)

	# Decay muzzle flash after 0.05s
	if _muzzle_flash_timer > 0.0:
		_muzzle_flash_timer -= delta
		if _muzzle_flash_timer <= 0.0:
			if _muzzle_light:
				_muzzle_light.visible = false
			if _muzzle_quad:
				_muzzle_quad.visible = false

	# 1. ADS Toggle (Right-Click hold)
	is_ads = Input.is_action_pressed("ads") and not _is_reloading
	if camera:
		var target_fov := weapon_data.ads_fov if is_ads else _default_fov
		camera.fov = lerpf(camera.fov, target_fov, 12.0 * delta)

	# 2. Fire-Mode Toggle (B key)
	if weapon_data.has_fire_mode_toggle and Input.is_action_just_pressed("fire_mode"):
		is_auto_mode = not is_auto_mode
		print("Fire Mode: ", "AUTO" if is_auto_mode else "SEMI")
		fire_mode_changed.emit(is_auto_mode)

	# 3. Viewmodel ADS lerping, walk bob, and recoil recovery
	_update_viewmodel(delta)

	if _is_reloading:
		return

	if Input.is_action_just_pressed("reload") and current_ammo < weapon_data.magazine_size:
		_start_reload()
		return

	var wants_fire := Input.is_action_pressed("fire") if is_auto_mode else Input.is_action_just_pressed("fire")
	if wants_fire and _fire_timer <= 0.0:
		if current_ammo > 0:
			_shoot()
		else:
			_start_reload()

func _shoot() -> void:
	_fire_timer = weapon_data.fire_interval
	current_ammo -= 1
	ammo_changed.emit(current_ammo, weapon_data.magazine_size, false)
	_trigger_muzzle_flash()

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

	# 2. Aim from MuzzlePoint toward aim_target; tighten spread while ADS
	var aim_dir := (aim_target - muzzle_point.global_position).normalized()
	var effective_spread := weapon_data.spread_deg * (weapon_data.ads_spread_multiplier if is_ads else 1.0)
	var spread_rad := deg_to_rad(effective_spread)
	aim_dir = aim_dir.rotated(camera.global_transform.basis.x, randf_range(-spread_rad, spread_rad))
	aim_dir = aim_dir.rotated(camera.global_transform.basis.y, randf_range(-spread_rad, spread_rad))

	_play_sfx(weapon_data.sfx_fire, 0.05)
	var player := get_parent()
	if player and player.has_method("emit_noise"):
		player.emit_noise(40.0) # Loud gunshot alerts bots across the zone

	var bullet := bullet_scene.instantiate() as Bullet
	get_tree().current_scene.add_child(bullet)
	bullet.setup(
		muzzle_point.global_position,
		aim_dir.normalized() * weapon_data.muzzle_velocity,
		weapon_data.damage,
		weapon_data.gravity_scale,
		get_parent()
	)

	# 3. Camera kick + viewmodel kickback
	camera.get_parent().get_parent().rotate_x(deg_to_rad(weapon_data.recoil_pitch_deg))
	_recoil_offset += Vector3(0.0, 0.012, 0.065) # Kick back along +Z and slightly up
	_recoil_rot_x += deg_to_rad(3.5)

func _trigger_muzzle_flash() -> void:
	if _muzzle_light:
		_muzzle_light.visible = true
		_muzzle_light.light_energy = randf_range(3.5, 5.5)
	if _muzzle_quad:
		_muzzle_quad.visible = true
		_muzzle_quad.rotation.z = randf_range(0.0, TAU)
		var s := randf_range(0.85, 1.25)
		_muzzle_quad.scale = Vector3(s, s, s)
	_muzzle_flash_timer = 0.05

func _update_viewmodel(delta: float) -> void:
	if not viewmodel:
		return

	var base_pos := weapon_data.ads_position if is_ads else weapon_data.hip_position

	# Subtle walk bob scaled by player horizontal speed (dampened while ADS)
	var bob_offset := Vector3.ZERO
	var player := get_parent() as CharacterBody3D
	if player and player.is_on_floor():
		var horiz_speed := Vector2(player.velocity.x, player.velocity.z).length()
		if horiz_speed > 0.5:
			_bob_time += delta * (4.0 + horiz_speed * 1.4)
			var bob_amp := 0.004 if is_ads else 0.015
			bob_offset.x = cos(_bob_time * 0.5) * bob_amp
			bob_offset.y = sin(_bob_time) * bob_amp * 0.7

	# Smoothly recover recoil kick
	_recoil_offset = _recoil_offset.lerp(Vector3.ZERO, 14.0 * delta)
	_recoil_rot_x = lerpf(_recoil_rot_x, 0.0, 14.0 * delta)

	viewmodel.position = viewmodel.position.lerp(base_pos + bob_offset + _recoil_offset, 12.0 * delta)
	viewmodel.rotation.x = lerpf(viewmodel.rotation.x, _recoil_rot_x, 14.0 * delta)

func _start_reload() -> void:
	_is_reloading = true
	ammo_changed.emit(current_ammo, weapon_data.magazine_size, true)
	_play_sfx(weapon_data.sfx_reload, 0.03)
	await get_tree().create_timer(weapon_data.reload_time).timeout
	current_ammo = weapon_data.magazine_size
	_is_reloading = false
	ammo_changed.emit(current_ammo, weapon_data.magazine_size, false)

func _play_sfx(stream: AudioStream, pitch_jitter: float = 0.05) -> void:
	if not weapon_audio or not stream:
		return
	weapon_audio.stream = stream
	weapon_audio.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	weapon_audio.play()
