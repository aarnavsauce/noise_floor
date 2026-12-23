class_name LootChest
extends Area3D

@export var items: Array[ItemData] = []
@export var quantities: Array[int] = []
var _opened: bool = false
var _player_in_range: Node3D = null

func _ready() -> void:
	body_entered.connect(func(b): if b.is_in_group("player"): _player_in_range = b)
	body_exited.connect(func(b): if b == _player_in_range: _player_in_range = null)

func _unhandled_input(event: InputEvent) -> void:
	if _opened or not _player_in_range:
		return
	if event.is_action_pressed("interact"): # Bind 'F' in Input Map
		_open()

func _open() -> void:
	_opened = true
	var inv := _player_in_range.get_node_or_null("Inventory") as InventoryComponent
	if not inv:
		return
	for i in range(items.size()):
		var qty := quantities[i] if i < quantities.size() else 1
		inv.add_item(items[i], qty)
	# Swap lid rotation/material or queue_free() once looted
	print("Opened chest! Looted ", items.size(), " item types.")
