class_name WeaponData
extends Resource

@export var weapon_name: String = "AK-74"
@export var damage: float = 34.0
@export var muzzle_velocity: float = 320.0
@export var gravity_scale: float = 1.0
@export var fire_interval: float = 0.11   # ~545 RPM
@export var spread_deg: float = 0.8
@export var recoil_pitch_deg: float = 1.4
@export var magazine_size: int = 30
@export var reload_time: float = 1.8

@export_group("Audio")
@export var sfx_fire: AudioStream
@export var sfx_reload: AudioStream


@export_group("Fire Mode & ADS")
@export var is_automatic: bool = true
@export var has_fire_mode_toggle: bool = true
@export var ads_fov: float = 52.0
@export var ads_spread_multiplier: float = 0.5
@export var hip_position: Vector3 = Vector3(0.22, -0.22, -0.45)
@export var ads_position: Vector3 = Vector3(0.0, -0.145, -0.35)


@export_group("Ammo")
@export var starting_mag_ammo: int = -1 # -1 means start with a full magazine
@export var starting_reserve: int = 60
@export var max_reserve: int = 120

@export_group("Accuracy")
@export var ads_spread_deg: float = 0.35
@export var hip_spread_deg: float = 3.2

@export_group("Model")
@export var weapon_scene: PackedScene # The weapon's .tscn (mesh + MuzzlePoint Marker3D)

@export_group("Wall Clearance")
@export var barrel_length: float = 1.25                  # Raycast reach (e.g. 0.75 pistol, 1.25 AK-74)
@export var pullback_pos: Vector3 = Vector3(0.0, -0.12, 0.25)
@export var pullback_rot_deg: Vector3 = Vector3(35.0, 0.0, 0.0) # Tilt barrel upward
@export var block_fire_threshold: float = 0.75           # 0.0-1.0 push ratio before blocking shots
