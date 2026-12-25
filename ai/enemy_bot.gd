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
@export var jump_velocity: float = 6.6 # Matches your player's 1.0m clearance
@export var max_active_shooters: int = 2 # Only the N closest bots with LOS fire at once

@export_group("Alert & Patrol")
@export var max_squad_wander_radius: float = 12.0
@export var max_chase_distance: float = 35.0      # Hard leash from spawn point
@export var return_home_distance: float = 8.0     # Close enough to resume normal patrol
@export var detection_speed_close: float = 3.0    # Suspicion/sec at close range (~0.33s)
@export var detection_speed_far: float = 0.65     # Suspicion/sec at max sight range (~1.5s)
@export var suspicion_decay_rate: float = 0.45    # How fast suspicion cools down out of sight

@export var first_shot_spread_mult: float = 2.4 # First round of a burst goes wider
var _is_first_burst_shot: bool = true

@export_group("Audio")
@export var sfx_fire: AudioStream
@export var sfx_alert: AudioStream
@export var sfx_reload: AudioStream
@export var sfx_hurt: AudioStream
@export var sfx_death: AudioStream
@export var sfx_footstep: AudioStream
var _footstep_timer: float = 0.0

var _ammo_in_mag: int = 12
var _investigate_pos: Vector3 = Vector3.ZERO

@export var preferred_min_range: float = 7.0
@export var preferred_max_range: float = 16.0

@export_group("References")
@export var blackboard: SquadBlackboard
@export var patrol_points: Array[Marker3D] = []

# rush range
@export var rush_range: float = 8.0 # inside this distance, ignore cover and push straight in

@export_group("Loot Drops")
@export var pickup_scene: PackedScene
@export var loot_table: Array[ItemData] = []
@export var drop_chance: float = 0.65


var _alert_sfx_cooldown: float = 0.0

var _suspicion: float = 0.0
var _sees_player_this_frame: bool = false
var _prev_seen_pos: Vector3 = Vector3.ZERO

@export var separation_radius: float = 2.4
@export var separation_strength: float = 3.5

@onready var nav_agent: NavigationAgent3D = $NavigationAgent3D
@onready var health: HealthComponent = $HealthComponent
@onready var muzzle: Marker3D = $MuzzlePoint
@onready var visual_mesh: MeshInstance3D = $VisualMesh
@onready var head_mesh: MeshInstance3D = $VisualMesh/HeadMesh

@onready var voice_player: AudioStreamPlayer3D = $VoicePlayer
@onready var weapon_player: AudioStreamPlayer3D = $WeaponPlayer
@onready var footstep_player: AudioStreamPlayer3D = $FootstepPlayer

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

var _home_pos: Vector3 = Vector3.ZERO
var _returning_home:bool = false

# blacklist failed/unreachable cover node
var _last_failed_cover: CoverNode = null
var _failed_cover_timer: float = 0.0

# Patrol State Variables
var _wander_target: Vector3 = Vector3.ZERO
var _has_wander_target: bool = false
var _wander_pause_timer: float = 0.0

# investigation scan timer
var _investigate_scan_timer: float = 0.0
var _investigate_phase: int = 0
var _investigate_checks_left: int = 0
var _investigate_anchor: Vector3 = Vector3.ZERO
var _last_known_dir: Vector3 = Vector3.ZERO

var _last_heard_shot_pos: Vector3 = Vector3.ZERO
var _last_heard_shot_time: float = -10.0 # Seconds since engine start

var _nav_ready: bool = false

func _ready() -> void:
	_home_pos = global_position
	call_deferred("_setup_navigation")
	add_to_group("enemies")

	health.died.connect(_on_died)
	health.health_changed.connect(_on_damaged)
	_player = get_tree().get_first_node_in_group("player")
	if not blackboard and get_parent() is SquadBlackboard:
		blackboard = get_parent()
	nav_agent.link_reached.connect(_on_nav_link_reached)

func _setup_navigation() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	_nav_ready = true

func _on_nav_link_reached(_details: Dictionary) -> void:
	if is_on_floor():
		velocity.y = jump_velocity

func _physics_process(delta: float) -> void:
	if not _nav_ready:
		return

	if _alert_sfx_cooldown > 0.0:
		_alert_sfx_cooldown -= delta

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

	_update_vision(delta)

	if _failed_cover_timer > 0.0:
		_failed_cover_timer -= delta
		if _failed_cover_timer <= 0.0:
			_last_failed_cover = null

	# Promote self to primary_engager if the previous point-man died or cleared the slot
	if blackboard and blackboard.is_alerted:
		var pe := blackboard.primary_engager
		var pe_invalid: bool = not is_instance_valid(pe) or pe.health.current_health <= 0.0
		var pe_idle: bool = is_instance_valid(pe) and pe.current_state in [State.PATROL, State.INVESTIGATE]
		if pe_invalid or pe_idle:
			blackboard.primary_engager = self if current_state not in [State.PATROL, State.INVESTIGATE] else null

	# Handle returning to zone after exceeding leash
	if _returning_home:
		# Re-aggro if the player walks right into the bot's face while it's retreating
		if _sees_player_this_frame and _player and global_position.distance_to(_player.global_position) < 8.0:
			_returning_home = false
			if blackboard:
				blackboard.report_sighting(_player, self)
			_enter_state(State.PEEK_AND_FIRE)
			return

		var dist_home := global_position.distance_to(_home_pos)
		if dist_home <= return_home_distance:
			_returning_home = false
			_enter_state(State.PATROL)
		else:
			_move_along_nav(_home_pos, walk_speed, delta)
			move_and_slide()
			_update_footsteps(delta)
			return

	# Trigger leash if combat/investigation dragged the bot too far from its zone
	if current_state != State.PATROL and global_position.distance_to(_home_pos) > max_chase_distance:
		_trigger_leash_return()
		return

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

	var sep := _get_separation_vector()
	if sep.length_squared() > 0.001:
		# Don't shove a bot off its claimed cover spot
		var sep_mult := 0.2 if (current_cover and current_state in [State.PEEK_AND_FIRE, State.RELOAD_COVER, State.AMBUSH_HOLD]) else 1.0
		velocity.x += sep.x * separation_strength * sep_mult
		velocity.z += sep.z * separation_strength * sep_mult

	move_and_slide()
	_update_footsteps(delta)
	
