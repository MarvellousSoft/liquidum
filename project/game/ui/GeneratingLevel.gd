extends CanvasLayer

signal cancel

@onready var Cancel: Button = $All/PanelContainer/VBoxContainer/Cancel

func _ready() -> void:
	# While this is up the gamepad stays inside it, instead of the d-pad
	# wandering onto the screen it covers.
	add_to_group(ControllerManager.MODAL_GROUP)
	$All.set_deferred("size", get_viewport().get_visible_rect().size)


func enable() -> void:
	show()
	Cancel.disabled = false

func disable() -> void:
	hide()

func _on_cancel_pressed() -> void:
	cancel.emit()
	Cancel.disabled = true
