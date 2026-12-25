extends CharacterBody3D

@export_group("Movement")
@export var walk_speed: float = 3.6
@export var sprint_speed: float = 6.2
@export var crouch_speed: float = 2.0
@export var acceleration: float = 12.0
@export var gravity: float = 18.0
@export var jump_velocity: float = 6.6
@export var fall_gravity_multiplier: float = 0.65

@export_group("Camera & Lean")
@export var mouse_sensitivity: float = 0.0022
@export var stand_height: float = 1.55
@export var crouch_height: float = 0.95
@export var lean_distance: float = 0.45
@export var lean_angle_deg: float = 4.5
@export var lean_speed: float = 10.0

@onready var camera: Camera3D = $HeadPivot/LeanPivot/Camera3D
@onready var head_pivot: Node3D = $HeadPivot
@onready var lean_pivot: Node3D = $HeadPivot/LeanPivot
@onready var lean_cast: RayCast3D = $HeadPivot/LeanCast
@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var health: HealthComponent = $HealthComponent
#@onready var health_label: Label = $HUD/HealthLabel
@onready var health_bar: ProgressBar = $HUD/HealthBar
@onready var death_screen: ColorRect = $DeathCanvasLayer/DeathScreen
#@onready var restart_button: Button = $DeathCanvasLayer/DeathScreen/VBoxContainer/RestartButton
@onready var ammo_label: Label = $HUD/AmmoLabel
@onready var fire_mode_label: Label = $HUD/FireModeLabel
@onready var weapon_manager: WeaponManager = $WeaponManager
@onready var player_audio: AudioStreamPlayer = $PlayerAudio
@onready var damage_flash: ColorRect = $HUD/DamageFlash
@onready var medkit_label: Label = $HUD/MedkitLabel
@onready var load_save_btn: Button = $DeathCanvasLayer/DeathScreen/VBoxContainer/LoadSaveButton
@onready var main_menu_btn: Button = $DeathCanvasLayer/DeathScreen/VBoxContainer/MainMenuButton

@export_group("Audio")
@export var sfx_footstep: AudioStream
@export var sfx_hurt: AudioStream

@export_group("Survival")
@export var max_medkits: int = 3
@export var medkits: int = 0
@export var medkit_heal_amount: float = 45.0
@export var medkit_use_time: float = 1.6 # Forces you to duck into cover before using
@export var sfx_heal: AudioStream
@export var starting_pistol_ammo: ItemData

signal medkit_changed(count: int, is_healing: bool)

var _pending_heal_amount: float = 0.0
var _healing_from_inventory: bool = false
var _is_healing: bool = false
var _heal_timer: float = 0.0

var _last_health: float = 100.0
var _damage_flash_alpha: float = 0.0
var _trauma: float = 0.0
var _spawn_transform: Transform3D
var _capsule: CapsuleShape3D
var is_crouching: bool = false
var _footstep_noise_timer: float = 0.0
var _can_restart: bool = false

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_capsule = collision_shape.shape as CapsuleShape3D
	lean_cast.collision_mask = 1
	_spawn_transform = global_transform

	health.health_changed.connect(_on_health_changed)
	health.died.connect(_on_died)
	medkit_changed.connect(_on_medkit_changed)

	#restart_button.pressed.connect(_on_restart_pressed)
	death_screen.visible = false

	_last_health = health.max_health
	_on_health_changed(health.current_health, health.max_health)
	
	if load_save_btn:
		load_save_btn.pressed.connect(_on_load_save_pressed)
	if main_menu_btn:
		main_menu_btn.pressed.connect(_on_main_menu_pressed)

	if has_node("Inventory"):
		var inv := $Inventory as InventoryComponent
		if starting_pistol_ammo:
			inv.add_item(starting_pistol_ammo, 24)
		inv.inventory_changed.connect(_on_inventory_changed)

	medkit_changed.emit(_get_inv_medkits(), _is_healing)

	if weapon_manager:
		weapon_manager.ammo_changed.connect(_on_ammo_changed)
		weapon_manager.fire_mode_changed.connect(_on_fire_mode_changed)
		if weapon_manager.weapon_data:
			_on_ammo_changed(weapon_manager.current_ammo, weapon_manager._get_inventory_ammo(weapon_manager.weapon_data), false)
		_on_fire_mode_changed(weapon_manager.is_auto_mode)
		
	mouse_sensitivity = SaveManager.mouse_sensitivity
	if SaveManager.pending_load:
		SaveManager.call_deferred("apply_save_to_player", self)

func _on_inventory_changed() -> void:
	medkit_changed.emit(_get_inv_medkits(), _is_healing)

func _get_inv_medkits() -> int:
	if has_node("Inventory"):
		return ($Inventory as InventoryComponent).get_total_qty("medkit")
	return medkits