# sound function
func _play_3d(player: AudioStreamPlayer3D, stream: AudioStream, pitch_jitter: float = 0.08) -> void:
	if not player or not stream:
		return
	player.stream = stream
	player.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	player.play()
	
# leash function
func _trigger_leash_return() -> void:
	if current_cover:
		current_cover.release(self)
		current_cover = null
	_is_peeking = false
	_burst_remaining = 0
	_suspicion = 0.0
	_returning_home = true
	if blackboard and blackboard.primary_engager == self:
		blackboard.primary_engager = null
	if blackboard:
		blackboard.is_alerted = false
	_enter_state(State.PATROL)

# --- VISION & AWARENESS ---
func _update_vision(delta: float) -> void:
	_sees_player_this_frame = false
	if not _player:
		return

	var solo := _is_lone_survivor()
	var eye_pos := global_position + Vector3.UP * 1.5
	var torso_pos := _player.global_position + Vector3.UP * 0.65
	var cam := get_viewport().get_camera_3d()
	var head_pos := cam.global_position if cam else (_player.global_position + Vector3.UP * 1.5)

	var to_player := head_pos - eye_pos
	var dist := to_player.length()
	

	var effective_sight_range := sight_range * (1.2 if solo else 1.0)
	if "is_crouching" in _player and _player.is_crouching:
		effective_sight_range *= 0.6

	var can_see_torso := false
	var can_see_head := false

	if dist <= effective_sight_range:
		var effective_fov := 165.0 if solo else fov_deg
		var forward := -global_transform.basis.z
		var in_fov := rad_to_deg(forward.angle_to(to_player.normalized())) <= effective_fov * 0.5
		if in_fov or current_state != State.PATROL:
			var space := get_world_3d().direct_space_state

			var torso_query := PhysicsRayQueryParameters3D.create(eye_pos, torso_pos)
			torso_query.collision_mask = 1 | 2 # World + Player
			torso_query.exclude = [get_rid()]
			var torso_hit := space.intersect_ray(torso_query)
			if torso_hit and torso_hit.collider == _player:
				can_see_torso = true

			var head_query := PhysicsRayQueryParameters3D.create(eye_pos, head_pos)
			head_query.collision_mask = 1 | 2
			head_query.exclude = [get_rid()]
			var head_hit := space.intersect_ray(head_query)
			# Head ray can hit the player OR have an unobstructed path straight to the camera
			if not head_hit or head_hit.collider == _player:
				can_see_head = true

	var is_peeking_only := can_see_head and not can_see_torso
	var can_see := can_see_torso or can_see_head

	# Peeking around a corner shrinks your effective detection range slightly
	if is_peeking_only and dist > effective_sight_range * 0.75:
		can_see = false

	_sees_player_this_frame = can_see

	if can_see:
		# Capture player movement direction (works in both stealth & active combat)
		if "velocity" in _player:
			var flat_vel := Vector3(_player.velocity.x, 0.0, _player.velocity.z)
			if flat_vel.length_squared() > 0.25:
				_last_known_dir = flat_vel.normalized()
		if _prev_seen_pos != Vector3.ZERO:
			var move_delta := _player.global_position - _prev_seen_pos
			move_delta.y = 0.0
			if move_delta.length_squared() > 0.04:
				_last_known_dir = move_delta.normalized()
		_prev_seen_pos = _player.global_position
		if blackboard:
			blackboard.last_known_dir = _last_known_dir

		# If already in active combat, keep blackboard updated immediately
		if current_state != State.PATROL and current_state != State.INVESTIGATE:
			_suspicion = 1.0
			if blackboard:
				blackboard.report_sighting(_player, self)
			return

		# MGSV-style suspicion fill (faster up close, slower when player is crouched)
		var dist_t := clampf(1.0 - (dist / effective_sight_range), 0.0, 1.0)
		var fill_rate := lerpf(detection_speed_far, detection_speed_close, dist_t)
		if "is_crouching" in _player and _player.is_crouching:
			fill_rate *= 0.55
		if is_peeking_only:
			fill_rate *= 0.5 # Half as fast to spot when only your head is peeking out

		_suspicion = minf(1.0, _suspicion + fill_rate * delta)

		# Half-alerted (MGSV "?"): stop and stare/investigate the spot before committing to combat
		if _suspicion >= 0.45 and _suspicion < 1.0 and current_state == State.PATROL:
			_investigate_pos = _player.global_position
			_enter_state(State.INVESTIGATE)
			return

		# Fully spotted (MGSV "!"): play alert, notify squad, and engage with reaction delay
		if _suspicion >= 1.0:
			if blackboard:
				blackboard.report_sighting(_player, self)
			var is_close := dist <= preferred_min_range
			var is_point_man := blackboard != null and blackboard.primary_engager == self
			if is_close or is_point_man:
				_enter_state(State.PEEK_AND_FIRE)
				_burst_cooldown = reaction_delay + 0.2 # Fair MGSV-style beat before first shot
			else:
				_enter_state(State.ENGAGE_COVER)
	else:
		# Cool down suspicion when out of sight
		if current_state == State.PATROL or current_state == State.INVESTIGATE:
			_suspicion = maxf(0.0, _suspicion - suspicion_decay_rate * delta)
			
