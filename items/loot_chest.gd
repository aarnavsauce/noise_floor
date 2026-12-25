class_name LootChest
extends Area3D

@export_group("Respawn Sync")
@export var chest_id: String = "" # Leave blank to auto-use node name
@export var respawn_cooldown_sec: float = 300.0 # 5 minutes (shared with nearby spawner)

@export_group("Random Loot")
@export var use_random_loot: bool = true
@export var loot_pool: Array[ItemData] = []
@export var min_rolls: int = 1
@export var max_rolls: int = 2          # Down from 3
@export var medkit_chance: float = 0.25 # Only 25% chance to roll a medkit
@export var min_ammo_qty: int = 4       # Down from 6
@export var max_ammo_qty: int = 12      # Down from 18

@export_group("Fixed Loot (if Random is off)")
@export var items: Array[ItemData] = []
@export var quantities: Array[int] = []

@onready var prompt_layer: CanvasLayer = $PromptLayer
@onready var prompt_label: Label = $PromptLayer/PromptLabel
@onready var open_sfx: AudioStreamPlayer = $AudioStreamPlayer

var _opened: bool = false
var _player_in_range: Node3D = null

func _get_key() -> String:
	return "chest_" + (chest_id if chest_id != "" else name)

func _ready() -> void:
	if prompt_layer:
		prompt_layer.visible = false
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)

	# Stay empty across reloads if still on cooldown
	if SaveManager.is_on_cooldown(_get_key()):
		_opened = true

func _physics_process(_delta: float) -> void:
	if _opened and not SaveManager.is_on_cooldown(_get_key()):
		_opened = false

func _on_body_entered(b: Node3D) -> void:
	if _opened:
		return
	if b.is_in_group("player") or b.name == "Player":
		_player_in_range = b
		if prompt_layer:
			prompt_layer.visible = true
		if prompt_label:
			prompt_label.text = "Press [F] to Loot"

func _on_body_exited(b: Node3D) -> void:
	if b == _player_in_range:
		_player_in_range = null
		if prompt_layer:
			prompt_layer.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if _opened or get_tree().paused or not _player_in_range:
		return
	if event.is_action_pressed("interact"):
		get_viewport().set_input_as_handled()
		_open()

func _open() -> void:
	_opened = true
	SaveManager.start_cooldown(_get_key(), respawn_cooldown_sec)
	if prompt_layer:
		prompt_layer.visible = false

	var inv := _player_in_range.get_node_or_null("Inventory") as InventoryComponent
	if not inv:
		return

	if use_random_loot and not loot_pool.is_empty():
		var rolls := randi_range(min_rolls, max_rolls)
		var medkit_given := false
		for i in range(rolls):
			var chosen: ItemData = _pick_balanced_item(medkit_given)
			if not chosen:
				continue
			if chosen.type == ItemData.Type.CONSUMABLE:
				medkit_given = true
			var qty := randi_range(min_ammo_qty, max_ammo_qty) if chosen.type == ItemData.Type.AMMO else 1
			inv.add_item(chosen, qty)
			print("Looted: ", chosen.display_name, " x", qty)
	else:
		for i in range(items.size()):
			var qty := quantities[i] if i < quantities.size() else 1
			inv.add_item(items[i], qty)

	if open_sfx and open_sfx.stream:
		open_sfx.play()

func _pick_balanced_item(already_got_medkit: bool) -> ItemData:
	var ammo_items: Array[ItemData] = []
	var consumable_items: Array[ItemData] = []
	for item in loot_pool:
		if not item:
			continue
		if item.type == ItemData.Type.CONSUMABLE:
			consumable_items.append(item)
		else:
			ammo_items.append(item)

	if not already_got_medkit and not consumable_items.is_empty() and randf() <= medkit_chance:
		return consumable_items.pick_random()
	if not ammo_items.is_empty():
		return ammo_items.pick_random()
	return loot_pool.pick_random()
