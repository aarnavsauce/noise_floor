extends PanelContainer

signal closed

@onready var volume_slider: HSlider = $VBox/VolumeSlider
@onready var sens_slider: HSlider = $VBox/SensSlider
@onready var fullscreen_check: CheckButton = $VBox/FullscreenCheck
@onready var back_button: Button = $VBox/BackButton

func _ready() -> void:
	volume_slider.value = SaveManager.master_volume
	sens_slider.value = SaveManager.mouse_sensitivity
	fullscreen_check.button_pressed = SaveManager.is_fullscreen

	volume_slider.value_changed.connect(_on_volume_changed)
	sens_slider.value_changed.connect(_on_sens_changed)
	fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	back_button.pressed.connect(_on_back_pressed)

func _on_volume_changed(val: float) -> void:
	SaveManager.master_volume = val
	SaveManager.apply_settings()

func _on_sens_changed(val: float) -> void:
	SaveManager.mouse_sensitivity = val
	var player := get_tree().get_first_node_in_group("player")
	if player:
		player.mouse_sensitivity = val

func _on_fullscreen_toggled(pressed: bool) -> void:
	SaveManager.is_fullscreen = pressed
	SaveManager.apply_settings()

func _on_back_pressed() -> void:
	SaveManager.save_settings()
	visible = false
	closed.emit()
