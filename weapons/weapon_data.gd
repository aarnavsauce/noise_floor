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
