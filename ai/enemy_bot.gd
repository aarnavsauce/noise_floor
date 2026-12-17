class_name EnemyBot
extends CharacterBody3D

enum State { PATROL, INVESTIGATE, ENGAGE_COVER, PEEK_AND_FIRE, RELOAD_COVER, AMBUSH_HOLD, FLANK }

@export_group("Combat & Movement")
@export var bullet_scene: PackedScene
@export var walk_speed: float = 2.6
@export var sprint_speed: float = 5.2
@export var sight_range: float = 45.0
@export var fov_deg: float = 110.0
@export var reaction_delay: float = 0.45 # Fair telegraph window before firing
@export var spread_deg: float = 2.5
@export var bullet_speed: float = 280.0
@export var bullet_damage: float = 22.0
@export var desperation_hp_ratio: float = 0.35 # bum rush when below 35% hp
@export var mag_size: int = 12
@export var reload_time: float = 2.1

@export_group("Audio")
@export var sfx_fire: AudioStream
@export var sfx_alert: AudioStream
@export var sfx_reload: AudioStream
@export var sfx_hurt: AudioStream
@export var sfx_death: AudioStream

var _ammo_in_mag: int = 12
var _investigate_pos: Vector3 = Vector3.ZERO

@export var preferred_min_range: float = 7.0
@export var preferred_max_range: float = 16.0

@export_group("References")
@export var blackboard: SquadBlackboard
@export var patrol_points: Array[Marker3D] = []

# rush range
@export var rush_range: float = 8.0 # inside this distance, ignore cover and push straight in

@onready var nav_agent: NavigationAgent3D = $NavigationAgent3D
@onready var health: HealthComponent = $HealthComponent
@onready var muzzle: Marker3D = $MuzzlePoint
@onready var visual_mesh: MeshInstance3D = $VisualMesh
@onready var head_mesh: MeshInstance3D = $VisualMesh/HeadMesh

@onready var voice_player: AudioStreamPlayer3D = $VoicePlayer
@onready var weapon_player: AudioStreamPlayer3D = $WeaponPlayer

@onready var _muzzle_light: OmniLight3D = muzzle.find_child("MuzzleLight", true, false) as OmniLight3D
@onready var _muzzle_quad: MeshInstance3D = muzzle.find_child("MuzzleQuad", true, false) as MeshInstance3D
var _muzzle_flash_timer: float = 0.0

var current_state: State = State.PATROL
var current_cover: CoverNode = null
var _patrol_idx: int = 0
var _state_timer: float = 0.0
var _burst_remaining: int = 0
var _burst_cooldown: float = 0.0
var _is_peeking: bool = false
var _player: Node3D = null
var _reposition_cooldown: float = 0.0
var _reloads_at_current_cover: int = 0

# blacklist failed/unreachable cover node
var _last_failed_cover: CoverNode = null
var _failed_cover_timer: float = 0.0

# Patrol State Variables
var _wander_target: Vector3 = Vector3.ZERO
var _has_wander_target: bool = false
var _wander_pause_timer: float = 0.0

# investigation scan timer
var _investigate_scan_timer: float = 0.0

func _ready() -> void:
	add_to_group("enemies")
	health.died.connect(_on_died)
	health.health_changed.connect(_on_damaged)
	_player = get_tree().get_first_node_in_group("player")
	if not blackboard and get_parent() is SquadBlackboard:
		blackboard = get_parent()

func _physics_process(delta: float) -> void:
	
	if _muzzle_flash_timer > 0.0:
		_muzzle_flash_timer -= delta
		if _muzzle_flash_timer <= 0.0:
			if _muzzle_light:
				_muzzle_light.visible = false
			if _muzzle_quad:
				_muzzle_quad.visible = false
				
				
	if health.current_health <= 0.0:
		return

	if _reposition_cooldown > 0.0:
		_reposition_cooldown -= delta

	if not is_on_floor():
		velocity.y -= 18.0 * delta

	_update_vision()
	
	if _failed_cover_timer > 0.0:
		_failed_cover_timer -= delta
		if _failed_cover_timer <= 0.0:
			_last_failed_cover = null

	# Promote self to primary_engager if the previous point-man died or cleared the slot
	if blackboard and blackboard.is_alerted:
		if not is_instance_valid(blackboard.primary_engager) or blackboard.primary_engager.health.current_health <= 0.0:
			blackboard.primary_engager = self

	match current_state:
		State.PATROL:
			_state_patrol(delta)
		State.INVESTIGATE:
			_state_investigate(delta)
		State.ENGAGE_COVER:
			_state_engage_cover(delta)
		State.PEEK_AND_FIRE:
			_state_peek_and_fire(delta)
		State.RELOAD_COVER:
			_state_reload_cover(delta)
		State.AMBUSH_HOLD:
			_state_ambush_hold(delta)
		State.FLANK:
			_state_flank(delta)

	if Engine.get_physics_frames() % 60 == 0:
		print(name, " | state=", State.keys()[current_state], " | pos=", global_position, " | vel=", velocity, " | floor=", is_on_floor())
	move_and_slide()
	
	
