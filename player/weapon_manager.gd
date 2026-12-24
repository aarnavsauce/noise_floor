class_name WeaponManager
extends Node

signal ammo_changed(current: int, max_ammo: int, is_reloading: bool)
signal fire_mode_changed(is_full_auto: bool)
signal weapon_switched(weapon_name: String)

@export var weapon_data: WeaponData # Fallback single weapon
@export var loadout: Array[WeaponData] = [] # Drag pistol.tres, ak74.tres, etc. here
@export var bullet_scene: PackedScene
@export var camera: Camera3D
@export var wall_ray: RayCast3D # Child of Camera3D, pointing along -Z (mask = 1)
@export var muzzle_point: Marker3D
@export var viewmodel: Node3D # Assign LeanPivot/WeaponViewmodel in Inspector
@export var inventory: InventoryComponent # Optional: auto-found on parent Player if left empty

@onready var weapon_audio: AudioStreamPlayer = $WeaponAudio

var _viewmodel_default_pos: Vector3 = Vector3.ZERO
var reserve_ammo: int = 0

var current_ammo: int
var is_auto_mode: bool = true
var is_ads: bool = false
var current_index: int = 0
var wall_push_t: float = 0.0 # 0.0 = clear, 1.0 = pressed flat against wall

var _fire_timer: float = 0.0
var _is_reloading: bool = false
var _default_fov: float = 75.0
var _recoil_offset: Vector3 = Vector3.ZERO
var _recoil_rot_x: float = 0.0
var _bob_time: float = 0.0
var _weapon_instance: Node3D = null
var _ammo_per_weapon: Dictionary = {} # Preserves mag count when swapping

var _muzzle_light: OmniLight3D = null
var _muzzle_quad: MeshInstance3D = null
var _muzzle_flash_timer: float = 0.0

func _ready() -> void:
	if loadout.size() > 0:
		call_deferred("equip_weapon", 0)
	
	if camera:
		_default_fov = camera.fov

	if not inventory:
		var player := get_parent()
		if player:
			inventory = player.get_node_or_null("Inventory") as InventoryComponent

	if inventory:
		inventory.inventory_changed.connect(_on_inventory_changed)

	# If loadout is empty, wrap your single weapon_data so existing scenes still work
	if loadout.is_empty() and weapon_data:
		loadout.append(weapon_data)

	if loadout.size() > 0:
		equip_weapon(0)

func _on_inventory_changed() -> void:
	if not weapon_data:
		return
	reserve_ammo = _get_inventory_ammo(weapon_data)
	ammo_changed.emit(current_ammo, reserve_ammo, _is_reloading)

func _get_inventory_ammo(w: WeaponData) -> int:
	if not inventory or not w:
		return 0
	return inventory.get_total_qty(w.ammo_item_id)

func _process(delta: float) -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	
	if not weapon_data:
		return

	# Weapon switching
	if Input.is_action_just_pressed("weapon_1"):
		equip_weapon(0)
	elif Input.is_action_just_pressed("weapon_2"):
		equip_weapon(1)

	_fire_timer = maxf(0.0, _fire_timer - delta)

	# Decay muzzle flash after 0.05s
	if _muzzle_flash_timer > 0.0:
		_muzzle_flash_timer -= delta
		if _muzzle_flash_timer <= 0.0:
			if _muzzle_light:
				_muzzle_light.visible = false
			if _muzzle_quad:
				_muzzle_quad.visible = false

	# 0. Wall-proximity check (runs before ADS so tight walls drop ADS naturally)
	_update_wall_ray()
	var is_blocked_by_wall := wall_push_t >= weapon_data.block_fire_threshold

	# 1. ADS Toggle (Right-Click hold)
	var player := get_parent()
	var is_healing: bool = player != null and player.get("_is_healing") == true

	is_ads = Input.is_action_pressed("ads") and not _is_reloading and not is_blocked_by_wall and not is_healing
	if camera:
		var target_fov := weapon_data.ads_fov if is_ads else _default_fov
		camera.fov = lerpf(camera.fov, target_fov, 12.0 * delta)

	# 2. Fire-Mode Toggle (B key)
	if weapon_data.has_fire_mode_toggle and Input.is_action_just_pressed("fire_mode"):
		is_auto_mode = not is_auto_mode
		print("Fire Mode: ", "AUTO" if is_auto_mode else "SEMI")
		fire_mode_changed.emit(is_auto_mode)

	# 3. Viewmodel ADS lerping, walk bob, recoil recovery, and wall pullback
	_update_viewmodel(delta)

	if _is_reloading:
		return

	if Input.is_action_just_pressed("reload") and current_ammo < weapon_data.magazine_size:
		_start_reload()
		return

	var wants_fire := Input.is_action_pressed("fire") if is_auto_mode else Input.is_action_just_pressed("fire")
	if wants_fire and _fire_timer <= 0.0 and not is_blocked_by_wall:
		if current_ammo > 0:
			_shoot()
		else:
			_start_reload()

