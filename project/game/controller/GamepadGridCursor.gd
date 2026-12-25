class_name GamepadGridCursor
extends RefCounted

## Owns gamepad cursor movement, painting, previews, focus hooks, and editor
## extra focusables for a GridView.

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
var _selected_cell: RegularCell = null
var _disabled_brushes: Dictionary = {}
var _starting_up := false
var _lt_pressed := false
var _rt_pressed := false


func _init(view: Node) -> void:
	_view = view


func register_focus_hooks() -> void:
	_view.add_to_group(ControllerManager.FOCUSABLE_GROUP)
	_view.add_to_group(ControllerManager.OPAQUE_GROUP)
	_view.add_to_group(ControllerManager.FIRST_FOCUS_GROUP)
	_view.add_to_group(ControllerManager.CUSTOM_FOCUS_GROUP)
	if not _view.focus_entered.is_connected(on_focus_entered):
		_view.focus_entered.connect(on_focus_entered)
	if not _view.focus_exited.is_connected(on_focus_exited):
		_view.focus_exited.connect(on_focus_exited)


func attach() -> void:
	if not Profile.show_grid_preview_changed.is_connected(_on_show_grid_preview_changed):
		Profile.show_grid_preview_changed.connect(_on_show_grid_preview_changed)
	if not ControllerManager.device_changed.is_connected(_on_device_changed):
		ControllerManager.device_changed.connect(_on_device_changed)


func detach() -> void:
	if Profile.show_grid_preview_changed.is_connected(_on_show_grid_preview_changed):
		Profile.show_grid_preview_changed.disconnect(_on_show_grid_preview_changed)
	if ControllerManager.device_changed.is_connected(_on_device_changed):
		ControllerManager.device_changed.disconnect(_on_device_changed)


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
	match slot:
		Slot.PRIMARY:
			return E.BrushMode.Water
		Slot.SECONDARY:
			return E.BrushMode.NoWater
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


func owns_input() -> bool:
	if not ControllerManager.using_gamepad or _view.disabled or not _view.has_focus():
		return false
	if ControllerManager.has_blocking_modal():
		return false
	return placed


func set_brush_enabled(mode: E.BrushMode, on: bool) -> void:
	if on:
		_disabled_brushes.erase(mode)
	else:
		_disabled_brushes[mode] = true


func is_brush_enabled(mode: E.BrushMode) -> bool:
	return not _disabled_brushes.has(mode)


func on_grid_reset() -> void:
	_selected_cell = null


func begin_startup() -> void:
	_starting_up = true
	_place_startup_indicator()


func finish_startup() -> void:
	_starting_up = false


func reset_position_after_setup() -> void:
	_starting_up = false
	if is_valid():
		pos = GridModel.WaterPosition.normalized(_view.grid_logic, 0, 0, E.Waters.Single, not _view.editor_mode)
	if ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")


func on_brush_mode_changed() -> void:
	# The wall brush walks the corners, which is a different grid.
	if placed:
		place()
		refresh_preview()


func on_corners_rebuilt() -> void:
	if placed and on_corners():
		place()


func on_focus_entered() -> void:
	place()


func on_focus_exited() -> void:
	unplace()
	if _view.Columns.get_child_count() == 0:
		return
	_view.remove_all_preview()
	_view.remove_all_highlights()


func set_selected(i: int, j: int, loc: E.Waters) -> void:
	clear_selected()
	if i >= 0 and i < _view.rows and j >= 0 and j < _view.columns:
		var cell := _view.get_cell(i, j) as RegularCell
		if cell != null:
			cell.set_controller_selected(loc)
			_selected_cell = cell


func clear_selected() -> void:
	if _selected_cell != null and is_instance_valid(_selected_cell):
		_selected_cell.set_controller_selected(E.None)
	_selected_cell = null


func toggle_preview() -> void:
	var next: bool = not Profile.get_option("show_grid_preview")
	Profile.set_option("show_grid_preview", next, true)
	Profile.show_grid_preview_changed.emit(next)
	AudioManager.play_sfx("checkbox_pressed" if next else "checkbox_unpressed")
	refresh_preview()


