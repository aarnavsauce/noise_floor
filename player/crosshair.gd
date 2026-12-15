extends Control

@export var gap: float = 4.0
@export var length: float = 5.0
@export var thickness: float = 1.0
@export var color: Color = Color(0.85, 0.95, 0.85, 0.85) # Muted tactical phosphor green-white

func _draw() -> void:
	var center := size * 0.5
	# Top, Bottom, Left, Right ticks
	draw_line(center + Vector2(0, -gap), center + Vector2(0, -(gap + length)), color, thickness)
	draw_line(center + Vector2(0, gap), center + Vector2(0, gap + length), color, thickness)
	draw_line(center + Vector2(-gap, 0), center + Vector2(-(gap + length), 0), color, thickness)
	draw_line(center + Vector2(gap, 0), center + Vector2(gap + length, 0), color, thickness)
