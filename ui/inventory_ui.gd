extends CanvasLayer

@export var inventory: InventoryComponent
@onready var panel: Control = $PanelContainer
@onready var grid: GridContainer = $PanelContainer/GridContainer

func _ready() -> void:
	add_to_group("inventory_ui")
	panel.visible = false
	if inventory:
		inventory.inventory_changed.connect(_refresh)
	_refresh()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("inventory"):
		if get_tree().paused:
			return
		toggle()
		get_viewport().set_input_as_handled()

func toggle() -> void:
	panel.visible = not panel.visible
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if panel.visible else Input.MOUSE_MODE_CAPTURED
	if panel.visible:
		_refresh()

func _refresh() -> void:
	for child in grid.get_children():
		child.queue_free()

	if not inventory:
		return

	var player := get_tree().get_first_node_in_group("player")
	for i in range(InventoryComponent.SLOT_COUNT):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(72, 72)
		var slot = inventory.slots[i]
		if slot != null:
			var item: ItemData = slot["item"]
			btn.text = "%s\nx%d" % [item.display_name, slot["qty"]]
			btn.pressed.connect(func(): inventory.use_slot(i, player))
		grid.add_child(btn)
