extends CanvasLayer

@export_file("*.tscn") var main_menu_path: String = "res://ui/main_menu.tscn"

@onready var resume_btn: Button = $Panel/VBox/ResumeButton
@onready var settings_btn: Button = $Panel/VBox/SettingsButton
@onready var menu_btn: Button = $Panel/VBox/MainMenuButton
@onready var settings_panel: PanelContainer = $SettingsPanel

func _ready() -> void:
	visible = false
	settings_panel.visible = false
	resume_btn.pressed.connect(close_menu)
	settings_btn.pressed.connect(func(): settings_panel.visible = true)
	menu_btn.pressed.connect(_on_main_menu)

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		var inv_ui := get_tree().get_first_node_in_group("inventory_ui")
		if inv_ui and inv_ui.has_node("PanelContainer") and inv_ui.get_node("PanelContainer").visible:
			inv_ui.get_node("PanelContainer").visible = false
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			get_viewport().set_input_as_handled()
			return

		get_viewport().set_input_as_handled()
		if visible:
			close_menu()
		else:
			open_menu()

func open_menu() -> void:
	visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func close_menu() -> void:
	settings_panel.visible = false
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _on_main_menu() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(main_menu_path)
