class_name GamepadGridCursor
extends RefCounted

## Moves a cell cursor around a GridView with a gamepad using GridModel.WaterPosition.step().
## In puzzle mode it wraps around grid edges and skips half-blocks.
## With the editor's wall brush it walks the corners between cells instead.

enum Slot { PRIMARY, SECONDARY, ALT_PRIMARY, ALT_SECONDARY }

const PRIMARY_BUTTON := JOY_BUTTON_A # PS Cross (X)
const SECONDARY_BUTTON := JOY_BUTTON_B # PS Circle (O)
const ALT_PRIMARY_BUTTON := JOY_BUTTON_X # PS Square
const ALT_SECONDARY_BUTTON := JOY_BUTTON_Y # PS Triangle
const PREVIEW_TOGGLE_BUTTON := JOY_BUTTON_RIGHT_STICK # R3

const TRIGGER_PRESS := 0.5
const TRIGGER_RELEASE := 0.25

const EDITOR_REMOVE := -1
const NO_ACTION := -2

var _view: Node
var pos := GridModel.WaterPosition.new(0, 0, E.Waters.Single)
var row: int:
	get:
		return pos.i
	set(value):
		pos.i = value
var col: int:
	get:
		return pos.j
	set(value):
		pos.j = value
var placed := false
var corner_row := 0
var corner_col := 0
var _marked_corner: Node = null
var _lt_pressed := false
var _rt_pressed := false


func _init(view: Node) -> void:
	_view = view


static func resolve_brush(selected_brush: E.BrushMode, slot: Slot, editor_mode: bool) -> int:
	if editor_mode:
		match slot:
			Slot.PRIMARY:
				return selected_brush
			Slot.SECONDARY:
				return EDITOR_REMOVE
			Slot.ALT_PRIMARY:
				return E.BrushMode.Water if selected_brush == E.BrushMode.Boat else E.BrushMode.Boat
			_:
				return NO_ACTION
	var boat_selected := selected_brush == E.BrushMode.Boat or selected_brush == E.BrushMode.NoBoat
	if boat_selected:
		match slot:
			Slot.PRIMARY:
				return E.BrushMode.Boat if selected_brush == E.BrushMode.Boat else E.BrushMode.NoBoat
			Slot.SECONDARY:
				return E.BrushMode.NoBoat if selected_brush == E.BrushMode.Boat else E.BrushMode.Boat
			Slot.ALT_PRIMARY:
				return E.BrushMode.Water
			Slot.ALT_SECONDARY:
				return E.BrushMode.NoWater
	match slot:
		Slot.PRIMARY:
			return E.BrushMode.NoWater if selected_brush == E.BrushMode.NoWater else E.BrushMode.Water
		Slot.SECONDARY:
			return E.BrushMode.Water if selected_brush == E.BrushMode.NoWater else E.BrushMode.NoWater
		Slot.ALT_PRIMARY:
			return E.BrushMode.Boat
		Slot.ALT_SECONDARY:
			return E.BrushMode.NoBoat
	return NO_ACTION


func is_valid() -> bool:
	if _view == null or not is_instance_valid(_view) or _view.grid_logic == null:
		return false
	return _view.rows > 0 and _view.columns > 0


func on_corners() -> bool:
	return _view.brush_mode == E.BrushMode.Wall


func place() -> void:
	if not is_valid():
		return
	placed = true
	if on_corners():
		_view.clear_gamepad_selected()
		corner_row = clampi(corner_row, 0, _view.rows)
		corner_col = clampi(corner_col, 0, _view.columns)
		_enter_corner()
		return
	_unmark_corner()
	pos = GridModel.WaterPosition.normalized(_view.grid_logic, pos.i, pos.j, pos.loc, not _view.editor_mode)
	_enter_current()


func unplace() -> void:
	placed = false
	_lt_pressed = false
	_rt_pressed = false
	_unmark_corner()
	_release_drag()
	if is_instance_valid(_view):
		_view.clear_gamepad_selected()


## Returns true when the event was ours. In editor mode a deliberate tap at the
## board edge returns false so focus can leave the board onto surrounding hints/UI.
func handle_input(event: InputEvent) -> bool:
	if not placed or not is_valid() or _view.disabled:
		return false

	if event.is_action_pressed(&"ui_left", true):
		return _step(E.Side.Left, true)
	if event.is_action_pressed(&"ui_right", true):
		return _step(E.Side.Right, true)
	if event.is_action_pressed(&"ui_up", true):
		return _step(E.Side.Top, true)
	if event.is_action_pressed(&"ui_down", true):
		return _step(E.Side.Bottom, true)

	if event is InputEventJoypadButton:
		return _handle_button(event as InputEventJoypadButton)
	if event is InputEventJoypadMotion:
		return _handle_trigger(event as InputEventJoypadMotion)
	return false