# sound function
func _play_3d(player: AudioStreamPlayer3D, stream: AudioStream, pitch_jitter: float = 0.08) -> void:
	if not player or not stream:
		return
	player.stream = stream
	player.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	player.play()

# --- VISION & AWARENESS ---
func _update_vision() -> void:
	if not _player:
		return
	var eye_pos := global_position + Vector3.UP * 1.5
	var target_pos := _player.global_position + Vector3.UP * 0.65
	var to_player := target_pos - eye_pos
	var dist := to_player.length()

	# Scale down detection range by 40% while the player is crouched
	var effective_sight_range := sight_range
	if "is_crouching" in _player and _player.is_crouching:
		effective_sight_range *= 0.6

	if dist > effective_sight_range:
		return

	var forward := -global_transform.basis.z
	if rad_to_deg(forward.angle_to(to_player.normalized())) > fov_deg * 0.5 and current_state == State.PATROL:
		return

	var query := PhysicsRayQueryParameters3D.create(eye_pos, target_pos)
	query.collision_mask = 1 | 2 # World + Player
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)

	if hit and hit.collider == _player:
		if blackboard:
			blackboard.report_sighting(_player, self)
		if current_state == State.PATROL:
			var is_close := dist <= preferred_min_range
			var is_point_man := blackboard != null and blackboard.primary_engager == self
			if is_close or is_point_man:
				_enter_state(State.PEEK_AND_FIRE)
			else:
				_enter_state(State.ENGAGE_COVER)
				


# --- STATE 1: PATROL ---
func _state_patrol(delta: float) -> void:
	if blackboard and blackboard.is_alerted:
		if blackboard.primary_engager == self:
			_enter_state(State.PEEK_AND_FIRE)
		else:
			_enter_state(State.ENGAGE_COVER)
		return

	# Use explicit Marker3D patrol_points if assigned; otherwise wander the NavMesh
	if not patrol_points.is_empty():
		var dest := patrol_points[_patrol_idx].global_position
		if global_position.distance_to(dest) < 1.2:
			_patrol_idx = (_patrol_idx + 1) % patrol_points.size()
		else:
			_move_along_nav(dest, walk_speed * 0.75, delta)
		return

	if _wander_pause_timer > 0.0:
		_wander_pause_timer -= delta
		velocity.x = lerpf(velocity.x, 0.0, 8.0 * delta)
		velocity.z = lerpf(velocity.z, 0.0, 8.0 * delta)
		# Slow head/body scan while pausing at a corner
		rotate_y(sin(_state_timer * 1.5) * 0.6 * delta)
		_state_timer += delta
		return

	if not _has_wander_target or global_position.distance_to(_wander_target) < 1.2:
		_pick_new_wander_point()
		_wander_pause_timer = randf_range(1.2, 2.8)
		return

	_move_along_nav(_wander_target, walk_speed * 0.75, delta)
	
# helper funcion for _pick_new_wander_point()
func _pick_new_wander_point() -> void:
	var nav_map := nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return

	for i in range(6):
		var candidate := NavigationServer3D.map_get_random_point(nav_map, 1, false)
		var dist := global_position.distance_to(candidate)
		if dist >= 5.0 and dist <= 22.0:
			_wander_target = candidate
			_has_wander_target = true
			return

