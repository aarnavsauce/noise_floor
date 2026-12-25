extends Node

const SAVE_PATH := "user://save.json"
const SETTINGS_PATH := "user://settings.cfg"

# Drag all your ItemData .tres files here (in the Inspector or preload them)
@export var item_database: Array[ItemData] = []

var pending_load: bool = false
var mouse_sensitivity: float = 0.0022
var master_volume: float = 1.0
var is_fullscreen: bool = false

var world_timers: Dictionary = {} # { "chest_1": unix_ready_time, "spawner_courtyard": unix_ready_time }

var _items_by_id: Dictionary = {}

func _ready() -> void:
	for item in item_database:
		if item and item.id != "":
			_items_by_id[item.id] = item
	_scan_items_dir("res://items/resources")
	load_settings()

func _scan_items_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if not dir:
		push_warning("SaveManager: Could not open " + path)
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if not dir.current_is_dir():
			var clean_name := file_name.trim_suffix(".remap")
			if clean_name.ends_with(".tres"):
				var res := load(path.path_join(clean_name)) as ItemData
				if res and res.id != "":
					_items_by_id[res.id] = res
		file_name = dir.get_next()
	dir.list_dir_end()
	
func is_on_cooldown(key: String) -> bool:
	var ready_at: float = float(world_timers.get(key, 0.0))
	return Time.get_unix_time_from_system() < ready_at

func start_cooldown(key: String, duration_sec: float) -> void:
	world_timers[key] = Time.get_unix_time_from_system() + duration_sec

func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)

func delete_save() -> void:
	if has_save():
		DirAccess.remove_absolute(SAVE_PATH)

func save_game(player: Node) -> bool:
	if not player:
		return false

	var inv := player.get_node_or_null("Inventory") as InventoryComponent
	var hc := player.get_node_or_null("HealthComponent") as HealthComponent
	var wm := player.get_node_or_null("WeaponManager") as WeaponManager

	var inv_data: Array = []
	if inv:
		for s in inv.slots:
			if s != null and s.has("item") and s["item"] != null:
				inv_data.append({
					"id": s["item"].id,
					"qty": int(s["qty"])
				})

	var ammo_data: Dictionary = {}
	if wm:
		ammo_data["current_index"] = wm.current_index
		ammo_data["current_ammo"] = wm.current_ammo
		var per_weapon := {}
		for i in range(wm.loadout.size()):
			var w := wm.loadout[i]
			if w:
				per_weapon[str(i)] = wm._ammo_per_weapon.get(w, wm.current_ammo if i == wm.current_index else w.magazine_size)
		ammo_data["per_weapon"] = per_weapon

	var data := {
		"pos": [player.global_position.x, player.global_position.y, player.global_position.z],
		"rot_y": player.rotation.y,
		"hp": hc.current_health if hc else 100.0,
		"inventory": inv_data,
		"weapons": ammo_data,
		"world_timers": world_timers
	}

	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if not file:
		return false
	file.store_string(JSON.stringify(data))
	
	file.flush()
	print("SAVING TO: ", ProjectSettings.globalize_path(SAVE_PATH), " | pos: ", data.get("pos"))
	
	return true
	

func apply_save_to_player(player: Node) -> bool:
	if not has_save() or not player:
		return false
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if not file:
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
		
	# 0. World Timer
	if parsed.has("world_timers") and typeof(parsed["world_timers"]) == TYPE_DICTIONARY:
		world_timers = parsed["world_timers"]

	# 1. Position & rotation
	if parsed.has("pos") and parsed["pos"].size() == 3:
		var p: Array = parsed["pos"]
		player.global_position = Vector3(p[0], p[1], p[2])
	if parsed.has("rot_y"):
		player.rotation.y = float(parsed["rot_y"])

	# 2. Health
	var hc := player.get_node_or_null("HealthComponent") as HealthComponent
	if hc and parsed.has("hp"):
		hc.current_health = float(parsed["hp"])
		if "_last_health" in player:
			player._last_health = hc.current_health
		hc.health_changed.emit(hc.current_health, hc.max_health)

	# 3. Inventory (clear starting items first so we don't duplicate ammo)
	var inv := player.get_node_or_null("Inventory") as InventoryComponent
	if inv and parsed.has("inventory"):
		inv.slots.fill(null)
		for entry in parsed["inventory"]:
			var id: String = entry.get("id", "")
			var qty: int = int(entry.get("qty", 0))
			if _items_by_id.has(id) and qty > 0:
				inv.add_item(_items_by_id[id], qty)
		inv.inventory_changed.emit()

	# 4. Weapons
	var wm := player.get_node_or_null("WeaponManager") as WeaponManager
	if wm and parsed.has("weapons"):
		var wd: Dictionary = parsed["weapons"]
		if wd.has("per_weapon"):
			for k in wd["per_weapon"].keys():
				var idx := int(k)
				if idx >= 0 and idx < wm.loadout.size():
					wm._ammo_per_weapon[wm.loadout[idx]] = int(wd["per_weapon"][k])
		if wd.has("current_index"):
			wm.equip_weapon(int(wd["current_index"]))
		if wd.has("current_ammo"):
			wm.current_ammo = int(wd["current_ammo"])
			wm.ammo_changed.emit(wm.current_ammo, wm._get_inventory_ammo(wm.weapon_data), false)

	pending_load = false
	
	print("LOADING FROM: ", ProjectSettings.globalize_path(SAVE_PATH), " | pos: ", parsed.get("pos"))
	
	return true

# --- Settings ---
func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	master_volume = float(cfg.get_value("audio", "master_volume", 1.0))
	mouse_sensitivity = float(cfg.get_value("controls", "mouse_sensitivity", 0.0022))
	is_fullscreen = bool(cfg.get_value("video", "fullscreen", false))
	apply_settings()

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("controls", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("video", "fullscreen", is_fullscreen)
	cfg.save(SETTINGS_PATH)
	apply_settings()

func apply_settings() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master_volume, 0.0001)))
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	DisplayServer.window_set_mode(mode)