func _on_medkit_changed(count: int, is_healing: bool) -> void:
	if is_healing:
		medkit_label.text = "MED: %d  [HEALING...]" % count
	else:
		medkit_label.text = "MED: %d" % count

func start_medkit_heal(heal_amount: float, from_inventory: bool = false) -> bool:
	if _is_healing or not health or health.current_health >= health.max_health:
		return false
	_is_healing = true
	_pending_heal_amount = heal_amount
	_healing_from_inventory = from_inventory
	_heal_timer = medkit_use_time
	medkit_changed.emit(_get_inv_medkits(), true)
	_play_player_sfx(sfx_heal, 0.05, -2.0)
	return true

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		head_pivot.rotate_x(-event.relative.y * mouse_sensitivity)
		head_pivot.rotation.x = clampf(head_pivot.rotation.x, deg_to_rad(-85.0), deg_to_rad(85.0))



func _physics_process(delta: float) -> void:
	# 1. Gravity
	if not is_on_floor():
		if velocity.y > 0.0:
			velocity.y -= gravity * delta
		else:
			velocity.y -= gravity * fall_gravity_multiplier * delta

	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	# 2. Toggle Crouch (and stand up automatically if sprinting forward)
	if Input.is_action_just_pressed("crouch"):
		is_crouching = not is_crouching

	var wants_sprint := Input.is_action_pressed("sprint") and Input.is_action_pressed("move_forward")
	if wants_sprint and is_crouching:
		is_crouching = false

	var target_head_y := crouch_height if is_crouching else stand_height
	head_pivot.position.y = lerpf(head_pivot.position.y, target_head_y, 12.0 * delta)

	if _capsule:
		var target_cap_h := 1.15 if is_crouching else 1.8
		_capsule.height = lerpf(_capsule.height, target_cap_h, 12.0 * delta)
		collision_shape.position.y = _capsule.height * 0.5

	# 3. Movement speed & input
	var speed := walk_speed
	if is_crouching:
		speed = crouch_speed
	elif wants_sprint:
		speed = sprint_speed

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish_dir := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	if weapon_manager and weapon_manager.is_ads:
		speed *= 0.65

	velocity.x = lerpf(velocity.x, wish_dir.x * speed, acceleration * delta)
	velocity.z = lerpf(velocity.z, wish_dir.z * speed, acceleration * delta)
	move_and_slide()

	# 4. Corner Lean (Q / E) with wall-clip check
	var lean_input := Input.get_axis("lean_left", "lean_right")
	var allowed_offset := lean_input * lean_distance

	if not is_zero_approx(lean_input):
		lean_cast.target_position = Vector3(lean_input * (lean_distance + 0.25), 0.0, 0.0)
		lean_cast.force_raycast_update()
		if lean_cast.is_colliding():
			var hit_dist := lean_cast.get_collision_point().distance_to(head_pivot.global_position)
			allowed_offset = lean_input * maxf(0.0, hit_dist - 0.25)

	lean_pivot.position.x = lerpf(lean_pivot.position.x, allowed_offset, lean_speed * delta)
	lean_pivot.rotation.z = lerpf(lean_pivot.rotation.z, -lean_input * deg_to_rad(lean_angle_deg), lean_speed * delta)

	# 5. Footstep audio & AI noise broadcast
	if _footstep_noise_timer > 0.0:
		_footstep_noise_timer -= delta

	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and horiz_speed > 1.0 and _footstep_noise_timer <= 0.0:
		var step_vol := -10.0 if is_crouching else (0.0 if wants_sprint else -4.0)
		_play_player_sfx(sfx_footstep, 0.08, step_vol)

		if not is_crouching:
			var noise_radius := 14.0 if wants_sprint else 7.5
			emit_noise(noise_radius, false)

		_footstep_noise_timer = 0.32 if wants_sprint else (0.55 if is_crouching else 0.42)

	if damage_flash and _damage_flash_alpha > 0.0:
		_damage_flash_alpha = maxf(0.0, _damage_flash_alpha - 2.6 * delta)
		damage_flash.color.a = _damage_flash_alpha

	if _trauma > 0.0:
		_trauma = maxf(0.0, _trauma - 3.2 * delta)
		var shake := _trauma * _trauma * 0.045
		camera.rotation.z = randf_range(-shake, shake)
		camera.rotation.x = randf_range(-shake, shake) * 0.4
	else:
		camera.rotation.z = lerpf(camera.rotation.z, 0.0, 12.0 * delta)
		camera.rotation.x = lerpf(camera.rotation.x, 0.0, 12.0 * delta)

	# 6. Medkit / Bandage usage (hold/press H, cancels if sprinting)
	if Input.is_action_just_pressed("heal") and not _is_healing and _get_inv_medkits() > 0:
		start_medkit_heal(medkit_heal_amount, true)

	if _is_healing:
		if wants_sprint:
			_is_healing = false
			_healing_from_inventory = false
			medkit_changed.emit(_get_inv_medkits(), false)
		else:
			_heal_timer -= delta
			if _heal_timer <= 0.0:
				_is_healing = false
				var consumed := true
				if _healing_from_inventory and has_node("Inventory"):
					consumed = ($Inventory as InventoryComponent).consume_item_id("medkit", 1)
				elif not _healing_from_inventory:
					medkits = maxi(0, medkits - 1)
				_healing_from_inventory = false
				if consumed:
					health.current_health = minf(health.max_health, health.current_health + _pending_heal_amount)
					health.health_changed.emit(health.current_health, health.max_health)
				medkit_changed.emit(_get_inv_medkits(), false)