# --- STATE 2: ENGAGE COVER ---
func _state_engage_cover(delta: float) -> void:
	_state_timer += delta
	var is_point_man := blackboard != null and blackboard.primary_engager == self
	
	if _should_rush():
		if current_cover:
			current_cover.release(self)
			current_cover = null
		_investigate_pos = blackboard.last_known_pos
		_enter_state(State.INVESTIGATE)
		return
	
	if current_cover:
		_last_failed_cover = current_cover
		_failed_cover_timer = 8.0
		current_cover.release(self)
		current_cover = null

	# Abort cover run if taking too long (> 4.0s) or stalled at NavMesh edge / corner (> 0.8s)
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var is_stalled := _state_timer > 0.8 and Vector2(velocity.x, velocity.z).length() < 0.35
	if _state_timer > 4.0 or is_stalled:
		if current_cover:
			_last_failed_cover = current_cover
			_failed_cover_timer = 8.0
			current_cover.release(self)
			current_cover = null
		_reposition_cooldown = 4.0
		_investigate_pos = threat
		_enter_state(State.INVESTIGATE) # Walk directly to the player's last known position
		return

	# Support bots out of sight pivot straight into flanking instead of camping initial cover
	if not is_point_man and blackboard and blackboard.time_since_seen > 0.5 and _reposition_cooldown <= 0.0:
		_reposition_cooldown = 5.0
		_enter_state(State.FLANK)
		return

	if not current_cover or (not current_cover.is_available() and current_cover.occupant != self):
		current_cover = _find_best_cover(false)
		if current_cover:
			current_cover.claim(self)

	if not current_cover:
		_enter_state(State.PEEK_AND_FIRE)
		return

	if global_position.distance_to(current_cover.global_position) < 0.95:
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)
		
	

