class_name CoverNode
extends Marker3D

@export var is_crouch_cover: bool = false
@export var max_cover_dot: float = 0.55 # Lower = wider protective cone (0.35 ≈ ~70° each side)
@export var show_debug_visual: bool = true

var _debug_mesh: MeshInstance3D
var _debug_mat: StandardMaterial3D
var occupant: Node3D = null

func _ready() -> void:
	occupant = null
	await get_tree().physics_frame
	var nav_map := get_world_3d().navigation_map
	global_position = NavigationServer3D.map_get_closest_point(nav_map, global_position)

	if OS.is_debug_build() and show_debug_visual:
		_create_debug_visual()
		
func _create_debug_visual() -> void:
	_debug_mesh = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.25
	sphere.height = 0.5
	_debug_mesh.mesh = sphere

	_debug_mat = StandardMaterial3D.new()
	_debug_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_debug_mat.albedo_color = Color.GREEN
	_debug_mat.disable_fog = true
	_debug_mesh.material_override = _debug_mat

	# Lift it slightly so it doesn't clip into the ground slab
	_debug_mesh.position.y = 0.3
	add_child(_debug_mesh)

func _process(_delta: float) -> void:
	if _debug_mat:
		# Green = free, Red = occupied by an enemy bot
		_debug_mat.albedo_color = Color.RED if occupant != null else Color.GREEN

func is_available() -> bool:
	return occupant == null

func claim(bot: Node3D) -> void:
	occupant = bot

func release(bot: Node3D) -> void:
	if occupant == bot:
		occupant = null


func protects_from(threat_pos: Vector3) -> bool:
	var to_threat := threat_pos - global_position
	to_threat.y = 0.0
	if to_threat.length_squared() < 0.01:
		return false
	to_threat = to_threat.normalized()

	# Blue arrow (-Z) of the Marker3D MUST point INTO the cover wall / toward the threat
	var cover_normal := -global_transform.basis.z
	cover_normal.y = 0.0
	cover_normal = cover_normal.normalized()

	return cover_normal.dot(to_threat) >= max_cover_dot
