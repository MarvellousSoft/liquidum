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
##
## A direction that would walk off the board is not consumed, which lets Godot's
## own focus navigation carry the ring from the board to the toolbar around it
## and back. That is why there is no button for switching between the two.

## Paints with whatever brush the toolbar has selected, like a left click.
const PRIMARY_BUTTON := JOY_BUTTON_A
## What a right click does: mostly removing, and placing noboats.
const SECONDARY_BUTTON := JOY_BUTTON_X
## Brushes reachable without leaving the one the toolbar has selected, the way
## the keyboard has W/X/B/N. Only the marking players reach for constantly.
const QUICK_BRUSHES := {
	JOY_BUTTON_Y: E.BrushMode.NoWater,
}

var _view: Node
var row := 0
var col := 0
var placed := false
# Which half of a diagonal cell the cursor is on; always 0 on a whole cell.
var _half := 0


func _init(view: Node) -> void:
	_view = view


func is_valid() -> bool:
	if _view == null or not is_instance_valid(_view) or _view.grid_logic == null:
		return false
	return _view.rows > 0 and _view.columns > 0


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
	_release_drag()


func _halves_here() -> int:
	var cell = _view.grid_logic.get_cell(row, col)
	return maxi(1, cell.waters().size())


func _waters_here() -> E.Waters:
	# A whole cell has one half; a diagonal has two, and which pair depends on
	# the direction the diagonal runs.
	var cell = _view.grid_logic.get_cell(row, col)
	var waters: Array = cell.waters()
	if waters.is_empty():
		return E.Waters.Single
	return waters[clampi(_half, 0, waters.size() - 1)]


func _enter_current() -> void:
	_half = clampi(_half, 0, _halves_here() - 1)
	_view._on_cell_mouse_entered(row, col, _waters_here())


# Holding the button down keeps painting across cells, the way dragging the
# mouse does; letting go has to end that, since no mouse button ever comes up.
func _release_drag() -> void:
	if is_instance_valid(_view):
		_view.mouse_hold_status = E.MouseDragState.None


## Returns true when the event was for us and should not travel further.
## Directions that cannot move are deliberately left unhandled, so the focus
## ring leaves the board instead.
func handle_input(event: InputEvent) -> bool:
	if not placed or not is_valid() or _view.disabled:
		return false

	if event.is_action_pressed(&"ui_left", true):
		return _step(0, -1)
	if event.is_action_pressed(&"ui_right", true):
		return _step(0, 1)
	if event.is_action_pressed(&"ui_up", true):
		return _step(-1, 0)
	if event.is_action_pressed(&"ui_down", true):
		return _step(1, 0)

	if event is InputEventJoypadButton:
		return _handle_button(event as InputEventJoypadButton)
	return false


func _handle_button(event: InputEventJoypadButton) -> bool:
	var button: int = event.button_index
	if not event.pressed:
		if button == PRIMARY_BUTTON or button == SECONDARY_BUTTON \
				or QUICK_BRUSHES.has(button):
			_release_drag()
			return true
		return false
	if button == PRIMARY_BUTTON:
		# -1 means "the brush the toolbar has selected"
		_view.cell_pressed_main_button(row, col, _waters_here(), -1)
		return true
	if button == SECONDARY_BUTTON:
		_view.cell_pressed_second_button(row, col, _waters_here())
		return true
	if QUICK_BRUSHES.has(button):
		_view.cell_pressed_main_button(row, col, _waters_here(), QUICK_BRUSHES[button])
		return true
	return false


## Moves one place in the given direction. Returns false when there was nowhere
## to go, which means the board is done with that direction.
func _step(d_row: int, d_col: int) -> bool:
	if d_col != 0:
		# step between the halves of a split cell before leaving it
		var next_half := _half + d_col
		if next_half >= 0 and next_half < _halves_here():
			_half = next_half
			_enter_current()
			return true
	var new_row := clampi(row + d_row, 0, _view.rows - 1)
	var new_col := clampi(col + d_col, 0, _view.columns - 1)
	if new_row == row and new_col == col:
		return false
	row = new_row
	col = new_col
	# entering from the right means landing on that cell's rightmost half
	_half = (_halves_here() - 1) if d_col < 0 else 0
	_enter_current()
	return true
