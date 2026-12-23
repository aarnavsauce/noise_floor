@tool
class_name PickupItem
extends Area3D

enum Type { AMMO, MEDKIT }

var _consumed: bool = false

@export var item_data: ItemData = null
@export var amount: int = 1
@export var pickup_type: Type = Type.AMMO:
	set(value):
		pickup_type = value
		_update_visual()
@export var sfx_pickup: AudioStream

func _ready() -> void:
	_update_visual()
	if not Engine.is_editor_hint():
		body_entered.connect(_on_body_entered)

func _update_visual() -> void:
	if not is_inside_tree():
		return
	var mesh_node := get_node_or_null("MeshInstance3D") as MeshInstance3D
	if not mesh_node:
		return

	var mat := StandardMaterial3D.new()
	if pickup_type == Type.AMMO:
		mat.albedo_color = Color(0.28, 0.42, 0.22) # Olive green ammo crate
	else:
		mat.albedo_color = Color(0.85, 0.22, 0.22) # Red medkit box
	mesh_node.material_override = mat

func _on_body_entered(body: Node3D) -> void:
	if _consumed or not body.is_in_group("player"):
		return

	var inv := body.get_node_or_null("Inventory") as InventoryComponent
	if not inv or not item_data:
		return

	var leftover: int = inv.add_item(item_data, amount)
	if leftover >= amount:
		return # Inventory is completely full

	if leftover > 0:
		amount = leftover
		return # Picked up part of the stack, keep the rest on the ground

	_consumed = true
	set_deferred("monitoring", false)
	if sfx_pickup:
		var p := AudioStreamPlayer3D.new()
		get_tree().current_scene.add_child(p)
		p.global_position = global_position
		p.stream = sfx_pickup
		p.finished.connect(p.queue_free)
		p.play()
	queue_free()
