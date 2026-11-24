class_name GamepadGridCursor
extends RefCounted

## Moves a cell cursor around a GridView with a gamepad.
##
## The grid is built for a mouse: cells emit mouse_entered and the view paints
## whatever is under the pointer. Rather than bolt a second input path onto
## that, this walks the same road - moving the cursor just calls the view's
## own _on_cell_mouse_entered, so the highlight, the hint bars lighting up and
## the placement preview all keep working with no changes to them.
##
## Diagonal cells hold two halves, so the cursor tracks which half it is on and
## the left/right buttons step through halves before leaving the cell.

## Gamepad button -> brush, mirroring GridView.BRUSH_KEYS for the keyboard.
const BRUSH_BUTTONS := {
	JOY_BUTTON_A: E.BrushMode.Water,
	JOY_BUTTON_X: E.BrushMode.NoWater,
	JOY_BUTTON_Y: E.BrushMode.Boat,
	JOY_BUTTON_RIGHT_SHOULDER: E.BrushMode.NoBoat,
}

var _view: Node
var row := 0
var col := 0
var placed := false


func _init(view: Node) -> void:
	_view = view


func is_valid() -> bool:
	return _view != null and is_instance_valid(_view) and _view.grid_logic != null \
		and _view.rows > 0 and _view.columns > 0


## Puts the cursor on the board, keeping where it was if that still exists.
func place() -> void:
	if not is_valid():
		return
	row = clampi(row, 0, _view.rows - 1)
	col = clampi(col, 0, _view.columns - 1)
	placed = true
	_enter_current()


func unplace() -> void:
	placed = false


func _waters_here() -> E.Waters:
	# A whole cell has one half; a diagonal has two, and which pair depends on
	# the direction the diagonal runs.
	var cell = _view.grid_logic.get_cell(row, col)
	var waters: Array = cell.waters()
	if waters.is_empty():
		return E.Waters.Single
	var idx: int = clampi(_half, 0, waters.size() - 1)
	return waters[idx]


var _half := 0


func _halves_here() -> int:
	var cell = _view.grid_logic.get_cell(row, col)
	return maxi(1, cell.waters().size())


func _enter_current() -> void:
	_half = clampi(_half, 0, _halves_here() - 1)
	_view._on_cell_mouse_entered(row, col, _waters_here())


## Returns true when the event was for us and should not travel further.
func handle_input(event: InputEvent) -> bool:
	if not placed or not is_valid() or _view.disabled:
		return false

	if event.is_action_pressed(&"ui_left", true):
		_step(0, -1)
		return true
	if event.is_action_pressed(&"ui_right", true):
		_step(0, 1)
		return true
	if event.is_action_pressed(&"ui_up", true):
		_step(-1, 0)
		return true
	if event.is_action_pressed(&"ui_down", true):
		_step(1, 0)
		return true

	if event is InputEventJoypadButton and event.pressed:
		var button: int = event.button_index
		if BRUSH_BUTTONS.has(button):
			_view.cell_pressed_main_button(row, col, _waters_here(), BRUSH_BUTTONS[button])
			return true
	return false


func _step(d_row: int, d_col: int) -> void:
	if d_col != 0:
		# step between the halves of a split cell before leaving it
		var next_half := _half + d_col
		if next_half >= 0 and next_half < _halves_here():
			_half = next_half
			_enter_current()
			return
	var new_row := clampi(row + d_row, 0, _view.rows - 1)
	var new_col := clampi(col + d_col, 0, _view.columns - 1)
	if new_row == row and new_col == col:
		return
	row = new_row
	col = new_col
	# entering from the right means landing on that cell's rightmost half
	_half = (_halves_here() - 1) if d_col < 0 else 0
	_enter_current()
