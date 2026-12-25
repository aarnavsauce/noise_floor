class_name EnemySpawner
extends Node3D

@export_group("Budget & Roster")
@export var total_budget: int = 5
@export var enemy_pool: Array[EnemySpawnData] = []
@export var squad_blackboard: SquadBlackboard # Leave empty to auto-create one for this squad
@export var spawn_radius: float = 4.0         # Spread spawned bots around the spawner

@export_group("Visibility & Distance Rules")
@export var min_spawn_distance: float = 25.0  # Won't spawn if player is closer than this
@export var max_spawn_distance: float = 120.0 # Optional: wait until player is in the area
@export var view_dot_threshold: float = 0.5   # > 0.5 means roughly inside the player's forward cone
@export var require_no_los: bool = true       # Even if out of cone, check wall obstruction
@export var check_interval: float = 0.5       # How often to check spawn conditions (seconds)

@export_group("Respawn & Save Sync")
@export var respawn_when_cleared: bool = true
@export var spawner_id: String = ""           # Leave blank to auto-use node name
@export var respawn_cooldown_sec: float = 300.0 # 5 minutes (shared with LootChest)

var _has_spawned: bool = false
var _spawned_bots: Array[EnemyBot] = []
var _check_timer: float = 0.0
var _player: Node3D = null

func _get_key() -> String:
	return "spawner_" + (spawner_id if spawner_id != "" else name)

func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player") as Node3D

	if not squad_blackboard:
		squad_blackboard = SquadBlackboard.new()
		squad_blackboard.name = name + "_Blackboard"
		add_child(squad_blackboard)

func _process(delta: float) -> void:
	if not _player:
		_player = get_tree().get_first_node_in_group("player") as Node3D
		return

	if _has_spawned:
		if respawn_when_cleared:
			_handle_respawn(delta)
		return

	_check_timer -= delta
	if _check_timer > 0.0:
		return
	_check_timer = check_interval

	if _can_spawn_now():
		_spawn_squad()

func _can_spawn_now() -> bool:
	if enemy_pool.is_empty() or total_budget <= 0:
		return false

	# Respect persistent world cooldown across reloads/saves
	if SaveManager.is_on_cooldown(_get_key()):
		return false

	var dist := global_position.distance_to(_player.global_position)
	if dist < min_spawn_distance or dist > max_spawn_distance:
		return false

	# Check if spawner is inside the player's camera view
	var cam := get_viewport().get_camera_3d()
	if cam:
		var to_spawner := (global_position - cam.global_position).normalized()
		var cam_forward := -cam.global_transform.basis.z
		var in_view_cone := cam_forward.dot(to_spawner) > view_dot_threshold

		if in_view_cone:
			if not require_no_los:
				return false
			var space := get_world_3d().direct_space_state
			var ray_from := cam.global_position
			var ray_to := global_position + Vector3.UP * 1.2
			var query := PhysicsRayQueryParameters3D.create(ray_from, ray_to)
			query.collision_mask = 1 # World geometry layer
			var hit := space.intersect_ray(query)
			if hit.is_empty():
				return false # Player has clear line of sight to the spawn point

	return true

func _spawn_squad() -> void:
	_has_spawned = true
	_spawned_bots.clear()

	var remaining_budget := total_budget
	var nav_map := get_world_3d().navigation_map

	while remaining_budget > 0:
		var affordable: Array[EnemySpawnData] = []
		var total_weight := 0.0
		for entry in enemy_pool:
			if entry and entry.scene and entry.cost > 0 and entry.cost <= remaining_budget:
				affordable.append(entry)
				total_weight += entry.weight

		if affordable.is_empty():
			break

		var picked := _pick_weighted(affordable, total_weight)
		remaining_budget -= picked.cost

		var angle := randf() * TAU
		var dist := randf_range(0.0, spawn_radius)
		var offset := Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		var spawn_pos := global_position + offset
		if NavigationServer3D.map_get_iteration_id(nav_map) != 0:
			var snapped := NavigationServer3D.map_get_closest_point(nav_map, spawn_pos)
			if snapped != Vector3.ZERO:
				spawn_pos = snapped

		var bot := picked.scene.instantiate() as EnemyBot
		if not bot:
			continue

		bot.blackboard = squad_blackboard
		get_parent().add_child(bot)
		bot.global_position = spawn_pos
		bot._home_pos = spawn_pos
		_spawned_bots.append(bot)

func _pick_weighted(entries: Array[EnemySpawnData], total_weight: float) -> EnemySpawnData:
	var roll := randf() * total_weight
	var cumulative := 0.0
	for entry in entries:
		cumulative += entry.weight
		if roll <= cumulative:
			return entry
	return entries.back()

func _handle_respawn(_delta: float) -> void:
	_spawned_bots = _spawned_bots.filter(func(b): return is_instance_valid(b) and b.health.current_health > 0.0)
	if _spawned_bots.is_empty():
		SaveManager.start_cooldown(_get_key(), respawn_cooldown_sec)
		_has_spawned = false
