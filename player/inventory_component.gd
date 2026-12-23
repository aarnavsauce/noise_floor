class_name InventoryComponent
extends Node

signal inventory_changed

const SLOT_COUNT := 16

# Each entry is either null or { "item": ItemData, "qty": int }
var slots: Array = []

func _ready() -> void:
	slots.resize(SLOT_COUNT)
	slots.fill(null)

func add_item(item: ItemData, amount: int = 1) -> int:
	var remaining := amount

	# 1. Stack onto existing slots first (Minecraft style)
	for i in range(SLOT_COUNT):
		if slots[i] != null and slots[i]["item"].id == item.id:
			var space: int = item.max_stack - int(slots[i]["qty"])
			if space > 0:
				var take: int = mini(space, remaining)
				slots[i]["qty"] = int(slots[i]["qty"]) + take
				remaining -= take
				if remaining <= 0:
					inventory_changed.emit()
					return 0

	# 2. Fill empty slots with whatever is left
	for i in range(SLOT_COUNT):
		if slots[i] == null:
			var take: int = mini(item.max_stack, remaining)
			slots[i] = { "item": item, "qty": take }
			remaining -= take
			if remaining <= 0:
				inventory_changed.emit()
				return 0

	inventory_changed.emit()
	return remaining # > 0 means inventory was full

func get_total_qty(item_id: String) -> int:
	var total := 0
	for s in slots:
		if s != null and s["item"].id == item_id:
			total += s["qty"]
	return total

func consume_item_id(item_id: String, amount: int = 1) -> bool:
	if get_total_qty(item_id) < amount:
		return false
	var needed := amount
	for i in range(SLOT_COUNT):
		if slots[i] != null and slots[i]["item"].id == item_id:
			var take := mini(slots[i]["qty"], needed)
			slots[i]["qty"] -= take
			needed -= take
			if slots[i]["qty"] <= 0:
				slots[i] = null
			if needed <= 0:
				break
	inventory_changed.emit()
	return true

func use_slot(index: int, player: Node) -> void:
	if index < 0 or index >= SLOT_COUNT or slots[index] == null:
		return
	var entry: Dictionary = slots[index]
	var item: ItemData = entry["item"]

	if item.type == ItemData.Type.CONSUMABLE:
		if item.heal_amount > 0.0:
			if player and player.has_method("start_medkit_heal"):
				var started: bool = player.start_medkit_heal(item.heal_amount, true)
				print("START MEDKIT HEAL returned: ", started)
				return # player.gd consumes the medkit when _heal_timer finishes
			elif player and player.has_node("HealthComponent"):
				player.get_node("HealthComponent").heal(item.heal_amount)
		entry["qty"] -= 1
		if entry["qty"] <= 0:
			slots[index] = null
		inventory_changed.emit()