func refresh_preview() -> void:
	if not placed or on_corners() or _view.Columns.get_child_count() == 0:
		return
	if _view.mouse_hold_status != E.MouseDragState.None or not Profile.get_option("show_grid_preview"):
		_view.remove_all_preview(false)
	else:
		_view._show_preview(pos.i, pos.j, pos.loc)


func drag_endpoint(fallback: Vector2) -> Vector2:
	if ControllerManager.using_gamepad and placed and on_corners():
		return _view.get_global_position_by_index([corner_row, corner_col])
	return fallback


## The board fills the middle of the screen, so measuring from its centre puts
## the hint bars around it in no direction at all. The cell cursor is where the
## player actually is (in viewport coordinates).
func focus_point() -> Vector2:
	if placed and not on_corners():
		var cell = _view.get_cell(pos.i, pos.j)
		if cell != null and is_instance_valid(cell):
			return GamepadNav.control_viewport_center(cell as Control)
	return GamepadNav.control_viewport_center(_view as Control)


## In puzzle mode only HUD buttons are navigated via D-Pad. In editor mode,
## expose the +/- row/column size buttons and all hint editor/visibility buttons.
func extra_focusables() -> Array[Control]:
	if _view.disabled or not _view.editor_mode:
		return []
	var valid: Array[Control] = []
	for container in [_view.EditColumnSize, _view.EditRowSize]:
		GamepadNav.collect_usable_buttons(container, valid)
	for bar in _view.HintBars.values():
		if bar == null or not is_instance_valid(bar) or not bar.visible:
			continue
		for node in bar.find_children("", "Hint", true, false):
			if node is Hint and is_instance_valid(node) and node.visible and not (node as Hint).is_cell_hint:
				GamepadNav.collect_usable_buttons((node as Hint).EditorButtons, valid)
	for row_node in _view.Columns.get_children():
		for cell in row_node.get_children():
			if cell is RegularCell and cell.CellHints != null and cell.CellHints.visible:
				var h := cell.CellHints.get_node_or_null("Hint") as Hint
				if h != null and h.visible:
					GamepadNav.collect_usable_buttons(h.EditorButtons, valid)
	return valid


func place() -> void:
	if not is_valid():
		return
	placed = true
	if on_corners():
		clear_selected()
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
		clear_selected()


## Returns true when the event was ours. Stick movement is routed via
## ControllerManager -> step() so D-Pad stays free for toolbar/HUD buttons.
func handle_input(event: InputEvent) -> bool:
	if not placed or not is_valid() or _view.disabled:
		return false
	if event is InputEventJoypadButton:
		return _handle_button(event as InputEventJoypadButton)
	if event is InputEventJoypadMotion:
		return _handle_trigger(event as InputEventJoypadMotion)
	return false


func step(direction: Vector2i, is_repeat := false) -> void:
	if not placed or not is_valid() or _view.disabled:
		return
	var allow_wrap := not is_repeat
	if direction.x < 0:
		_step_side(E.Side.Left, allow_wrap)
	elif direction.x > 0:
		_step_side(E.Side.Right, allow_wrap)
	elif direction.y < 0:
		_step_side(E.Side.Top, allow_wrap)
	elif direction.y > 0:
		_step_side(E.Side.Bottom, allow_wrap)


func _on_device_changed(_is_gamepad: bool) -> void:
	if _starting_up:
		_place_startup_indicator()


func _on_show_grid_preview_changed(_on: bool) -> void:
	refresh_preview()


func _place_startup_indicator() -> void:
	if not ControllerManager.using_gamepad or not is_valid():
		clear_selected()
		return
	if not on_corners():
		var start_pos := GridModel.WaterPosition.normalized(_view.grid_logic, 0, 0, E.Waters.Single, not _view.editor_mode)
		pos = start_pos
		set_selected(start_pos.i, start_pos.j, start_pos.loc)


func _handle_button(event: InputEventJoypadButton) -> bool:
	var slot := -1
	match event.button_index:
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
		refresh_preview()
	return true