func _update_footsteps(delta: float) -> void:
	if not is_on_floor():
		return

	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	if horiz_speed < 0.8:
		_footstep_timer = 0.1 # Short lead-in so the first step plays promptly when moving
		return

	_footstep_timer -= delta
	if _footstep_timer <= 0.0:
		# Faster steps & slightly louder volume when sprinting/flanking
		var is_sprinting := horiz_speed > walk_speed * 1.15
		footstep_player.volume_db = 0.0 if is_sprinting else -6.0
		_play_3d(footstep_player, sfx_footstep, 0.12)
		_footstep_timer = 0.30 if is_sprinting else 0.48

func _pick_next_investigate_spot() -> Vector3:
	var nav_map := nav_agent.get_navigation_map()
	var best_spot := Vector3.ZERO
	var best_score := -INF

	# Prefer actual CoverNodes where a player would realistically duck/hide
	for node in get_tree().get_nodes_in_group("cover_nodes"):
		var cover := node as CoverNode
		if not cover:
			continue
		var dist_from_anchor := _investigate_anchor.distance_to(cover.global_position)
		if dist_from_anchor < 3.0 or dist_from_anchor > 13.0:
			continue
		# Don't re-check the exact spot we're already standing on
		if global_position.distance_to(cover.global_position) < 2.5:
			continue

		var dir := (cover.global_position - _investigate_anchor).normalized()
		var score := randf_range(0.0, 2.0) - dist_from_anchor * 0.15
		if _last_known_dir.length_squared() > 0.1:
			score += dir.dot(_last_known_dir) * 4.0

		if score > best_score:
			best_score = score
			best_spot = cover.global_position

	if best_score > -INF:
		return NavigationServer3D.map_get_closest_point(nav_map, best_spot)

	# Fallback: step outward along the NavMesh in the player's last known direction
	var step_dir := _last_known_dir if _last_known_dir.length_squared() > 0.1 else Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	var raw_target := _investigate_anchor + step_dir * randf_range(5.0, 9.0)
	return NavigationServer3D.map_get_closest_point(nav_map, raw_target)
# --- STATE 1: PATROL ---
func _state_patrol(delta: float) -> void:
	if blackboard and blackboard.is_alerted:
		# Snap facing toward the last known shooter position
		if blackboard.last_known_pos != Vector3.ZERO:
			var look_target := blackboard.last_known_pos
			look_target.y = global_position.y
			look_at(look_target, Vector3.UP)

		if blackboard.primary_engager == self:
			_enter_state(State.PEEK_AND_FIRE)
		else:
			# Close enough to hear a teammate drop? Turn and fight immediately
			if blackboard.last_known_pos.distance_to(global_position) <= 18.0:
				_enter_state(State.PEEK_AND_FIRE)
			else:
				_enter_state(State.ENGAGE_COVER)
		return

	if _wander_pause_timer > 0.0:
		_wander_pause_timer -= delta
		velocity.x = lerpf(velocity.x, 0.0, 8.0 * delta)
		velocity.z = lerpf(velocity.z, 0.0, 8.0 * delta)
		rotate_y(sin(_state_timer * 1.5) * 0.6 * delta)
		_state_timer += delta
		return

	if not _has_wander_target or global_position.distance_to(_wander_target) < 1.2:
		_pick_new_wander_point()
		if _has_wander_target:
			_wander_pause_timer = randf_range(0.8, 1.8)
		return

	_move_along_nav(_wander_target, walk_speed * 0.75, delta)

func _pick_new_wander_point() -> void:
	var nav_map := nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(nav_map) == 0:
		return

	var anchor := _home_pos

	for i in range(12):
		var offset := Vector3(
			randf_range(-max_squad_wander_radius, max_squad_wander_radius),
			0.0,
			randf_range(-max_squad_wander_radius, max_squad_wander_radius)
		)
		var candidate := NavigationServer3D.map_get_closest_point(nav_map, anchor + offset)
		if candidate == Vector3.ZERO:
			return # No valid navmesh under this zone yet

		var dist_self := global_position.distance_to(candidate)
		var dist_anchor := anchor.distance_to(candidate)

		if dist_self < 2.5 or dist_anchor > max_squad_wander_radius:
			continue

		var too_close := false
		for node in get_tree().get_nodes_in_group("enemies"):
			var other := node as EnemyBot
			if not other or other == self or other.health.current_health <= 0.0:
				continue
			if candidate.distance_to(other.global_position) < 2.8 or (other._has_wander_target and candidate.distance_to(other._wander_target) < 2.8):
				too_close = true
				break

		if not too_close:
			_wander_target = candidate
			_has_wander_target = true
			return

	var fallback := NavigationServer3D.map_get_closest_point(nav_map, anchor + Vector3(randf_range(-3.0, 3.0), 0.0, randf_range(-3.0, 3.0)))
	if fallback != Vector3.ZERO:
		_wander_target = fallback
		_has_wander_target = true
	