# --- STATE 3: PEEK AND FIRE ---
func _state_peek_and_fire(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var dist_to_threat := global_position.distance_to(threat)
	var is_point_man := blackboard != null and blackboard.primary_engager == self
	
	if _should_rush():
		if current_cover:
			current_cover.release(self)
			current_cover = null
		_investigate_pos = blackboard.last_known_pos
		_enter_state(State.INVESTIGATE)
		return

	# --- 1. DESPERATION BUM-RUSH (Dying Enemy < 35% HP) ---
	if _is_desperate():
		if current_cover:
			current_cover.release(self)
			current_cover = null
		_set_crouch_visual(false)

		if dist_to_threat > 2.5:
			_move_along_nav(threat, sprint_speed, delta)
		else:
			_face_position(threat, delta)
			velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

		_handle_burst_fire(threat, delta)
		return

	_face_position(threat, delta)

	# --- 2. OUT-OF-SIGHT ROLE SPLIT ---
	if blackboard and blackboard.time_since_seen > 0.35:
		if is_point_man:
			# Primary engager immediately takes cover when out of player's sight
			if current_cover == null:
				var cover := _find_best_cover(false)
				if cover:
					_enter_state(State.ENGAGE_COVER)
					return
		else:
			# Other squadmates immediately flank when out of player's sight
			if _reposition_cooldown <= 0.0:
				_reposition_cooldown = 5.0
				_enter_state(State.FLANK)
				return

# Stop firing at empty air if target stays hidden: ambush briefly (4.5s-11s), then sweep & stand down
	if blackboard and blackboard.time_since_seen > 4.5:
		if blackboard.time_since_seen < 11.0 and current_cover != null:
			_enter_state(State.AMBUSH_HOLD)
			return
		elif blackboard.time_since_seen >= 11.0:
			if current_cover:
				current_cover.release(self)
				current_cover = null
			blackboard.is_alerted = false
			blackboard.primary_engager = null
			_investigate_pos = threat
			_enter_state(State.INVESTIGATE)
			return

	# Non-point-man squadmates re-seek cover if exposed at mid/long range while visible
	if not is_point_man and dist_to_threat > preferred_min_range and current_cover == null and fmod(_state_timer, 1.5) < delta:
		var found := _find_best_cover(false)
		if found:
			_enter_state(State.ENGAGE_COVER)
			return

	# Non-point-man squadmates bound forward to closer cover when out of preferred range
	if not is_point_man and dist_to_threat > preferred_max_range and _state_timer > 4.5 and _reposition_cooldown <= 0.0:
		var closer_cover := _find_best_cover(true, true)
		if closer_cover:
			_reposition_cooldown = 6.0
			_enter_state(State.FLANK)
			return

	# --- 3. NORMAL PEEK & SUPPRESS CYCLE ---
	var cycle := fmod(_state_timer, 3.0)
	var should_peek := cycle > 1.6 or current_cover == null or not current_cover.is_crouch_cover

	if should_peek and not _is_peeking:
		_is_peeking = true
		_set_crouch_visual(false)
		_burst_remaining = 3
		_burst_cooldown = reaction_delay
	elif not should_peek and _is_peeking:
		_is_peeking = false
		_set_crouch_visual(true)

	velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

	if _is_peeking:
		_handle_burst_fire(threat, delta)
		
func _handle_burst_fire(threat: Vector3, delta: float) -> void:
	if _burst_remaining <= 0:
		_burst_cooldown -= delta
		if _burst_cooldown <= 0.0:
			_burst_remaining = 3
			_burst_cooldown = 0.25
		return

	_burst_cooldown -= delta
	if _burst_cooldown <= 0.0:
		_fire_at(threat + Vector3.UP * 0.65)
		_burst_remaining -= 1
		_burst_cooldown = 0.16 if _burst_remaining > 0 else 0.75

# --- STATE 4: FLANK / REPOSITION ---
func _state_flank(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var dist_to_threat := global_position.distance_to(threat)

	# Abort flank if taking too long (> 5.5s) or wedged against a wall after 1.2s
	var is_wedged := _state_timer > 1.2 and Vector2(velocity.x, velocity.z).length() < 0.35
	if _state_timer > 5.5 or is_wedged:
		if current_cover:
			_last_failed_cover = current_cover
			_failed_cover_timer = 8.0
			current_cover.release(self)
			current_cover = null
		_reposition_cooldown = 6.0
		_enter_state(State.PEEK_AND_FIRE)
		return

	if blackboard and blackboard.time_since_seen == 0.0 and current_cover == null and dist_to_threat <= preferred_max_range:
		_enter_state(State.PEEK_AND_FIRE)
		return

	if not current_cover:
		var need_closer := dist_to_threat > preferred_max_range
		current_cover = _find_best_cover(true, need_closer)

		if current_cover:
			current_cover.claim(self)
		elif need_closer or (blackboard and blackboard.time_since_seen > 0.5 and dist_to_threat > 3.5):
			_move_along_nav(threat, sprint_speed if _is_desperate() else walk_speed, delta)
			return
		else:
			_enter_state(State.PEEK_AND_FIRE)
			return

	if global_position.distance_to(current_cover.global_position) < 0.95:
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)
		
func _should_rush() -> bool:
	if not blackboard or health.current_health <= 0.0:
		return false
	if current_state == State.RELOAD_COVER:
		return false
	return global_position.distance_to(blackboard.last_known_pos) <= rush_range or _is_desperate()
		
# --- HELPERS ---
func _enter_state(new_state: State) -> void:
	print(name, " -> STATE: ", State.keys()[new_state], " | cover: ", current_cover.name if current_cover else "NONE")
	var prev_state := current_state
	current_state = new_state
	_state_timer = 0.0
	_is_peeking = false

	# Audio cues on state transition
	if (prev_state == State.PATROL or prev_state == State.INVESTIGATE) and (new_state == State.ENGAGE_COVER or new_state == State.PEEK_AND_FIRE):
		_play_3d(voice_player, sfx_alert, 0.06)
	elif new_state == State.RELOAD_COVER:
		_play_3d(voice_player, sfx_reload, 0.06)

	if new_state == State.FLANK and current_cover:
		current_cover.release(self)
		current_cover = null
	if new_state == State.PEEK_AND_FIRE and current_cover and current_cover.is_crouch_cover:
		_set_crouch_visual(true)
	else:
		_set_crouch_visual(false)
	if new_state == State.INVESTIGATE:
		_investigate_scan_timer = 0.0

func _find_best_cover(prefer_flank: bool, require_closer: bool = false) -> CoverNode:
	var threat := blackboard.last_known_pos if blackboard else global_position
	var current_threat_dist := global_position.distance_to(threat)
	var best_node: CoverNode = null
	var best_score := -INF

	for node: Node in get_tree().get_nodes_in_group("cover_nodes"):
		var cover := node as CoverNode
		if not cover or not cover.is_available() or cover == _last_failed_cover:
			continue
		var dist := global_position.distance_to(cover.global_position)
		if dist > 30.0 or dist < 1.5:
			continue
		if not cover.protects_from(threat):
			continue

		var new_threat_dist := cover.global_position.distance_to(threat)
		if new_threat_dist < preferred_min_range:
			continue
		# Stop forward/backward oscillation: only advance to cover at least 2m closer
		if require_closer and new_threat_dist >= current_threat_dist - 2.0:
			continue

		var score := -dist * 0.5
		if prefer_flank:
			var old_dir := (global_position - threat).normalized()
			var new_dir := (cover.global_position - threat).normalized()
			score += (1.0 - old_dir.dot(new_dir)) * 8.0
			score += (current_threat_dist - new_threat_dist) * 2.0

		if score > best_score:
			best_score = score
			best_node = cover

	return best_node

func _move_along_nav(target_pos: Vector3, speed: float, delta: float) -> void:
	if nav_agent.target_position.distance_squared_to(target_pos) > 0.01:
		nav_agent.target_position = target_pos

	var next_pos := nav_agent.get_next_path_position()

	# Steer directly toward target_pos during the 1-frame deferred NavMesh re-registration
	if nav_agent.is_navigation_finished() or next_pos.distance_squared_to(global_position) < 0.01:
		next_pos = target_pos

	var dir := next_pos - global_position
	dir.y = 0.0
	if dir.length_squared() > 0.001:
		dir = dir.normalized()
		velocity.x = lerpf(velocity.x, dir.x * speed, 8.0 * delta)
		velocity.z = lerpf(velocity.z, dir.z * speed, 8.0 * delta)
		_face_position(global_position + dir, delta)

func _face_position(pos: Vector3, delta: float) -> void:
	var flat_target := Vector3(pos.x, global_position.y, pos.z)
	if global_position.distance_squared_to(flat_target) > 0.01:
		var target_basis := Transform3D().looking_at(flat_target - global_position, Vector3.UP).basis
		global_transform.basis = global_transform.basis.slerp(target_basis, 10.0 * delta)

func _fire_at(target_pos: Vector3) -> void:
	if not bullet_scene:
		return
	var aim_dir := (target_pos - muzzle.global_position).normalized()
	var spread_rad := deg_to_rad(spread_deg)
	aim_dir = aim_dir.rotated(Vector3.RIGHT, randf_range(-spread_rad, spread_rad))
	aim_dir = aim_dir.rotated(Vector3.UP, randf_range(-spread_rad, spread_rad))

	var bullet := bullet_scene.instantiate() as Bullet
	get_tree().current_scene.add_child(bullet)
	bullet.setup(muzzle.global_position, aim_dir * bullet_speed, bullet_damage, 1.0, self)
# Inside _fire_at(), after spawning the bullet:
	_play_3d(weapon_player, sfx_fire, 0.06)
	if _muzzle_light:
		_muzzle_light.visible = true
		_muzzle_light.light_energy = randf_range(3.5, 5.5)
	if _muzzle_quad:
		_muzzle_quad.visible = true
		_muzzle_quad.rotation.z = randf_range(0.0, TAU)
		var s := randf_range(0.85, 1.25)
		_muzzle_quad.scale = Vector3(s, s, s)
	_muzzle_flash_timer = 0.05
	_ammo_in_mag -= 1
	if _ammo_in_mag <= 0 and not _is_desperate():
		if blackboard and blackboard.primary_engager == self:
			blackboard.primary_engager = null
		_enter_state(State.RELOAD_COVER)
		
func _state_reload_cover(delta: float) -> void:
	_state_timer += delta

	# Try to reach cover for up to 1.2s; if already close (< 1.15m) or blocked, crouch & reload in place
	if current_cover and global_position.distance_to(current_cover.global_position) > 1.15 and _state_timer < 1.2:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)
		return

	_set_crouch_visual(true)
	velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

	if _state_timer >= reload_time:
		_ammo_in_mag = mag_size
		_set_crouch_visual(false)
		_reloads_at_current_cover += 1
		var threat := blackboard.last_known_pos if blackboard else global_position
		if current_cover and (_reloads_at_current_cover >= 2 or not current_cover.protects_from(threat)):
			current_cover.release(self)
			current_cover = null
			_reloads_at_current_cover = 0
			_enter_state(State.ENGAGE_COVER)
		else:
			_enter_state(State.PEEK_AND_FIRE)

