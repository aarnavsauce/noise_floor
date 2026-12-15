class_name HitboxComponent
extends Area3D

@export var health_component: HealthComponent
@export var damage_multiplier: float = 1.0 # Set to 2.5 on head hitboxes

func apply_hit(base_damage: float) -> void:
	if health_component:
		health_component.damage(base_damage * damage_multiplier)
