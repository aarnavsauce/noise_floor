extends Area3D

@onready var prompt_layer: CanvasLayer = $PromptLayer
@onready var prompt_label: Label = $PromptLayer/PromptLabel
@onready var save_sfx: AudioStreamPlayer = $SaveSFX

var _player_in_range: Node = null
var _is_saving_msg: bool = false

func _ready() -> void:
	prompt_layer.visible = false
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)

func _on_body_entered(body: Node3D) -> void:
	print("SAVEPOINT HIT BY: ", body.name, " | is_in_group('player'): ", body.is_in_group("player"))
	if not is_node_ready() or not prompt_label:
		print("SAVEPOINT ABORTED: not ready or prompt_label null")
		return
	if body.is_in_group("player") or body.name == "Player":
		_player_in_range = body
		prompt_layer.visible = true
		prompt_label.visible = true
		if not _is_saving_msg:
			prompt_label.text = "Press [F] to Save"

func _on_body_exited(body: Node3D) -> void:
	if not is_node_ready() or not prompt_layer:
		return
	if body == _player_in_range:
		_player_in_range = null
		prompt_layer.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if get_tree().paused or not _player_in_range:
		return
	if event.is_action_pressed("interact"):
		get_viewport().set_input_as_handled()
		if SaveManager.save_game(_player_in_range):
			if save_sfx and save_sfx.stream:
				save_sfx.play()
			_show_saved_feedback()

func _show_saved_feedback() -> void:
	_is_saving_msg = true
	prompt_label.text = "GAME SAVED"
	await get_tree().create_timer(1.5).timeout
	_is_saving_msg = false
	if _player_in_range and prompt_label:
		prompt_label.text = "Press [F] to Save"