func _handle_trigger(event: InputEventJoypadMotion) -> bool:
	if event.axis == JOY_AXIS_TRIGGER_RIGHT:
		return _handle_trigger_axis(event.axis_value, true)
	if event.axis == JOY_AXIS_TRIGGER_LEFT:
		return _handle_trigger_axis(event.axis_value, false)
	return false


func _handle_trigger_axis(value: float, is_right: bool) -> bool:
	var was_pressed := _rt_pressed if is_right else _lt_pressed
	if not was_pressed and value >= TRIGGER_PRESS:
		if is_right:
			_rt_pressed = true
		else:
			_lt_pressed = true
		_handle_slot_press(Slot.PRIMARY if is_right else Slot.SECONDARY)
		return true
	if was_pressed and value <= TRIGGER_RELEASE:
		if is_right:
			_rt_pressed = false
		else:
			_lt_pressed = false
		_release_drag()
		refresh_preview()
		return true
	return false


func _handle_slot_press(slot: Slot) -> void:
	if ControllerManager.is_primary_inverted():
		if slot == Slot.PRIMARY:
			slot = Slot.SECONDARY
		elif slot == Slot.SECONDARY:
			slot = Slot.PRIMARY
	if on_corners():
		if slot == Slot.PRIMARY:
			_view.cell_corner_pressed_main_button(corner_row, corner_col)
		elif slot == Slot.SECONDARY:
			_view.cell_corner_pressed_second_button(corner_row, corner_col)
		_refresh_corner_visual()
		return
	var brush := resolve_brush(_view.brush_mode, slot, _view.editor_mode)
	if brush == NO_ACTION:
		return
	if brush == EDITOR_REMOVE:
		_view.cell_remove_in_editor(pos.i, pos.j, pos.loc)
		refresh_preview()
		return
	if not is_brush_enabled(brush as E.BrushMode):
		return
	_view.cell_pressed_main_button(pos.i, pos.j, pos.loc, brush)
	refresh_preview()


func _step_side(side: E.Side, allow_wrap: bool) -> void:
	var d := E.side_to_vec(side)
	if on_corners():
		_step_corner(d.x, d.y)
		return
	var wraps: bool = allow_wrap and not _view.editor_mode
	var skip_half_blocks: bool = not _view.editor_mode
	var next := pos.step(_view.grid_logic, side, wraps, skip_half_blocks)
	if next == null:
		return
	# Stop active drag-painting only when actually wrapping across a grid seam,
	# not when stepping between two halves of the same diagonal cell on an edge.
	var stayed_in_cell_diag: bool = (
		next.i == pos.i
		and next.j == pos.j
		and pos.loc != E.Waters.Single
		and not E.corner_is_side(pos.loc as E.Corner, side)
	)
	var crossed_seam: bool = wraps and not stayed_in_cell_diag and (
		pos.i + d.x < 0 or pos.i + d.x >= _view.rows
		or pos.j + d.y < 0 or pos.j + d.y >= _view.columns
	)
	if crossed_seam and not next.equals(pos):
		_release_drag()
	pos = next
	_enter_current()


func _step_corner(d_row: int, d_col: int) -> void:
	var new_row := clampi(corner_row + d_row, 0, _view.rows)
	var new_col := clampi(corner_col + d_col, 0, _view.columns)
	if new_row == corner_row and new_col == corner_col:
		return
	corner_row = new_row
	corner_col = new_col
	_enter_corner()


func _enter_current() -> void:
	pos = GridModel.WaterPosition.normalized(_view.grid_logic, pos.i, pos.j, pos.loc, not _view.editor_mode)
	set_selected(pos.i, pos.j, pos.loc)
	_view._on_cell_mouse_entered(pos.i, pos.j, pos.loc)


func _refresh_corner_visual() -> void:
	if _marked_corner != null and is_instance_valid(_marked_corner):
		_marked_corner.set_gamepad_cursor(true, _view.mouse_hold_status)


func _enter_corner() -> void:
	_unmark_corner()
	_marked_corner = _view.get_cell_corner(corner_row, corner_col)
	_refresh_corner_visual()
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
		_refresh_corner_visual()
