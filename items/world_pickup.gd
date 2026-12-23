class_name WorldPickup
extends Area3D

@export var item: ItemData
@export var quantity: int = 1

func _ready() -> void:
	body_entered.connect(_on_body_entered)

func _on_body_entered(body: Node3D) -> void:
	print("PICKUP HIT by: ", body.name, " | in_player_group=", body.is_in_group("player"), " | item=", item)
	if not body.is_in_group("player"):
		return
	var inv := body.get_node_or_null("Inventory") as InventoryComponent
	if inv and item:
		var leftover := inv.add_item(item, quantity)
		if leftover == 0:
			queue_free()
		else:
			quantity = leftover
