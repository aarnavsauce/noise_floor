class_name ItemData
extends Resource

enum Type { CONSUMABLE, AMMO, WEAPON, MISC }

@export var id: String = "medkit"
@export var display_name: String = "Medkit"
@export var type: Type = Type.CONSUMABLE
@export var icon: Texture2D
@export var max_stack: int = 16
@export var description: String = ""

# Simple effect values for consumables
@export var heal_amount: float = 0.0
@export var stamina_restore: float = 0.0
@export var ammo_group: String = "" # e.g. "pistol", "rifle", "shotgun"
