extends Control

@export_file("*.tscn") var game_scene_path: String = "res://old_harbor_park.tscn"

@onready var continue_btn: Button = $VBox/ContinueButton
@onready var start_btn: Button = $VBox/StartButton
@onready var settings_btn: Button = $VBox/SettingsButton
@onready var quit_btn: Button = $VBox/QuitButton
@onready var settings_panel: PanelContainer = $SettingsPanel

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = false
	settings_panel.visible = false
	continue_btn.visible = SaveManager.has_save()

	continue_btn.pressed.connect(_on_continue)
	start_btn.pressed.connect(_on_start)
	settings_btn.pressed.connect(func(): settings_panel.visible = true)
	quit_btn.pressed.connect(func(): get_tree().quit())

func _on_continue() -> void:
	SaveManager.pending_load = true
	get_tree().change_scene_to_file(game_scene_path)

func _on_start() -> void:
	SaveManager.pending_load = false
	SaveManager.delete_save()
	get_tree().change_scene_to_file(game_scene_path)
