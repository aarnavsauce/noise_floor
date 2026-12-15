extends Node3D

@onready var health: HealthComponent = $HealthComponent

func _ready() -> void:
	health.health_changed.connect(_on_health_changed)
	health.died.connect(_on_died)
	print("TargetDummy ready | HP: ", health.current_health)

func _on_health_changed(current: float, maximum: float) -> void:
	print("Dummy HIT! HP: ", current, " / ", maximum)

func _on_died() -> void:
	print("Dummy ELIMINATED!")
	# Tip the dummy backward onto the floor as visual confirmation
	rotation_degrees.x = -90.0
	# Disable hitboxes so dead dummies stop absorbing bullets
	$BodyHitbox/CollisionShape3D.set_deferred("disabled", true)
	$HeadHitbox/CollisionShape3D.set_deferred("disabled", true)