func _set_crouch_visual(crouched: bool) -> void:
	var crouch_scale := 0.65 if crouched else 1.0
	visual_mesh.scale.y = crouch_scale
	visual_mesh.position.y = 0.69 * crouch_scale
	head_mesh.scale.y = 1.0 / crouch_scale
	$HeadHitbox.position.y = -0.55 if crouched else 0.0

func _on_damaged(_current: float, _maximum: float) -> void:
	_play_3d(voice_player, sfx_hurt, 0.1)
	if blackboard and _player:
		blackboard.primary_engager = self
		blackboard.report_sighting(_player, self)
	if current_state == State.PATROL or current_state == State.ENGAGE_COVER:
		_enter_state(State.PEEK_AND_FIRE)
		
func hear_sound(sound_pos: Vector3) -> void:
	if health.current_health <= 0.0:
		return

	if blackboard:
		blackboard.last_known_pos = sound_pos
		# Only reset time_since_seen if they don't already have direct eyes on you
		if blackboard.time_since_seen > 0.5:
			blackboard.time_since_seen = 0.5

	match current_state:
		State.PATROL:
			_investigate_pos = sound_pos
			_enter_state(State.INVESTIGATE)
		State.INVESTIGATE:
			_investigate_pos = sound_pos
		State.ENGAGE_COVER, State.PEEK_AND_FIRE, State.AMBUSH_HOLD:
			# If the shot came from an angle our current cover doesn't block, reposition!
			if current_cover and not current_cover.protects_from(sound_pos):
				current_cover.release(self)
				current_cover = null
				_reposition_cooldown = 0.0
				_enter_state(State.ENGAGE_COVER)