func _handle_button(event: InputEventJoypadButton) -> bool:
	var button: int = event.button_index
	if button == PREVIEW_TOGGLE_BUTTON:
		if event.pressed:
			_view.toggle_gamepad_preview()
		return true
	var slot := -1
	match button:
		PRIMARY_BUTTON:
			slot = Slot.PRIMARY
		SECONDARY_BUTTON:
			slot = Slot.SECONDARY
		ALT_PRIMARY_BUTTON:
			slot = Slot.ALT_PRIMARY
		ALT_SECONDARY_BUTTON:
			slot = Slot.ALT_SECONDARY
		_:
			return false
	if event.pressed:
		_handle_slot_press(slot as Slot)
	else:
		_release_drag()
		_view.refresh_gamepad_preview()
	return true


func _handle_trigger(event: InputEventJoypadMotion) -> bool:
	if event.axis == JOY_AXIS_TRIGGER_RIGHT:
		if not _rt_pressed and event.axis_value >= TRIGGER_PRESS:
			_rt_pressed = true
			_handle_slot_press(Slot.PRIMARY)
			return true
		elif _rt_pressed and event.axis_value <= TRIGGER_RELEASE:
			_rt_pressed = false
			_release_drag()
			_view.refresh_gamepad_preview()
			return true
	elif event.axis == JOY_AXIS_TRIGGER_LEFT:
		if not _lt_pressed and event.axis_value >= TRIGGER_PRESS:
			_lt_pressed = true
			_handle_slot_press(Slot.SECONDARY)
			return true
		elif _lt_pressed and event.axis_value <= TRIGGER_RELEASE:
			_lt_pressed = false
			_release_drag()
			_view.refresh_gamepad_preview()
			return true
	return false


func _handle_slot_press(slot: Slot) -> void:
	if on_corners():
		if slot == Slot.PRIMARY:
			_view.cell_corner_pressed_main_button(corner_row, corner_col)
		elif slot == Slot.SECONDARY:
			_view.cell_corner_pressed_second_button(corner_row, corner_col)
		return
	var brush := resolve_brush(_view.brush_mode, slot, _view.editor_mode)
	if brush == NO_ACTION:
		return
	if brush == EDITOR_REMOVE:
		_view.cell_remove_in_editor(pos.i, pos.j, pos.loc)
		_view.refresh_gamepad_preview()
		return
	if not _view.is_brush_enabled(brush as E.BrushMode):
		return
	_view.cell_pressed_main_button(pos.i, pos.j, pos.loc, brush)
	_view.refresh_gamepad_preview()


func step(direction: Vector2i) -> void:
	if not placed or not is_valid() or _view.disabled:
		return
	if direction.x < 0:
		_step(E.Side.Left, false)
	elif direction.x > 0:
		_step(E.Side.Right, false)
	elif direction.y < 0:
		_step(E.Side.Top, false)
	elif direction.y > 0:
		_step(E.Side.Bottom, false)


func _step(side: E.Side, allow_leave: bool) -> bool:
	if on_corners():
		var d := E.side_to_vec(side)
		return _step_corner(d.x, d.y, allow_leave)
	var wrap: bool = not _view.editor_mode
	var skip_half_blocks: bool = not _view.editor_mode
	var next := pos.step(_view.grid_logic, side, wrap, skip_half_blocks)
	if next == null:
		return not allow_leave
	# Stop active drag-painting when wrapping across a grid seam.
	var d := E.side_to_vec(side)
	var crossed_seam: bool = wrap and (pos.i + d.x < 0 or pos.i + d.x >= _view.rows or pos.j + d.y < 0 or pos.j + d.y >= _view.columns)
	if crossed_seam and (next.i != pos.i or next.j != pos.j or next.loc != pos.loc):
		_release_drag()
	pos = next
	_enter_current()
	return true


func _step_corner(d_row: int, d_col: int, allow_leave: bool) -> bool:
	var new_row := clampi(corner_row + d_row, 0, _view.rows)
	var new_col := clampi(corner_col + d_col, 0, _view.columns)
	if new_row == corner_row and new_col == corner_col:
		return not allow_leave
	corner_row = new_row
	corner_col = new_col
	_enter_corner()
	return true


func _enter_current() -> void:
	pos = GridModel.WaterPosition.normalized(_view.grid_logic, pos.i, pos.j, pos.loc, not _view.editor_mode)
	_view.set_gamepad_selected(pos.i, pos.j, pos.loc)
	_view._on_cell_mouse_entered(pos.i, pos.j, pos.loc)


func _enter_corner() -> void:
	_unmark_corner()
	_marked_corner = _view.get_cell_corner(corner_row, corner_col)
	if _marked_corner != null:
		_marked_corner.set_gamepad_cursor(true)
	if _view.mouse_hold_status == E.MouseDragState.Wall \
			or _view.mouse_hold_status == E.MouseDragState.RemoveWall:
		_view._on_cell_corner_mouse_entered(corner_row, corner_col)


func _unmark_corner() -> void:
	if _marked_corner != null and is_instance_valid(_marked_corner):
		_marked_corner.set_gamepad_cursor(false)
	_marked_corner = null


func _release_drag() -> void:
	if is_instance_valid(_view):
		_view.mouse_hold_status = E.MouseDragState.None
		_view.previous_wall_index = []
