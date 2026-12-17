extends CharacterBody3D

@export_group("Movement")
@export var walk_speed: float = 3.6
@export var sprint_speed: float = 6.2
@export var crouch_speed: float = 2.0
@export var acceleration: float = 12.0
@export var gravity: float = 18.0

@export_group("Camera & Lean")
@export var mouse_sensitivity: float = 0.0022
@export var stand_height: float = 1.55
@export var crouch_height: float = 0.95
@export var lean_distance: float = 0.45
@export var lean_angle_deg: float = 4.5
@export var lean_speed: float = 10.0

@onready var head_pivot: Node3D = $HeadPivot
@onready var lean_pivot: Node3D = $HeadPivot/LeanPivot
@onready var lean_cast: RayCast3D = $HeadPivot/LeanCast
@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var health: HealthComponent = $HealthComponent
@onready var health_label: Label = $HUD/HealthLabel

@onready var death_screen: ColorRect = $HUD/DeathScreen
@onready var respawn_button: Button = $HUD/DeathScreen/VBoxContainer/RespawnButton
@onready var restart_button: Button = $HUD/DeathScreen/VBoxContainer/RestartButton

@export_group("Audio")
@export var sfx_footstep: AudioStream
@export var sfx_hurt: AudioStream

@onready var player_audio: AudioStreamPlayer = $PlayerAudio

var _last_health: float = 100.0

var _spawn_transform: Transform3D

var _capsule: CapsuleShape3D
# crouching toggle
var is_crouching: bool = false

var _footstep_noise_timer: float = 0.0

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_capsule = collision_shape.shape as CapsuleShape3D
	lean_cast.collision_mask = 1
	_spawn_transform = global_transform

	health.health_changed.connect(_on_health_changed)
	health.died.connect(_on_died)
	respawn_button.pressed.connect(_on_respawn_pressed)
	restart_button.pressed.connect(_on_restart_pressed)

	death_screen.visible = false
	_last_health = health.max_health
	_on_health_changed(health.current_health, health.max_health)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		head_pivot.rotate_x(-event.relative.y * mouse_sensitivity)
		head_pivot.rotation.x = clampf(head_pivot.rotation.x, deg_to_rad(-85.0), deg_to_rad(85.0))

	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	# 1. Gravity
	if not is_on_floor():
		velocity.y -= gravity * delta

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
	var wm := find_child("WeaponManager", true, false) as WeaponManager
	if wm and wm.is_ads:
		speed *= 0.65	

	velocity.x = lerpf(velocity.x, wish_dir.x * speed, acceleration * delta)
	velocity.z = lerpf(velocity.z, wish_dir.z * speed, acceleration * delta)
	move_and_slide()

	# 4. Corner Lean (Q / E) with wall-clip check
	var lean_input := Input.get_axis("lean_left", "lean_right") # -1 left, +1 right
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
		# Play local footstep audio (softer while crouched, punchier while sprinting)
		var step_vol := -10.0 if is_crouching else (0.0 if wants_sprint else -4.0)
		_play_player_sfx(sfx_footstep, 0.08, step_vol)

		# Only alert nearby enemies when upright (crouching stays silent to AI)
		if not is_crouching:
			var noise_radius := 7.5 if wants_sprint else 2.5
			emit_noise(noise_radius)

		_footstep_noise_timer = 0.32 if wants_sprint else (0.55 if is_crouching else 0.42)
	
# health functions
func _on_health_changed(current: float, _maximum: float) -> void:
	if current < _last_health and current > 0.0:
		_play_player_sfx(sfx_hurt, 0.06, 0.0)
	_last_health = current

	if health_label:
		health_label.text = "HP: %d" % int(ceilf(current))

func _on_died() -> void:
	death_screen.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = true

func _on_respawn_pressed() -> void:
	# Restore player in-place without reloading the scene or breaking NavMesh state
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
		
# noise functions
func emit_noise(radius: float) -> void:
	for enemy: Node in get_tree().get_nodes_in_group("enemies"):
		if enemy is EnemyBot and enemy.global_position.distance_to(global_position) <= radius:
			enemy.hear_sound(global_position)

# play player sfx
func _play_player_sfx(stream: AudioStream, pitch_jitter: float = 0.08, volume_db: float = 0.0) -> void:
	if not player_audio or not stream:
		return
	player_audio.stream = stream
	player_audio.volume_db = volume_db
	player_audio.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	player_audio.play()

func _on_restart_pressed() -> void:
	# Unpause first before reloading the entire zone
	get_tree().paused = false
	get_tree().call_deferred("reload_current_scene")
