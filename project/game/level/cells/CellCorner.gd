extends TextureRect

const ALPHA_SPEED = 4.0

signal pressed_main_button(i: int, j: int)
signal pressed_second_button(i: int, j: int)
signal mouse_entered_button(i: int, j: int)

@onready var AnimPlayer = $AnimationPlayer

var i : int
var j : int
var active := false


func _process(dt):
	if active:
		self_modulate.a = min(self_modulate.a + ALPHA_SPEED*dt, 1.0)
		if self_modulate.a > 0.0:
			show()
	else:
		self_modulate.a = max(self_modulate.a - ALPHA_SPEED*dt, 0.0)
		if self_modulate.a <= 0.0:
			hide()


func setup(new_i : int, new_j : int) -> void:
	self_modulate.a = 0.0
	i = new_i
	j = new_j


func enable() -> void:
	active = true


func disable() -> void:
	active = false


const DEFAULT_MODULATE := Color(0.45098, 0.941176, 0.776471, 0.784314)
const CURSOR_IDLE_COLOR := Color(1.0, 0.85, 0.3, 1.0)
const CURSOR_ADD_COLOR := Color(0.38, 0.988, 0.537, 1.0)
const CURSOR_REMOVE_COLOR := Color(1.0, 0.39, 0.39, 1.0)


## With the wall brush on, every corner is already showing, so the one the
## gamepad cursor is on has to stand out from the rest.
func set_gamepad_cursor(on: bool, drag_state: int = E.MouseDragState.None) -> void:
	pivot_offset = size / 2.0
	if not on:
		scale = Vector2.ONE
		modulate = DEFAULT_MODULATE
		return
	scale = Vector2(1.5, 1.5)
	match drag_state:
		E.MouseDragState.Wall:
			modulate = CURSOR_ADD_COLOR
		E.MouseDragState.RemoveWall:
			modulate = CURSOR_REMOVE_COLOR
		_:
			modulate = CURSOR_IDLE_COLOR


func error() -> void:
	AnimPlayer.play("error")


func _on_gui_input(event):
	if event is InputEventMouseButton and event.pressed:
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					pressed_main_button.emit(i, j)
				MOUSE_BUTTON_RIGHT:
					pressed_second_button.emit(i, j)


func _on_mouse_entered():
	mouse_entered_button.emit(i, j)
