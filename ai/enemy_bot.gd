class_name EnemyBot
extends CharacterBody3D

enum State { PATROL, ENGAGE_COVER, PEEK_AND_FIRE, FLANK }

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

@export_group("References")
@export var blackboard: SquadBlackboard
@export var patrol_points: Array[Marker3D] = []

@onready var nav_agent: NavigationAgent3D = $NavigationAgent3D
@onready var health: HealthComponent = $HealthComponent
@onready var muzzle: Marker3D = $MuzzlePoint
@onready var visual_mesh: MeshInstance3D = $VisualMesh

var current_state: State = State.PATROL
var current_cover: CoverNode = null
var _patrol_idx: int = 0
var _state_timer: float = 0.0
var _burst_remaining: int = 0
var _burst_cooldown: float = 0.0
var _is_peeking: bool = false
var _player: Node3D = null

func _ready() -> void:
	health.died.connect(_on_died)
	health.health_changed.connect(_on_damaged)
	_player = get_tree().get_first_node_in_group("player")
	if not blackboard and get_parent() is SquadBlackboard:
		blackboard = get_parent()

func _physics_process(delta: float) -> void:
	if health.current_health <= 0.0:
		return

	if not is_on_floor():
		velocity.y -= 18.0 * delta

	_update_vision()

	match current_state:
		State.PATROL:
			_state_patrol(delta)
		State.ENGAGE_COVER:
			_state_engage_cover(delta)
		State.PEEK_AND_FIRE:
			_state_peek_and_fire(delta)
		State.FLANK:
			_state_flank(delta)
	if Engine.get_physics_frames() % 60 == 0:
			print(name, " | state=", State.keys()[current_state], " | pos=", global_position, " | vel=", velocity, " | floor=", is_on_floor())
	move_and_slide()

# --- VISION & AWARENESS ---
func _update_vision() -> void:
	if not _player:
		return
	var eye_pos := global_position + Vector3.UP * 1.5
	var target_pos := _player.global_position + Vector3.UP * 1.2
	var to_player := target_pos - eye_pos
	var dist := to_player.length()

	if dist > sight_range:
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
			blackboard.report_sighting(_player)
		if current_state == State.PATROL:
			_enter_state(State.ENGAGE_COVER)

# --- STATE 1: PATROL ---
func _state_patrol(delta: float) -> void:
	if blackboard and blackboard.is_alerted:
		_enter_state(State.ENGAGE_COVER)
		return

	if patrol_points.is_empty():
		velocity.x = lerpf(velocity.x, 0.0, 8.0 * delta)
		velocity.z = lerpf(velocity.z, 0.0, 8.0 * delta)
		return

	var dest := patrol_points[_patrol_idx].global_position
	if global_position.distance_to(dest) < 1.2:
		_patrol_idx = (_patrol_idx + 1) % patrol_points.size()
	else:
		_move_along_nav(dest, walk_speed, delta)

# --- STATE 2: ENGAGE COVER ---
func _state_engage_cover(delta: float) -> void:
	if not current_cover or (not current_cover.is_available() and current_cover.occupant != self):
		current_cover = _find_best_cover(false)
		if current_cover:
			current_cover.claim(self)

	if not current_cover:
		print(name, " found NO valid cover! Nodes in group: ", get_tree().get_nodes_in_group("cover_nodes").size())
		_enter_state(State.PEEK_AND_FIRE)
		return

	if global_position.distance_to(current_cover.global_position) < 0.85:
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)

