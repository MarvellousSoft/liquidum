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
## With the editor's wall brush the cursor walks the corners between cells
## instead, since that is what a wall runs along, and holding the paint button
## while moving draws a wall the way dragging the mouse does.
##
## A direction that would walk off the board is not consumed, which lets Godot's
## own focus navigation carry the ring from the board to the toolbar around it
## and back. That is why there is no button for switching between the two.

## Paints with whatever brush the toolbar has selected, like a left click.
const PRIMARY_BUTTON := JOY_BUTTON_A
## Takes things away: a wall in the editor, a hint off the screen. On a cell it
## is a brush instead, since pressing A on something already there removes it.
const SECONDARY_BUTTON := JOY_BUTTON_X
## Brushes reachable without selecting them first, the way the keyboard has
## W/X/B/N. The two that get used on nearly every line; the rest, and the
## editor's own, are reached with the shoulder buttons.
const QUICK_BRUSHES := {
	JOY_BUTTON_X: E.BrushMode.NoWater,
	JOY_BUTTON_Y: E.BrushMode.Boat,
}

var _view: Node
var row := 0
var col := 0
var placed := false
# Which half of a diagonal cell the cursor is on; always 0 on a whole cell.
var _half := 0
# Where the cursor is among the corners, used by the wall brush only.
var corner_row := 0
var corner_col := 0
var _marked_corner: Node = null


func _init(view: Node) -> void:
	_view = view


func is_valid() -> bool:
	if _view == null or not is_instance_valid(_view) or _view.grid_logic == null:
		return false
	return _view.rows > 0 and _view.columns > 0


## True while the cursor is walking corners rather than cells.
func on_corners() -> bool:
	return _view.brush_mode == E.BrushMode.Wall


## Puts the cursor on the board, keeping where it was if that still exists.
func place() -> void:
	if not is_valid():
		return
	placed = true
	if on_corners():
		corner_row = clampi(corner_row, 0, _view.rows)
		corner_col = clampi(corner_col, 0, _view.columns)
		_enter_corner()
		return
	_unmark_corner()
	row = clampi(row, 0, _view.rows - 1)
	col = clampi(col, 0, _view.columns - 1)
	_enter_current()


func unplace() -> void:
	placed = false
	_unmark_corner()
	_release_drag()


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
	var ours: bool = button == PRIMARY_BUTTON or button == SECONDARY_BUTTON \
			or QUICK_BRUSHES.has(button)
	if not ours:
		return false
	if not event.pressed:
		_release_drag()
		return true
	if on_corners():
		# A wall is drawn between two corners, so the press only anchors one end;
		# moving with the button held lays the wall down.
		if button == PRIMARY_BUTTON:
			_view.cell_corner_pressed_main_button(corner_row, corner_col)
		elif button == SECONDARY_BUTTON:
			_view.cell_corner_pressed_second_button(corner_row, corner_col)
		return true
	if button == PRIMARY_BUTTON:
		# -1 means "the brush the toolbar has selected"
		_view.cell_pressed_main_button(row, col, _waters_here(), -1)
	else:
		_view.cell_pressed_main_button(row, col, _waters_here(), QUICK_BRUSHES[button])
	return true


## Moves one place in the given direction. Returns false when there was nowhere
## to go, which means the board is done with that direction.
func _step(d_row: int, d_col: int) -> bool:
	if on_corners():
		return _step_corner(d_row, d_col)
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


func _step_corner(d_row: int, d_col: int) -> bool:
	var new_row := clampi(corner_row + d_row, 0, _view.rows)
	var new_col := clampi(corner_col + d_col, 0, _view.columns)
	if new_row == corner_row and new_col == corner_col:
		return false
	corner_row = new_row
	corner_col = new_col
	_enter_corner()
	return true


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


func _enter_corner() -> void:
	_unmark_corner()
	_marked_corner = _view.get_cell_corner(corner_row, corner_col)
	if _marked_corner != null:
		_marked_corner.set_gamepad_cursor(true)
	# Only while a button is held, or hovering alone would start laying walls.
	if _view.mouse_hold_status == E.MouseDragState.Wall \
			or _view.mouse_hold_status == E.MouseDragState.RemoveWall:
		_view._on_cell_corner_mouse_entered(corner_row, corner_col)


func _unmark_corner() -> void:
	if _marked_corner != null and is_instance_valid(_marked_corner):
		_marked_corner.set_gamepad_cursor(false)
	_marked_corner = null


# Holding the button down keeps painting across cells, the way dragging the
# mouse does; letting go has to end that, since no mouse button ever comes up.
func _release_drag() -> void:
	if is_instance_valid(_view):
		_view.mouse_hold_status = E.MouseDragState.None
		_view.previous_wall_index = []