func _get_separation_vector() -> Vector3:
	var push := Vector3.ZERO
	for node in get_tree().get_nodes_in_group("enemies"):
		var other := node as EnemyBot
		if not other or other == self or other.health.current_health <= 0.0:
			continue
		var diff := global_position - other.global_position
		diff.y = 0.0
		var dist := diff.length()
		if dist > 0.001 and dist < separation_radius:
			# Stronger push the closer they get
			var weight := (separation_radius - dist) / separation_radius
			push += diff.normalized() * weight
	return push

# --- STATE 2: ENGAGE COVER ---
func _is_exposed_to_player() -> bool:
	if not _player:
		return false
	var cam := get_viewport().get_camera_3d()
	var player_eye := cam.global_position if cam else (_player.global_position + Vector3.UP * 1.45)
	var bot_chest := global_position + Vector3.UP * 1.0

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(player_eye, bot_chest)
	query.collision_mask = 1 # World geometry only
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)

	# Empty hit means nothing is blocking the player's view of the bot's chest
	return hit.is_empty()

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
		_enter_state(State.INVESTIGATE)
		return

	# Support bots out of sight pivot straight into flanking instead of camping initial cover
	if not is_point_man and blackboard and blackboard.time_since_seen > 0.5 and _reposition_cooldown <= 0.0:
		_reposition_cooldown = 5.0
		_enter_state(State.FLANK)
		return

	# Drop current cover FIRST if the player moved and compromised it
	if current_cover and not _is_cover_physically_safe(current_cover, threat):
		current_cover.release(self)
		current_cover = null

	if not current_cover or (not current_cover.is_available() and current_cover.occupant != self):
		current_cover = _find_best_cover(false)
		if current_cover:
			current_cover.claim(self)

	if not current_cover:
		_enter_state(State.PEEK_AND_FIRE)
		return

	var flat_pos := Vector2(global_position.x, global_position.z)
	var flat_cover := Vector2(current_cover.global_position.x, current_cover.global_position.z)
	if flat_pos.distance_to(flat_cover) < 0.45:
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)