# --- STATE 3: PEEK AND FIRE ---
func _state_peek_and_fire(delta: float) -> void:
	_state_timer += delta
	var threat := blackboard.last_known_pos if blackboard else (_player.global_position if _player else global_position)
	_face_position(threat, delta)
	if current_cover == null and fmod(_state_timer, 1.5) < delta:
		var found := _find_best_cover(false)
		if found:
			_enter_state(State.ENGAGE_COVER)
			return
	# Switch to FLANK if player stays hidden/pinned for > 6.5s
	if blackboard and blackboard.time_since_seen > 6.5:
		_enter_state(State.FLANK)
		return

	# Alternate between ducking in cover (1.6s) and standing/peeking to fire (1.4s)
	var cycle := fmod(_state_timer, 3.0)
	var should_peek := cycle > 1.6 or current_cover == null or not current_cover.is_crouch_cover

	if should_peek and not _is_peeking:
		_is_peeking = true
		_set_crouch_visual(false)
		_burst_remaining = 3
		_burst_cooldown = reaction_delay # Telegraph window before first bullet
	elif not should_peek and _is_peeking:
		_is_peeking = false
		_set_crouch_visual(true)

	velocity.x = lerpf(velocity.x, 0.0, 10.0 * delta)
	velocity.z = lerpf(velocity.z, 0.0, 10.0 * delta)

	if _is_peeking and _burst_remaining > 0:
		_burst_cooldown -= delta
		if _burst_cooldown <= 0.0:
			_fire_at(threat + Vector3.UP * 1.1)
			_burst_remaining -= 1
			_burst_cooldown = 0.16

# --- STATE 4: FLANK / REPOSITION ---
func _state_flank(delta: float) -> void:
	if not current_cover:
		current_cover = _find_best_cover(true)
		if current_cover:
			current_cover.claim(self)
		else:
			_enter_state(State.PEEK_AND_FIRE)
			return

	if global_position.distance_to(current_cover.global_position) < 0.85:
		if blackboard:
			blackboard.time_since_seen = 0.0 # Reset flank timer once repositioned
		_enter_state(State.PEEK_AND_FIRE)
	else:
		_move_along_nav(current_cover.global_position, sprint_speed, delta)

# --- HELPERS ---
func _enter_state(new_state: State) -> void:
	print(name, " -> STATE: ", State.keys()[new_state], " | cover: ", current_cover.name if current_cover else "NONE")
	current_state = new_state
	_state_timer = 0.0
	_is_peeking = false
	if new_state == State.FLANK and current_cover:
		current_cover.release(self)
		current_cover = null
	if new_state == State.PEEK_AND_FIRE and current_cover and current_cover.is_crouch_cover:
		_set_crouch_visual(true)
	else:
		_set_crouch_visual(false)

func _find_best_cover(prefer_flank: bool) -> CoverNode:
	var threat := blackboard.last_known_pos if blackboard else global_position
	var best_node: CoverNode = null
	var best_score := -INF

	for node: Node in get_tree().get_nodes_in_group("cover_nodes"):
		var cover := node as CoverNode
		if not cover or not cover.is_available():
			print(cover.name, " rejected: is_available() failed (off NavMesh or occupied)")
			continue
		var dist := global_position.distance_to(cover.global_position)
		if dist > 30.0 or dist < 1.5:
			print(cover.name, " rejected: distance = ", dist)
			continue
		if not cover.protects_from(threat):
			print(cover.name, " rejected: protects_from() failed (wrong arrow angle or no wall hit)")
			continue

		var score := -dist
		if prefer_flank:
			# Reward cover nodes positioned laterally relative to current spot
			var old_dir := (global_position - threat).normalized()
			var new_dir := (cover.global_position - threat).normalized()
			score += (1.0 - old_dir.dot(new_dir)) * 15.0

		if score > best_score:
			best_score = score
			best_node = cover

	return best_node # <-- Must align with 'var threat' (1 tab), outside the for loop
	

func _move_along_nav(target_pos: Vector3, speed: float, delta: float) -> void:
	if nav_agent.target_position.distance_squared_to(target_pos) > 0.01:
		nav_agent.target_position = target_pos

	var next_pos := nav_agent.get_next_path_position()

	# Fallback if NavigationAgent3D hasn't finished its async path query yet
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

func _set_crouch_visual(crouched: bool) -> void:
	visual_mesh.scale.y = 0.65 if crouched else 1.0
	visual_mesh.position.y = 0.58 if crouched else 0.9

func _on_damaged(_current: float, _maximum: float) -> void:
	if blackboard and _player:
		blackboard.report_sighting(_player)
	if current_state == State.PATROL:
		_enter_state(State.ENGAGE_COVER)

func _on_died() -> void:
	if current_cover:
		current_cover.release(self)
	queue_free()