func _state_investigate(delta: float) -> void:
	_state_timer += delta

	# Only bum-rush if actually alerted in combat, not during a calm sound check
	if blackboard and blackboard.is_alerted and _should_rush():
		var target_pos: Vector3 = blackboard.last_known_pos
		var dist := global_position.distance_to(target_pos)
		_set_crouch_visual(false)

		if dist > 2.5:
			_move_along_nav(target_pos, sprint_speed, delta)
		else:
			_face_position(target_pos, delta)
			velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

		_handle_burst_fire(target_pos, delta)
		return

	if blackboard and blackboard.is_alerted:
		if blackboard.primary_engager == self:
			_enter_state(State.PEEK_AND_FIRE)
		else:
			_enter_state(State.ENGAGE_COVER)
		return

	# Phase 1: Walk to the last known / sound position
	var dist_to_spot := global_position.distance_to(_investigate_pos)
	if dist_to_spot > 1.5 and _state_timer < 10.0:
		_move_along_nav(_investigate_pos, walk_speed * 0.9, delta)
		return

	# Phase 2: Arrived — stop and sweep left/right for 4 full seconds
	_investigate_scan_timer += delta
	velocity.x = lerpf(velocity.x, 0.0, 8.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 8.0 * delta)
	rotate_y(sin(_investigate_scan_timer * 2.2) * 1.4 * delta)

	if _investigate_scan_timer >= 4.0:
		_enter_state(State.PATROL)


func _state_ambush_hold(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else global_position
	_face_position(threat, delta)
	_set_crouch_visual(true)
	velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)
	
	if _should_rush():
		if current_cover:
			current_cover.release(self)
			current_cover = null
		_investigate_pos = blackboard.last_known_pos
		_enter_state(State.INVESTIGATE)
		return

	# 1. Player stepped back into sight -> open fire immediately
	if blackboard and blackboard.time_since_seen < 0.15:
		_set_crouch_visual(false)
		_enter_state(State.PEEK_AND_FIRE)
		return

	# 2. Ambush timed out (6.5s) -> break cover and push/flank toward last known position
	if _state_timer > 6.5:
		_set_crouch_visual(false)
		if current_cover:
			current_cover.release(self)
			current_cover = null

		if blackboard and blackboard.time_since_seen < 18.0:
			# Trail is still warm: flank/wrap around the player's last known position
			_reposition_cooldown = 6.0
			_enter_state(State.FLANK)
		else:
			# Trail went cold: cautiously sweep the last known spot, then return to PATROL
			blackboard.is_alerted = false
			blackboard.primary_engager = null
			_investigate_pos = threat
			_enter_state(State.INVESTIGATE)

func _is_desperate() -> bool:
	return health.max_health > 0.0 and (health.current_health / health.max_health) <= desperation_hp_ratio

func _on_died() -> void:
	if current_cover:
		current_cover.release(self)
	if voice_player and sfx_death:
		var death_pos := voice_player.global_position
		voice_player.reparent(get_tree().current_scene)
		voice_player.global_position = death_pos
		voice_player.finished.connect(voice_player.queue_free)
		_play_3d(voice_player, sfx_death, 0.08)
	if blackboard and blackboard.primary_engager == self:
		blackboard.primary_engager = null
	queue_free()