func _is_cover_physically_safe(cover: CoverNode, threat_pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var threat_eye := threat_pos + Vector3.UP * 1.45
	var cover_body := cover.global_position + Vector3.UP * 0.9 # Crouched bot torso height

	var query := PhysicsRayQueryParameters3D.create(threat_eye, cover_body)
	query.collision_mask = 1 # World geometry only (walls, pillars, crates)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)

	# Safe only if a wall/obstacle actually intercepts the ray before reaching the cover point
	return not hit.is_empty()
	
func _find_safe_cover_from(threat_pos: Vector3, exclude_cover: CoverNode = null) -> CoverNode:
	var best_cover: CoverNode = null
	var best_score: float = INF

	for node: Node in get_tree().get_nodes_in_group("cover_nodes"):
		var cover := node as CoverNode
		if not cover or cover == exclude_cover or cover == _last_failed_cover:
			continue
		if not cover.is_available():
			continue

		if not cover.protects_from(threat_pos):
			continue
		if not _is_cover_physically_safe(cover, threat_pos):
			continue

		var dist_to_me := global_position.distance_to(cover.global_position)
		var dist_to_threat := threat_pos.distance_to(cover.global_position)
		var score := dist_to_me - minf(dist_to_threat, 14.0) * 0.4
		if score < best_score:
			best_score = score
			best_cover = cover

	return best_cover

func _has_line_of_sight(from_pos: Vector3, to_pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos)
	query.collision_mask = 1 # World/walls layer only
	query.exclude = [self]
	var hit := space.intersect_ray(query)
	return hit.is_empty() # True if nothing blocked the ray

	
func _get_squad_center() -> Vector3:
	if not blackboard:
		return global_position
	var sum := Vector3.ZERO
	var count := 0
	for node in get_tree().get_nodes_in_group("enemies"):
		var bot := node as EnemyBot
		if bot and bot.blackboard == blackboard and bot.health.current_health > 0.0:
			sum += bot.global_position
			count += 1
	return (sum / count) if count > 0 else global_position
	
# --- STATE 3: PEEK AND FIRE ---
func _state_peek_and_fire(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var dist_to_threat := global_position.distance_to(threat)
	var is_point_man := blackboard != null and blackboard.primary_engager == self

	if _should_rush() and _sees_player_this_frame:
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
		
	# --- 0. PRIORITY: Getting shot from a blind angle (cannot see player) ---
	if not _sees_player_this_frame and _is_exposed_to_player() and _reposition_cooldown <= 0.0:
		if current_cover:
			_last_failed_cover = current_cover
			_failed_cover_timer = 6.0
			current_cover.release(self)
			current_cover = null
		_is_peeking = false
		_burst_remaining = 0
		_set_crouch_visual(false)
		_reposition_cooldown = 2.0

		var safe_cover := _find_safe_cover_from(threat, _last_failed_cover)
		if safe_cover:
			current_cover = safe_cover
			current_cover.claim(self)
			_enter_state(State.ENGAGE_COVER)
		else:
			_enter_state(State.FLANK)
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

	# Drop firing and immediately relocate if exposed while trying to hold cover
	var cover_compromised := current_cover != null and not _is_cover_physically_safe(current_cover, threat)
	var exposed_in_cover := current_cover != null and _is_exposed_to_player() and not _sees_player_this_frame

	if (cover_compromised or exposed_in_cover) and _reposition_cooldown <= 0.0:
		_last_failed_cover = current_cover
		_failed_cover_timer = 6.0
		current_cover.release(self)
		current_cover = null
		_is_peeking = false
		_burst_remaining = 0
		_reposition_cooldown = 2.0
		_enter_state(State.ENGAGE_COVER)
		return

	# --- 2. OUT-OF-SIGHT ROLE SPLIT ---
	if blackboard and blackboard.time_since_seen > 0.35:
		if is_point_man and not _is_lone_survivor():
			# Squad point-man holds cover if they have it, or grabs cover
			if current_cover == null:
				var cover := _find_best_cover(false)
				if cover:
					_enter_state(State.ENGAGE_COVER)
					return
			# Even the point-man repositions if the player stays hidden > 2.0s
			elif blackboard.time_since_seen > 2.0 and _reposition_cooldown <= 0.0:
				_reposition_cooldown = 4.5
				_enter_state(State.FLANK)
				return
		else:
			# Support bots AND lone survivor immediately flank when out of sight
			if _reposition_cooldown <= 0.0:
				_reposition_cooldown = 3.5 if _is_lone_survivor() else 4.5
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

	# If standing in the open and clearly visible, prioritize finding real cover over trading shots
	if current_cover == null and _is_exposed_to_player() and _reposition_cooldown <= 0.0:
		var safe_cover := _find_best_cover(false)
		if safe_cover:
			_reposition_cooldown = 2.0
			_burst_remaining = 0
			_enter_state(State.ENGAGE_COVER)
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

	# Keep bot anchored tightly onto its CoverNode instead of drifting off
	if current_cover:
		var to_cover := current_cover.global_position - global_position
		to_cover.y = 0.0
		if to_cover.length() > 0.15:
			velocity.x = lerpf(velocity.x, to_cover.x * 4.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, to_cover.z * 4.0, 10.0 * delta)
		else:
			velocity.x = lerpf(velocity.x, 0.0, 12.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 12.0 * delta)
	else:
		velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
		velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

	if _is_peeking:
		_handle_burst_fire(threat, delta)
		
func _is_allowed_to_shoot() -> bool:
	if not _player or not _sees_player_this_frame:
		return false
	# Always let a desperate bot (<35% HP) or point-blank rusher shoot
	if _is_desperate():
		return true

	var my_dist_sq := global_position.distance_squared_to(_player.global_position)
	var closer_shooters := 0

	for node: Node in get_tree().get_nodes_in_group("enemies"):
		var other := node as EnemyBot
		if not other or other == self or other.health.current_health <= 0.0:
			continue
		if not other._sees_player_this_frame:
			continue
		if other.current_state != State.PEEK_AND_FIRE:
			continue
		if other.global_position.distance_squared_to(_player.global_position) < my_dist_sq:
			closer_shooters += 1
			if closer_shooters >= max_active_shooters:
				return false

	return true
		
func _handle_burst_fire(threat: Vector3, delta: float) -> void:
	if not _sees_player_this_frame:
		return

	# Hold fire if enough closer squadmates already have a firing lane
	if not _is_allowed_to_shoot():
		_burst_remaining = 0
		_burst_cooldown = maxf(_burst_cooldown, reaction_delay * 0.6)
		return

	var offscreen_mult := 1.0 if _is_in_player_view() else 2.2

	if _burst_remaining <= 0:
		_burst_cooldown -= delta
		if _burst_cooldown <= 0.0:
			_burst_remaining = 3 if _is_in_player_view() else 1
			_is_first_burst_shot = true
			_burst_cooldown = reaction_delay * offscreen_mult
		return

	_burst_cooldown -= delta
	if _burst_cooldown <= 0.0:
		_fire_at(threat + Vector3.UP * 0.65, _is_first_burst_shot)
		_is_first_burst_shot = false
		_burst_remaining -= 1
		_burst_cooldown = (0.16 if _burst_remaining > 0 else 0.75) * offscreen_mult


# --- STATE 4: FLANK / REPOSITION ---
func _state_flank(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var dist_to_threat := global_position.distance_to(threat)

	var exit_dir := _last_known_dir
	if exit_dir.length_squared() < 0.01 and blackboard and "last_known_dir" in blackboard:
		exit_dir = blackboard.last_known_dir

	var intercept_pos := threat + (exit_dir * 4.5 if exit_dir.length_squared() > 0.01 else Vector3.ZERO)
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

	# Drop current cover FIRST if the player moved and compromised it
	if current_cover and not _is_cover_physically_safe(current_cover, threat):
		current_cover.release(self)
		current_cover = null

	if not current_cover:
		var need_closer := dist_to_threat > preferred_max_range
		current_cover = _find_best_cover(true, need_closer)

		if current_cover:
			current_cover.claim(self)
		elif need_closer or (blackboard and blackboard.time_since_seen > 0.5 and dist_to_threat > 3.5):
			_move_along_nav(intercept_pos, sprint_speed if _is_desperate() else sprint_speed * 0.85, delta)
			return
		else:
			if not _sees_player_this_frame and dist_to_threat > 3.0:
				_move_along_nav(intercept_pos, sprint_speed * 0.85, delta)
				return
			_enter_state(State.PEEK_AND_FIRE)
			return

	var flat_pos := Vector2(global_position.x, global_position.z)
	var flat_cover := Vector2(current_cover.global_position.x, current_cover.global_position.z)
	if flat_pos.distance_to(flat_cover) < 0.45:
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)

func _heard_recent_shot(max_age: float = 2.5) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	return (now - _last_heard_shot_time) <= max_age

func _should_rush() -> bool:
	if not blackboard or health.current_health <= 0.0:
		return false
	if current_state == State.RELOAD_COVER:
		return false
	if _is_lone_survivor():
		var dist := global_position.distance_to(_last_heard_shot_pos if _heard_recent_shot() else blackboard.last_known_pos)
		return _is_desperate() or (_heard_recent_shot(2.0) and dist <= rush_range)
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
		if _alert_sfx_cooldown <= 0.0:
			_play_3d(voice_player, sfx_alert, 0.06)
			_alert_sfx_cooldown = 4.0
	elif new_state == State.RELOAD_COVER:
		_play_3d(voice_player, sfx_reload, 0.06)

	if new_state == State.PATROL:
		_wander_pause_timer = 0.0
		_has_wander_target = false
		_suspicion = 0.0
		
	if new_state == State.FLANK and current_cover:
		current_cover.release(self)
		current_cover = null
	if new_state == State.PEEK_AND_FIRE and current_cover and current_cover.is_crouch_cover:
		_set_crouch_visual(true)
	else:
		_set_crouch_visual(false)
	if new_state == State.INVESTIGATE:
		_investigate_scan_timer = 0.0
		_investigate_phase = 0
		_investigate_anchor = _investigate_pos
		_investigate_checks_left = 2 if _is_lone_survivor() else 1

func _find_best_cover(prefer_flank: bool, require_closer: bool = false) -> CoverNode:
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	var current_threat_dist := global_position.distance_to(threat)
	var best_node: CoverNode = null
	var best_score := -INF

	for node: Node in get_tree().get_nodes_in_group("cover_nodes"):
		var cover := node as CoverNode
		if not cover or not cover.is_available() or cover == _last_failed_cover:
			continue
		
		if cover.global_position.distance_to(_home_pos) > max_chase_distance:
			continue


		var dist := global_position.distance_to(cover.global_position)
		if dist > 30.0 or dist < 1.5:
			continue

		# 1. Must face away from threat AND physically block a ray from the player's eye height
		if not cover.protects_from(threat):
			continue
		if not _is_cover_physically_safe(cover, threat):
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
	
func _get_alive_squad_count() -> int:
	if not blackboard:
		return 1
	var count := 0
	for node in get_tree().get_nodes_in_group("enemies"):
		var bot := node as EnemyBot
		if bot and bot.blackboard == blackboard and bot.health.current_health > 0.0:
			count += 1
	return count

func _is_lone_survivor() -> bool:
	return _get_alive_squad_count() <= 1

func _move_along_nav(target_pos: Vector3, speed: float, delta: float) -> void:
	if target_pos == Vector3.ZERO:
		return
	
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

func _fire_at(target_pos: Vector3, is_first_shot: bool = false) -> void:
	if not bullet_scene:
		return
	var aim_dir := (target_pos - muzzle.global_position).normalized()
	var effective_spread := spread_deg * (1.0 if _is_in_player_view() else 2.4)
	if is_first_shot:
		effective_spread *= first_shot_spread_mult
	var spread_rad := deg_to_rad(effective_spread)
	aim_dir = aim_dir.rotated(Vector3.RIGHT, randf_range(-spread_rad, spread_rad))
	aim_dir = aim_dir.rotated(Vector3.UP, randf_range(-spread_rad, spread_rad))

	var bullet := bullet_scene.instantiate() as Bullet
	get_tree().current_scene.add_child(bullet)
	bullet.setup(muzzle.global_position, aim_dir * bullet_speed, bullet_damage, 1.0, self)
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
	if _ammo_in_mag <= 0:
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

	if not _player:
		_player = get_tree().get_first_node_in_group("player") as Node3D

	if _player:
		if blackboard:
			blackboard.is_alerted = true
			blackboard.last_known_pos = _player.global_position
			blackboard.primary_engager = self
			blackboard.report_sighting(_player, self)

		# Alert nearby squadmates immediately
		for ally: Node in get_tree().get_nodes_in_group("enemies"):
			if ally != self and ally.has_method("hear_sound"):
				if ally.global_position.distance_to(global_position) <= 25.0:
					ally.hear_sound(_player.global_position, true)

		# Got shot while in cover, peeking, or from a blind angle? Bail to safer cover
		var blind_shot := not _sees_player_this_frame
		if (blind_shot or _reposition_cooldown <= 0.0) and current_state in [State.ENGAGE_COVER, State.PEEK_AND_FIRE, State.AMBUSH_HOLD]:
			var new_cover := _find_safe_cover_from(_player.global_position, current_cover)
			if new_cover:
				if current_cover:
					_last_failed_cover = current_cover
					_failed_cover_timer = 6.0
					current_cover.release(self)
				current_cover = new_cover
				current_cover.claim(self)
				_is_peeking = false
				_burst_remaining = 0
				_reposition_cooldown = 2.5 # Prevents jittering on rapid hits
				_enter_state(State.ENGAGE_COVER)
				return
			elif blind_shot:
				# No safe cover nearby while getting shot blind -> drop cover & flank
				if current_cover:
					_last_failed_cover = current_cover
					_failed_cover_timer = 6.0
					current_cover.release(self)
					current_cover = null
				_is_peeking = false
				_burst_remaining = 0
				_reposition_cooldown = 2.5
				_enter_state(State.FLANK)
				return

	# Fallback if no better cover is available
	if current_state in [State.PATROL, State.ENGAGE_COVER, State.INVESTIGATE, State.AMBUSH_HOLD]:
		_enter_state(State.PEEK_AND_FIRE)
		
func hear_sound(sound_pos: Vector3, is_gunshot: bool = true) -> void:
	if health.current_health <= 0.0:
		return
	if _returning_home or sound_pos.distance_to(_home_pos) > max_chase_distance:
		return
		
	var dist := global_position.distance_to(sound_pos)

	# --- SOFT SOUND: Player Footsteps ---
	if not is_gunshot:
		match current_state:
			State.PATROL:
				# Nudge suspicion up and go check the noise
				_suspicion = maxf(_suspicion, 0.5)
				_investigate_pos = sound_pos
				_enter_state(State.INVESTIGATE)
			State.INVESTIGATE:
				# Update target to where the footsteps are coming from right now
				_investigate_pos = sound_pos
				_investigate_anchor = sound_pos
				_investigate_phase = 0
				_state_timer = 0.0
			State.ENGAGE_COVER, State.PEEK_AND_FIRE, State.AMBUSH_HOLD:
				# If the player is walking/sprinting close behind or around cover, turn & react
				if dist <= 12.0:
					if blackboard:
						blackboard.last_known_pos = sound_pos
					if current_cover and not current_cover.protects_from(sound_pos):
						current_cover.release(self)
						current_cover = null
						if blackboard and blackboard.primary_engager == self:
							blackboard.primary_engager = null
						_reposition_cooldown = 0.0
						_investigate_pos = sound_pos
						_enter_state(State.FLANK)
		return

	# --- LOUD SOUND: Gunshots ---
	# Capture old position BEFORE overwriting blackboard.last_known_pos
	var prev_known := blackboard.last_known_pos if blackboard else _investigate_pos
	var player_moved := prev_known.distance_to(sound_pos) > 3.5

	_last_heard_shot_pos = sound_pos
	_last_heard_shot_time = Time.get_ticks_msec() / 1000.0

	if blackboard:
		blackboard.is_alerted = true
		blackboard.last_known_pos = sound_pos
		if blackboard.time_since_seen > 0.5:
			blackboard.time_since_seen = 0.5

	# Always snap facing toward gunfire if currently unaware or holding cover
	if current_state in [State.PATROL, State.INVESTIGATE]:
		var look_target := sound_pos
		look_target.y = global_position.y
		look_at(look_target, Vector3.UP)
		_suspicion = 1.0

	# If the player fired from a notably new spot while in combat, break stale cover & flank
	if player_moved and current_state in [State.ENGAGE_COVER, State.PEEK_AND_FIRE, State.AMBUSH_HOLD]:
		if current_cover:
			current_cover.release(self)
			current_cover = null
		if blackboard and blackboard.primary_engager == self:
			blackboard.primary_engager = null
		_reposition_cooldown = 0.0
		_investigate_pos = sound_pos
		_enter_state(State.FLANK)
		return

	var solo := _is_lone_survivor()

	# Lone survivor treats gunfire as tactical intel instead of just wandering over
	if solo:
		_suspicion = 1.0
		if current_cover and not current_cover.protects_from(sound_pos):
			current_cover.release(self)
			current_cover = null

		# Close-range shot while out of sight -> punish/push the angle
		if dist <= 11.0 and _reposition_cooldown <= 0.0:
			_reposition_cooldown = 4.0
			_investigate_pos = sound_pos
			_enter_state(State.FLANK)
			return

		# Mid/far shot -> wrap to a new cover angle relative to the firing position
		if current_state in [State.PATROL, State.INVESTIGATE, State.AMBUSH_HOLD]:
			_investigate_pos = sound_pos
			_reposition_cooldown = 3.5
			_enter_state(State.FLANK)
			return

	match current_state:
		State.PATROL, State.INVESTIGATE:
			_investigate_pos = sound_pos
			if dist <= 18.0:
				_enter_state(State.PEEK_AND_FIRE)
			else:
				_enter_state(State.ENGAGE_COVER)
		State.ENGAGE_COVER, State.PEEK_AND_FIRE, State.AMBUSH_HOLD:
			if current_cover and not current_cover.protects_from(sound_pos):
				current_cover.release(self)
				current_cover = null
				if blackboard and blackboard.primary_engager == self:
					blackboard.primary_engager = null
				_reposition_cooldown = 0.0
				_enter_state(State.ENGAGE_COVER)

func _state_investigate(delta: float) -> void:
	_state_timer += delta

	# Only re-enter combat if we actually have direct eyes on the player AND full suspicion
	if _sees_player_this_frame and _suspicion >= 1.0:
		if (blackboard and blackboard.primary_engager == self) or _should_rush():
			_enter_state(State.PEEK_AND_FIRE)
		else:
			_enter_state(State.ENGAGE_COVER)
		return

	var solo := _is_lone_survivor()

	# Phase 0: Walk to the current investigation point
	if _investigate_phase == 0:
		var dist_to_spot := global_position.distance_to(_investigate_pos)
		if dist_to_spot > 1.5 and _state_timer < 8.0:
			var move_spd := sprint_speed * 0.78 if (blackboard and blackboard.is_alerted) else walk_speed * (1.05 if solo else 0.9)
			_move_along_nav(_investigate_pos, move_spd, delta)
			return
		_investigate_phase = 1
		_investigate_scan_timer = 0.0
		_state_timer = 0.0
		return

	# Phase 1: Arrived — pause and sweep left/right
	var scan_duration := 3.0 if solo else 2.0
	var sweep_speed := 2.6 if solo else 2.2
	var sweep_arc := 1.9 if solo else 1.4

	_investigate_scan_timer += delta
	velocity.x = lerpf(velocity.x, 0.0, 8.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 8.0 * delta)
	rotate_y(sin(_investigate_scan_timer * sweep_speed) * sweep_arc * delta)

	if _investigate_scan_timer >= scan_duration:
		# If checks remain, expand search to a nearby CoverNode / forward lane
		if _investigate_checks_left > 0:
			_investigate_checks_left -= 1
			_investigate_pos = _pick_next_investigate_spot()
			_investigate_phase = 0
			_investigate_scan_timer = 0.0
			_state_timer = 0.0
			# Clear last_known_dir after first use so the 2nd check fans out naturally
			_last_known_dir = Vector3.ZERO
			return

		# All spots cleared — stand down to PATROL
		if blackboard:
			blackboard.is_alerted = false
			blackboard.primary_engager = null
		_enter_state(State.PATROL)


func _state_ambush_hold(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else global_position

	var exit_dir := _last_known_dir
	if exit_dir.length_squared() < 0.01 and blackboard and "last_known_dir" in blackboard:
		exit_dir = blackboard.last_known_dir
	var watch_pos := threat + (exit_dir * 3.0 if exit_dir.length_squared() > 0.01 else Vector3.ZERO)

	_face_position(watch_pos, delta)
	_set_crouch_visual(true)

	# Keep bot anchored tightly onto its CoverNode instead of drifting off
	if current_cover:
		var to_cover := current_cover.global_position - global_position
		to_cover.y = 0.0
		if to_cover.length() > 0.15:
			velocity.x = lerpf(velocity.x, to_cover.x * 4.0, 10.0 * delta)
			velocity.z = lerpf(velocity.z, to_cover.z * 4.0, 10.0 * delta)
		else:
			velocity.x = lerpf(velocity.x, 0.0, 12.0 * delta)
			velocity.z = lerpf(velocity.z, 0.0, 12.0 * delta)
	else:
		velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
		velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

	if _should_rush():
		if current_cover:
			current_cover.release(self)
			current_cover = null
		if blackboard and blackboard.primary_engager == self:
			blackboard.primary_engager = null
		_investigate_pos = watch_pos
		_enter_state(State.INVESTIGATE)
		return

	# Bail out immediately if our ambush cover is compromised or the player can clearly see us
	if current_cover and (not _is_cover_physically_safe(current_cover, threat) or _is_exposed_to_player()):
		_last_failed_cover = current_cover
		_failed_cover_timer = 6.0
		current_cover.release(self)
		current_cover = null
		_set_crouch_visual(false)
		_reposition_cooldown = 2.0
		_enter_state(State.ENGAGE_COVER)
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

		if blackboard and blackboard.primary_engager == self:
			blackboard.primary_engager = null

		if blackboard and blackboard.time_since_seen < 18.0:
			# Trail is still warm: flank/wrap around the player's last known position
			_reposition_cooldown = 6.0
			_enter_state(State.FLANK)
		else:
			# Trail went cold: cautiously sweep along the exit direction, then return to PATROL
			if blackboard:
				blackboard.is_alerted = false
			_investigate_pos = watch_pos
			_enter_state(State.INVESTIGATE)

func _is_desperate() -> bool:
	return health.max_health > 0.0 and (health.current_health / health.max_health) <= desperation_hp_ratio

func _get_player_camera_dot() -> float:
	if not _player:
		return 1.0
	var cam := get_viewport().get_camera_3d()
	if not cam:
		return 1.0
	var to_bot := (global_position - cam.global_position).normalized()
	var cam_forward := -cam.global_transform.basis.z
	return cam_forward.dot(to_bot)

func _is_in_player_view() -> bool:
	return _get_player_camera_dot() > 0.45 # Roughly inside ~63° half-cone

func _drop_loot() -> void:
	if not pickup_scene or loot_table.is_empty():
		return
	if randf() > drop_chance:
		return

	var chosen: ItemData = loot_table.pick_random()
	if not chosen:
		return

	# Extra gate so medkits don't flood your inventory
	if chosen.type == ItemData.Type.CONSUMABLE and randf() > 0.25:
		return

	var drop := pickup_scene.instantiate() as WorldPickup
	if not drop:
		return

	drop.item = chosen
	drop.quantity = randi_range(3, 8) if chosen.type == ItemData.Type.AMMO else 1
	get_tree().current_scene.add_child(drop)
	drop.global_position = global_position + Vector3.UP * 0.12
func _on_died() -> void:
	if current_cover:
		current_cover.release(self)

	if not _player:
		_player = get_tree().get_first_node_in_group("player") as Node3D

	if _player:
		if blackboard:
			blackboard.report_sighting(_player, self)
		# Directly alert nearby squadmates so they turn toward the shooter
		for ally: Node in get_tree().get_nodes_in_group("enemies"):
			if ally != self and ally.has_method("hear_sound"):
				if ally.global_position.distance_to(global_position) <= 25.0:
					ally.hear_sound(_player.global_position, true)

	if voice_player and sfx_death:
		var death_pos := voice_player.global_position
		voice_player.reparent(get_tree().current_scene)
		voice_player.global_position = death_pos
		voice_player.finished.connect(voice_player.queue_free)
		_play_3d(voice_player, sfx_death, 0.08)

	if blackboard and blackboard.primary_engager == self:
		blackboard.primary_engager = null
	
	# calling loot drop on death
	_drop_loot()

	queue_free()