func equip_weapon(index: int) -> void:
	if index < 0 or index >= loadout.size():
		return
	if _weapon_instance and index == current_index:
		return

	# Save current mag count ONLY if a weapon is actually active
	if weapon_data and _weapon_instance:
		_ammo_per_weapon[weapon_data] = current_ammo

	_is_reloading = false
	current_index = index
	weapon_data = loadout[index]

	# Restore saved mag or start full
	var default_mag := weapon_data.magazine_size if weapon_data.starting_mag_ammo < 0 else weapon_data.starting_mag_ammo
	current_ammo = _ammo_per_weapon.get(weapon_data, default_mag)
	is_auto_mode = weapon_data.is_automatic

	# Swap the 3D model if this WeaponData has a weapon_scene
	if weapon_data.weapon_scene and viewmodel:
		if _weapon_instance:
			_weapon_instance.queue_free()
		_weapon_instance = weapon_data.weapon_scene.instantiate() as Node3D
		viewmodel.add_child(_weapon_instance)
		muzzle_point = _weapon_instance.find_child("MuzzlePoint", true, false) as Marker3D
	elif not muzzle_point and viewmodel:
		muzzle_point = viewmodel.find_child("MuzzlePoint", true, false) as Marker3D

	reserve_ammo = _get_inventory_ammo(weapon_data)

	if muzzle_point:
		_muzzle_light = muzzle_point.find_child("MuzzleLight", true, false) as OmniLight3D
		_muzzle_quad = muzzle_point.find_child("MuzzleQuad", true, false) as MeshInstance3D

	if wall_ray:
		wall_ray.target_position = Vector3(0.0, 0.0, -weapon_data.barrel_length)

	ammo_changed.emit(current_ammo, reserve_ammo, false)
	fire_mode_changed.emit(is_auto_mode)
	weapon_switched.emit(weapon_data.weapon_name)

func _update_wall_ray() -> void:
	if not wall_ray or not wall_ray.is_colliding():
		wall_push_t = 0.0
		return

	var hit_dist := wall_ray.global_position.distance_to(wall_ray.get_collision_point())
	var max_dist := absf(wall_ray.target_position.z)
	if max_dist > 0.001:
		wall_push_t = clampf(1.0 - (hit_dist / max_dist), 0.0, 1.0)
	else:
		wall_push_t = 0.0

func _shoot() -> void:

	var player := get_parent()
	if player and player.get("_is_healing"):
		return

	_fire_timer = weapon_data.fire_interval
	current_ammo -= 1
	_ammo_per_weapon[weapon_data] = current_ammo
	reserve_ammo = _get_inventory_ammo(weapon_data)
	ammo_changed.emit(current_ammo, reserve_ammo, false)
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

	if player and player.has_method("emit_noise"):
		player.emit_noise(40.0, true)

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
	_recoil_offset += Vector3(0.0, 0.012, 0.065)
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

	# Option 2: Wall pullback position & rotation layered on top of ADS/hip/bob/recoil
	var wall_pos := weapon_data.pullback_pos * wall_push_t
	var wall_rot := Vector3(
		deg_to_rad(weapon_data.pullback_rot_deg.x),
		deg_to_rad(weapon_data.pullback_rot_deg.y),
		deg_to_rad(weapon_data.pullback_rot_deg.z)
	) * wall_push_t

	var target_pos := base_pos + bob_offset + _recoil_offset + wall_pos
	var target_rot := Vector3(_recoil_rot_x, 0.0, 0.0) + wall_rot

	viewmodel.position = viewmodel.position.lerp(target_pos, 12.0 * delta)
	viewmodel.rotation = viewmodel.rotation.lerp(target_rot, 14.0 * delta)

func _start_reload() -> void:
	var player := get_parent()
	reserve_ammo = _get_inventory_ammo(weapon_data)
	if _is_reloading or current_ammo >= weapon_data.magazine_size or reserve_ammo <= 0 or (player and player.get("_is_healing")):
		return

	_is_reloading = true
	var reloading_index := current_index
	ammo_changed.emit(current_ammo, reserve_ammo, true)
	_play_sfx(weapon_data.sfx_reload, 0.03)
	await get_tree().create_timer(weapon_data.reload_time).timeout

	# If player swapped weapons mid-reload, don't overwrite the new weapon's ammo
	if not _is_reloading or current_index != reloading_index:
		return

	var available := _get_inventory_ammo(weapon_data)
	var needed := weapon_data.magazine_size - current_ammo
	var taken := mini(needed, available)
	if taken > 0 and inventory and inventory.consume_item_id(weapon_data.ammo_item_id, taken):
		current_ammo += taken

	reserve_ammo = _get_inventory_ammo(weapon_data)
	_ammo_per_weapon[weapon_data] = current_ammo
	_is_reloading = false
	ammo_changed.emit(current_ammo, reserve_ammo, false)

func _play_sfx(stream: AudioStream, pitch_jitter: float = 0.05) -> void:
	if not stream:
		return
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()

func reset_on_respawn() -> void:
	_recoil_offset = Vector3.ZERO
	_recoil_rot_x = 0.0
	_is_reloading = false
	is_ads = false
	if viewmodel:
		viewmodel.position = _viewmodel_default_pos
		viewmodel.rotation = Vector3.ZERO
		