func _on_ammo_changed(current: int, max_ammo: int, is_reloading: bool) -> void:
	if not ammo_label:
		return
	if is_reloading:
		ammo_label.text = "RELOADING..."
		ammo_label.modulate = Color(1.0, 0.78, 0.2)
	else:
		ammo_label.text = "%02d / %02d" % [current, max_ammo]
		ammo_label.modulate = Color(1.0, 0.3, 0.25) if current <= 5 else Color(0.92, 0.92, 0.88)

func _on_fire_mode_changed(is_full_auto: bool) -> void:
	if not fire_mode_label:
		return
	fire_mode_label.text = "AUTO" if is_full_auto else "SEMI"

func _on_health_changed(current: float, max_hp: float) -> void:
	if current < _last_health and current > 0.0:
		var dmg := _last_health - current
		var ratio := (dmg / max_hp) if max_hp > 0.0 else 0.0
		_play_player_sfx(sfx_hurt, 0.06, 0.0)
		_damage_flash_alpha = clampf(_damage_flash_alpha + 0.35 + ratio * 0.6, 0.0, 0.75)
		_trauma = clampf(_trauma + 0.45 + ratio * 0.7, 0.0, 1.0)
	_last_health = current
	
	if health_bar:
		health_bar.max_value = max_hp
		health_bar.value = current

	#if health_label:
	#	health_label.text = "HP: %d" % int(ceilf(current))

func _on_died() -> void:
	death_screen.visible = true
	_can_restart = false

	if load_save_btn:
		load_save_btn.visible = SaveManager.has_save()
		load_save_btn.disabled = true
	if main_menu_btn:
		main_menu_btn.disabled = true

	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = true

	await get_tree().create_timer(0.8, true).timeout
	if death_screen.visible:
		_can_restart = true
		if load_save_btn:
			load_save_btn.disabled = false
		if main_menu_btn:
			main_menu_btn.disabled = false
			
func _on_load_save_pressed() -> void:
	if not _can_restart:
		return
	_can_restart = false
	if SaveManager.has_save():
		SaveManager.pending_load = true
	get_tree().paused = false
	get_tree().call_deferred("reload_current_scene")

func _on_main_menu_pressed() -> void:
	if not _can_restart:
		return
	_can_restart = false
	get_tree().paused = false
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

func _on_respawn_pressed() -> void:
	global_transform = _spawn_transform
	velocity = Vector3.ZERO
	health.current_health = health.max_health
	_on_health_changed(health.current_health, health.max_health)

	death_screen.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_tree().paused = false

	var blackboard := get_tree().current_scene.find_child("SquadAlpha", true, false) as SquadBlackboard
	if blackboard:
		blackboard.primary_engager = null

	if weapon_manager and weapon_manager.has_method("reset_on_respawn"):
		weapon_manager.reset_on_respawn()

func emit_noise(radius: float, is_gunshot: bool = true) -> void:
	for enemy: Node in get_tree().get_nodes_in_group("enemies"):
		if enemy is EnemyBot and enemy.global_position.distance_to(global_position) <= radius:
			enemy.hear_sound(global_position, is_gunshot)

func _play_player_sfx(stream: AudioStream, pitch_jitter: float = 0.08, volume_db: float = 0.0) -> void:
	if not player_audio or not stream:
		return
	player_audio.stream = stream
	player_audio.volume_db = volume_db
	player_audio.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	player_audio.play()

func add_medkit(amount: int = 1) -> bool:
	if medkits >= max_medkits:
		return false
	medkits = mini(medkits + amount, max_medkits)
	medkit_changed.emit(_get_inv_medkits(), _is_healing)
	return true

func _on_restart_pressed() -> void:
	if not _can_restart:
		return
	_can_restart = false
	get_tree().paused = false
	get_tree().call_deferred("reload_current_scene")
