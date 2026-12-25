extends CanvasLayer

signal cancel

@onready var Cancel: Button = $All/PanelContainer/VBoxContainer/Cancel

func _ready() -> void:
	add_to_group(ControllerManager.MODAL_GROUP)
	$All.set_deferred("size", get_viewport().get_visible_rect().size)


func _input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"return")):
		get_viewport().set_input_as_handled()
		if not Cancel.disabled:
			_on_cancel_pressed()


func enable() -> void:
	show()
	Cancel.disabled = false

func disable() -> void:
	hide()

func _on_cancel_pressed() -> void:
	cancel.emit()
	Cancel.disabled = true
