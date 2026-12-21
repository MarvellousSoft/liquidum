class_name GridView
extends Control


signal updated
signal mistake_made()
signal updated_size

const FEEDBACK_DELAY = 0.12
const STARTUP_MAX_DELAY = 0.1
const MAX_STARTUP_TIME = 2.8
const REGULAR_CELL = preload("res://game/level/cells/RegularCell.tscn")
const CELL_CORNER = preload("res://game/level/cells/CellCorner.tscn")
const PREVIEW_DRAG_COLORS = {
	"adding": Color("#61fc89df"),
	"removing": Color("#ff6464df"),
}
const MIN_GRID_R = 1
const MAX_GRID_R = 10
const MIN_GRID_C = 1
const MAX_GRID_C = 10
# Maybe make this customisable later
const BRUSH_KEYS := {
	KEY_W: E.BrushMode.Water,
	KEY_X: E.BrushMode.NoWater,
	KEY_B: E.BrushMode.Boat,
	KEY_N: E.BrushMode.NoBoat,
}

@onready var GridCont = $CenterContainer/GridContainer
@onready var Columns = $CenterContainer/GridContainer/Columns
@onready var HintBars = {
	"top": %HintBarTop,
	"left": %HintBarLeft,
	"bottom": %HintBarBottom,
	"right": %HintBarRight,
}
@onready var CellCornerGrid = $CellCornerGrid
@onready var DragPreview = $DragPreviewCanvas/DragPreviewLine
@onready var EditColumnSize = %EditColumnSize
@onready var EditRowSize = %EditRowSize
@onready var SizePanel = %SizePanel
@onready var GridSizeLabel = %GridSizeLabel
@onready var AnimPlayer = $AnimationPlayer
@onready var LongTouchTimer: Timer = $LongTouchTimer

var disabled = false
var brush_mode : E.BrushMode = E.BrushMode.Water
var grid_logic : GridModel
var rows : int
var columns : int
var mouse_hold_status : E.MouseDragState = E.MouseDragState.None
var previous_wall_index := []
var editor_mode := false
var wall_brush_active := false
var last_cell_entered = null
var last_cell_entered_waters := E.Waters.Single
var current_brush_override := 0
var pending_long_touch := Vector3i(-1, -1, -1)
var is_long_touching := false

var gamepad_cursor: GamepadGridCursor = null
var _gamepad_hints: Array[Control] = []
var _disabled_brushes: Dictionary = {}
var _selected_cell: RegularCell = null
var _starting_up := false

func _ready():
	reset()
	gamepad_cursor = GamepadGridCursor.new(self)
	add_to_group(ControllerManager.FOCUSABLE_GROUP)
	add_to_group(ControllerManager.OPAQUE_GROUP)
	add_to_group(ControllerManager.FIRST_FOCUS_GROUP)
	focus_entered.connect(_on_gamepad_focus_entered)
	focus_exited.connect(_on_gamepad_focus_exited)

func _enter_tree() -> void:
	Profile.line_info_changed.connect(_on_line_info_changed)
	Profile.cell_hint_info_changed.connect(update)
	Profile.show_grid_preview_changed.connect(_on_show_grid_preview_changed)
	ControllerManager.device_changed.connect(_on_gamepad_device_changed)

func _exit_tree() -> void:
	Profile.line_info_changed.disconnect(_on_line_info_changed)
	Profile.cell_hint_info_changed.disconnect(update)
	Profile.show_grid_preview_changed.disconnect(_on_show_grid_preview_changed)
	if ControllerManager.device_changed.is_connected(_on_gamepad_device_changed):
		ControllerManager.device_changed.disconnect(_on_gamepad_device_changed)


func _on_gamepad_device_changed(_is_gamepad: bool) -> void:
	if _starting_up:
		_place_startup_indicator()


func _place_startup_indicator() -> void:
	if not ControllerManager.using_gamepad or grid_logic == null or rows <= 0 or columns <= 0:
		clear_gamepad_selected()
		return
	if gamepad_cursor != null and not gamepad_cursor.on_corners():
		var start_pos := GridModel.WaterPosition.normalized(grid_logic, 0, 0, E.Waters.Single, not editor_mode)
		gamepad_cursor.pos = start_pos
		set_gamepad_selected(start_pos.i, start_pos.j, start_pos.loc)


func _on_show_grid_preview_changed(_on: bool) -> void:
	refresh_gamepad_preview()


func _on_gamepad_focus_entered() -> void:
	if gamepad_cursor != null:
		gamepad_cursor.place()


func _on_gamepad_focus_exited() -> void:
	if gamepad_cursor != null:
		gamepad_cursor.unplace()
	if Columns.get_child_count() == 0:
		return
	remove_all_preview()
	remove_all_highlights()


func set_brush_enabled(mode: E.BrushMode, on: bool) -> void:
	if on:
		_disabled_brushes.erase(mode)
	else:
		_disabled_brushes[mode] = true


func is_brush_enabled(mode: E.BrushMode) -> bool:
	return not _disabled_brushes.has(mode)


func set_gamepad_selected(i: int, j: int, loc: E.Waters) -> void:
	if _selected_cell != null and is_instance_valid(_selected_cell):
		_selected_cell.set_controller_selected(E.None)
	_selected_cell = null
	if i >= 0 and i < rows and j >= 0 and j < columns:
		var cell := get_cell(i, j) as RegularCell
		if cell != null:
			cell.set_controller_selected(loc)
			_selected_cell = cell


func clear_gamepad_selected() -> void:
	if _selected_cell != null and is_instance_valid(_selected_cell):
		_selected_cell.set_controller_selected(E.None)
	_selected_cell = null


func toggle_gamepad_preview() -> void:
	var next: bool = not Profile.get_option("show_grid_preview")
	Profile.set_option("show_grid_preview", next, true)
	Profile.show_grid_preview_changed.emit(next)
	AudioManager.play_sfx("checkbox_pressed" if next else "checkbox_unpressed")
	refresh_gamepad_preview()


func refresh_gamepad_preview() -> void:
	if gamepad_cursor == null or not gamepad_cursor.placed or gamepad_cursor.on_corners():
		return
	if Columns.get_child_count() == 0:
		return
	if mouse_hold_status != E.MouseDragState.None or not Profile.get_option("show_grid_preview"):
		remove_all_preview(false)
	else:
		_show_preview(gamepad_cursor.pos.i, gamepad_cursor.pos.j, gamepad_cursor.pos.loc)


## The board fills the middle of the screen, so measuring from its centre puts
## the hint bars around it in no direction at all. The cell cursor is where the
## player actually is (in viewport coordinates).
func gamepad_focus_point() -> Vector2:
	if gamepad_cursor != null and gamepad_cursor.placed and not gamepad_cursor.on_corners():
		var cell = get_cell(gamepad_cursor.row, gamepad_cursor.col)
		if cell != null and is_instance_valid(cell):
			return (cell.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, cell.size)).get_center()
	return (get_global_transform_with_canvas() * Rect2(Vector2.ZERO, size)).get_center()


## In puzzle mode only HUD buttons are navigated via D-Pad. In editor mode,
## expose the +/- row/column size buttons and all hint editor/visibility buttons.
func gamepad_extra_focusables() -> Array[Control]:
	if disabled or not editor_mode:
		return []
	var valid: Array[Control] = []
	for container in [EditColumnSize, EditRowSize]:
		if container != null and is_instance_valid(container) and container.visible:
			for child in container.get_children():
				if child is BaseButton and (child as BaseButton).visible and not (child as BaseButton).disabled:
					valid.append(child as Control)
	for bar in HintBars.values():
		if bar == null or not is_instance_valid(bar) or not bar.visible:
			continue
		for node in bar.find_children("", "Hint", true, false):
			if node is Hint and is_instance_valid(node) and node.visible and not (node as Hint).is_cell_hint:
				var eb: Control = (node as Hint).EditorButtons
				if eb != null and eb.visible:
					for btn in eb.get_children():
						if btn is BaseButton and (btn as BaseButton).visible and not (btn as BaseButton).disabled:
							valid.append(btn as Control)
	for row_node in Columns.get_children():
		for cell in row_node.get_children():
			if cell is RegularCell and cell.CellHints != null and cell.CellHints.visible:
				var h := cell.CellHints.get_node_or_null("Hint") as Hint
				if h != null and h.visible and h.EditorButtons != null and h.EditorButtons.visible:
					for btn in h.EditorButtons.get_children():
						if btn is BaseButton and (btn as BaseButton).visible and not (btn as BaseButton).disabled:
							valid.append(btn as Control)
	return valid


func gamepad_can_focus() -> bool:
	return not disabled


## A held direction stops at the edge; wrapping stays a fresh press from the edge.
func gamepad_step(direction: Vector2i, is_repeat := false) -> bool:
	if not gamepad_owns_input():
		return false
	gamepad_cursor.step(direction, is_repeat)
	return true


func gamepad_owns_input() -> bool:
	if not ControllerManager.using_gamepad or disabled or not has_focus():
		return false
	return gamepad_cursor != null and gamepad_cursor.placed

func _process(_dt):
	update_drag_preview()

func _input(event: InputEvent) -> void:
	if gamepad_owns_input() and gamepad_cursor.handle_input(event):
		accept_event()
		return
	if not disabled and current_brush_override != 0 and not Input.is_key_pressed(current_brush_override):
		mouse_hold_status = E.MouseDragState.None
		current_brush_override = 0
	if event is InputEventMouseButton:
		if not event.pressed:
			is_long_touching = false
			mouse_hold_status = E.MouseDragState.None
			previous_wall_index = []
			if Global.is_mobile:
				# Remove highlight
				highlight_grid(-1, -1)
	elif not disabled and grid_logic and event.is_action_pressed(&"undo"):
		grid_logic.undo()
		update()
		refresh_gamepad_preview()
	elif not disabled and grid_logic and event.is_action_pressed(&"redo"):
		grid_logic.redo()
		update()
		refresh_gamepad_preview()
	if not disabled and current_brush_override == 0 and last_cell_entered != null and event is InputEventKey and event.is_pressed() and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		var cell = last_cell_entered
		var key := (event as InputEventKey).keycode
		if BRUSH_KEYS.has(key):
			cell_pressed_main_button(cell.row, cell.column, last_cell_entered_waters, BRUSH_KEYS[key])
			current_brush_override = key
			accept_event()

func reset() -> void:
	_gamepad_hints.clear()
	_selected_cell = null
	for child in Columns.get_children():
		Columns.remove_child(child)
		child.queue_free()
	for child in CellCornerGrid.get_children():
		CellCornerGrid.remove_child(child)
		child.queue_free()

func _on_invalid_place() -> void:
	mistake_made.emit()

# If fast_startup, don't do an animation in the beginning
func setup(grid_logic_: GridModel, fast_startup := false) -> void:
	if grid_logic:
		grid_logic.invalid_place_allowed.disconnect(_on_invalid_place)
	grid_logic = grid_logic_
	grid_logic.invalid_place_allowed.connect(_on_invalid_place)
	editor_mode = grid_logic.editor_mode()
	rows = grid_logic.rows()
	columns = grid_logic.cols()
	for node in [EditColumnSize, EditRowSize]:
		node.visible = editor_mode
	reset()
	for i in rows:
		var new_row = HBoxContainer.new()
		new_row.add_theme_constant_override("separation", 0)
		Columns.add_child(new_row)
		for j in columns:
			var cell_data = grid_logic.get_cell(i, j)
			create_cell(new_row, cell_data, i, j, fast_startup)
	
	GridSizeLabel.text = "%dx%d" % [rows, columns]
	setup_hints(fast_startup)
	setup_cell_corners()
	update()
	if not editor_mode and not fast_startup:
		_starting_up = true
		disable()
		_place_startup_indicator()
		await get_tree().create_timer(get_grid_delay(rows, columns)).timeout
		if not is_instance_valid(self):
			return
		AnimPlayer.play("startup")
		_starting_up = false
		enable()
		if ControllerManager.using_gamepad:
			ControllerManager.call_deferred(&"reset_focus_memory")
	else:
		_starting_up = false
		SizePanel.modulate.a = 1.0
		if gamepad_cursor != null and grid_logic != null and rows > 0 and columns > 0:
			gamepad_cursor.pos = GridModel.WaterPosition.normalized(grid_logic, 0, 0, E.Waters.Single, not editor_mode)
		if ControllerManager.using_gamepad:
			ControllerManager.call_deferred(&"reset_focus_memory")

func _inner_get_hints(hints: Array[GridModel.LineHint], count_water: Callable, count_boat: Callable) -> Array[GridModel.LineHint]:
	var ret: Array[GridModel.LineHint] = []
	var info: Profile.LineInfo = Profile.get_option("line_info")
	if info == Profile.LineInfo.None or editor_mode:
		return ret
	for i in hints.size():
		var h := GridModel.LineHint.new()
		h.water_count = count_water.call(i)
		h.boat_count = count_boat.call(i)
		if info == Profile.LineInfo.ShowMissing:
			if hints[i].water_count == -1.0 or hints[i].water_alt_text != "":
				h.water_count = -1.0
			else:
				h.water_count = hints[i].water_count - h.water_count
			if hints[i].boat_count == -1 or hints[i].boat_alt_text != "":
				h.boat_count = -1
			else:
				h.boat_count = hints[i].boat_count - h.boat_count
		if h.boat_count == 0:
			h.boat_count = -1 # Hide 0 boats since it's ugly and we try to avoid it
		ret.append(h)
	return ret

func get_bottom_hints() -> Array[GridModel.LineHint]:
	return _inner_get_hints(grid_logic.col_hints(), grid_logic.count_water_col, grid_logic.count_boat_col)

func get_right_hints() -> Array[GridModel.LineHint]:
	return _inner_get_hints(grid_logic.row_hints(), grid_logic.count_water_row, grid_logic.count_boat_row)

#Assumes grid_logic is already setup
func setup_hints(fast_startup: bool) -> void:
	assert(grid_logic, "Grid Logic not properly set to setup grid hints")
	HintBars.top.setup(self, grid_logic.col_hints(), editor_mode)
	HintBars.left.setup(self, grid_logic.row_hints(), editor_mode)
	HintBars.bottom.setup(self, get_bottom_hints(), false, true)
	HintBars.right.setup(self, get_right_hints(), false, true)
	var delay = get_grid_delay(rows, columns)
	HintBars.left.startup(editor_mode, delay + STARTUP_MAX_DELAY, fast_startup)
	HintBars.top.startup(editor_mode, delay + STARTUP_MAX_DELAY*2, fast_startup)
	HintBars.bottom.startup(editor_mode, delay + STARTUP_MAX_DELAY, fast_startup)
	HintBars.right.startup(editor_mode, delay + STARTUP_MAX_DELAY*2, fast_startup)
	_gamepad_hints.clear()
	for bar in HintBars.values():
		for node in bar.find_children("", "Hint", true, false):
			if node is Hint and not (node as Hint).is_cell_hint:
				_gamepad_hints.append(node)


func setup_cell_corners() -> void:
	await get_tree().process_frame
	for child in CellCornerGrid.get_children():
		CellCornerGrid.remove_child(child)
		child.queue_free()
	var sample_cell = get_cell(0,0)
	var sample_corner = CELL_CORNER.instantiate()
	CellCornerGrid.columns = columns + 1
	CellCornerGrid.global_position = sample_cell.global_position
	CellCornerGrid.position.x -= sample_corner.size.x/2
	CellCornerGrid.position.y -= sample_corner.size.y/2
	CellCornerGrid.add_theme_constant_override("h_separation", sample_cell.size.x - sample_corner.size.x)
	CellCornerGrid.add_theme_constant_override("v_separation", sample_cell.size.y - sample_corner.size.y)
	for i in rows + 1:
		for j in columns + 1:
			var corner = CELL_CORNER.instantiate()
			CellCornerGrid.add_child(corner)
			corner.setup(i, j)
			corner.pressed_main_button.connect(_on_cell_corner_pressed_button.bind(true))
			corner.pressed_second_button.connect(_on_cell_corner_pressed_button.bind(false))
			corner.mouse_entered_button.connect(_on_cell_corner_mouse_entered)
	
	if not wall_brush_active:
		disable_wall_editor()
	else:
		enable_wall_editor()


func enable() -> void:
	_starting_up = false
	disabled = false
	for i in rows:
		for j in columns:
			get_cell(i, j).enable()


func disable() -> void:
	disabled = true
	mouse_hold_status = E.MouseDragState.None
	# Keeping the ring on a board that ignores input would trap the gamepad.
	if has_focus():
		release_focus()
	for i in rows:
		for j in columns:
			get_cell(i, j).disable()


func get_cell_corner(i: int, j: int) -> Node:
	var idx := i * (columns + 1) + j
	if idx < 0 or idx >= CellCornerGrid.get_child_count():
		return null
	return CellCornerGrid.get_child(idx)


func get_grid_size() -> Vector2:
	return GridCont.size


func apply_strategies(strategies: Array, flush_undo := true, do_emit_signal := true, once := false) -> void:
	grid_logic.force_editor_mode(true)
	SolverModel.new().apply_strategies(grid_logic, strategies, flush_undo, once)
	grid_logic.force_editor_mode(false)
	update(do_emit_signal)


func full_solve(strategies: Array, flush_undo := true, do_emit_signal := true) -> SolverModel.SolveResult:
	grid_logic.force_editor_mode(true)
	var result := SolverModel.new().full_solve(grid_logic, strategies, func(): return false, flush_undo)
	grid_logic.force_editor_mode(false)
	update(do_emit_signal)
	return result


func set_brush_mode(mode : E.BrushMode) -> void:
	brush_mode = mode
	if mode == E.BrushMode.Wall:
		wall_brush_active = true
		enable_wall_editor()
	else:
		wall_brush_active = false
		disable_wall_editor()
	# The wall brush walks the corners, which is a different grid.
	if gamepad_cursor != null and gamepad_cursor.placed:
		gamepad_cursor.place()
		refresh_gamepad_preview()


func get_expected_waters() -> float:
	return grid_logic.get_expected_waters()


func get_expected_boats() -> int:
	return grid_logic.get_expected_boats()

#Assumes the expected waters is >= 0
func get_missing_waters() -> float:
	return grid_logic.get_expected_waters() - grid_logic.count_waters()


func get_missing_boats() -> int:
	return grid_logic.get_expected_boats() - grid_logic.count_boats()


func get_grid_delay(r : int, c : int) -> float:
	return min(r*c*STARTUP_MAX_DELAY, MAX_STARTUP_TIME)


func get_cell_delay(r : int, c : int) -> float:
	return get_grid_delay(r, c)/float(r*c)


func create_cell(new_row : Node, cell_data : GridImpl.CellModel, n : int, m : int, fast_startup : bool) -> Cell:
	var cell = REGULAR_CELL.instantiate()
	new_row.add_child(cell)

	cell.setup(self, cell_data, n, m, editor_mode, get_cell_delay(rows, columns), fast_startup)
	
	cell.pressed_main_button.connect(_on_cell_pressed_button.bind(MOUSE_BUTTON_LEFT))
	cell.pressed_second_button.connect(_on_cell_pressed_button.bind(MOUSE_BUTTON_RIGHT))
	cell.pressed_middle_button.connect(_on_cell_pressed_button.bind(MOUSE_BUTTON_MIDDLE))
	cell.released_main_button.connect(_on_cell_released_main_button)
	cell.override_mouse_entered.connect(_on_cell_mouse_entered)
	cell.block_entered.connect(_on_block_mouse_entered)
	
	return cell


func update(do_emit_signal := true, fast_update := false) -> void:
	if grid_logic.rows() != rows or grid_logic.cols() != columns:
		setup(grid_logic)
	else:
		update_walls()
		update_visuals(fast_update)
		update_hints()
	if do_emit_signal:
		updated.emit()


func is_level_finished() -> bool:
	return grid_logic.is_equal_solution()


func update_walls() -> void:
	for i in rows:
		for j in columns:
			var cell_data := grid_logic.get_cell(i, j)
			var cell := get_cell(i, j) as Cell
			cell.copy_data(cell_data)


func update_visuals(fast_update := false) -> void:
	for i in rows:
		for j in columns:
			var cell_data := grid_logic.get_cell(i, j)
			var cell := get_cell(i, j) as Cell
			if cell_data.water_full():
				cell.remove_nowater()
				cell.remove_noboat()
				cell.set_boat(false)
				cell.set_water(E.Single, true)
			elif cell_data.nowater_full():
				cell.remove_water()
				cell.remove_noboat()
				cell.set_boat(false)
				cell.set_nowater(E.Single, true)
			elif cell_data.noboat_full():
				cell.remove_water()
				cell.remove_nowater()
				cell.set_boat(false)
				cell.set_noboat(E.Single, true)
			elif cell_data.noboatwater_full():
				cell.remove_water()
				cell.set_boat(false)
				cell.set_noboat(E.Single, true)
				cell.set_nowater(E.Single, true)
			elif cell_data.has_boat():
				cell.remove_water()
				cell.remove_nowater()
				cell.remove_noboat()
				cell.set_boat(true)
			elif cell_data.nothing_full():
				cell.remove_water()
				cell.remove_nowater()
				cell.remove_noboat()
				cell.set_boat(false)
			else:
				for corner in E.Corner.values():
					cell.set_water(corner, cell_data.water_at(corner))
					cell.set_nowater(corner, cell_data.nowater_at(corner))
					cell.set_noboat(corner, cell_data.noboat_at(corner))
			if fast_update:
				cell.fast_update_waters()

# get_status is null or Callable
func _inner_update_hint(hints: Array[GridModel.LineHint], bar: HintBar, get_status: Callable) -> void:
	for i in hints.size():
		for hint_type in [E.HintContent.Water, E.HintContent.Boat]:
			var hint: Hint = bar.get_hint(i, hint_type == E.HintContent.Boat)
			if hint:
				var val := float(hints[i].boat_count) if hint_type == E.HintContent.Boat else hints[i].water_count
				hint.set_value(val)
				hint.set_alt_text(hints[i].boat_alt_text if hint_type == E.HintContent.Boat else hints[i].water_alt_text)
				hint.set_hint_type(hints[i].boat_count_type if hint_type == E.HintContent.Boat else hints[i].water_count_type)
				hint.set_status(get_status.call(i, hint_type))


func _inner_row_status(i: int, content: E.HintContent, incomplete_info := false) -> E.HintStatus:
	var hint_i := grid_logic.row_hints()[i]
	var alt_text := hint_i.boat_alt_text if content == E.HintContent.Boat else hint_i.water_alt_text
	if editor_mode or alt_text != "":
		return E.HintStatus.Normal
	# If the other side is ? we should never be green
	if incomplete_info and not Profile.get_option("progress_on_unknown"):
		var val := float(hint_i.boat_count) if content == E.HintContent.Boat else hint_i.water_count
		if val == -1:
			return E.HintStatus.Normal
	return grid_logic.get_row_hint_status(i, content)


func _inner_col_status(j: int, content: E.HintContent, incomplete_info := false) -> E.HintStatus:
	var hint_j := grid_logic.col_hints()[j]
	var alt_text := hint_j.boat_alt_text if content == E.HintContent.Boat else hint_j.water_alt_text
	if editor_mode or alt_text != "":
		return E.HintStatus.Normal
	# If the other side is ? we should never be green
	if incomplete_info and not Profile.get_option("progress_on_unknown"):
		var val := float(hint_j.boat_count) if content == E.HintContent.Boat else hint_j.water_count
		if val == -1:
			return E.HintStatus.Normal
	return grid_logic.get_col_hint_status(j, content)


func update_hints() -> void:
	_inner_update_hint(grid_logic.row_hints(), HintBars.left, _inner_row_status.bind(false))
	_inner_update_hint(grid_logic.col_hints(), HintBars.top, _inner_col_status.bind(false))
	_inner_update_hint(get_bottom_hints(), HintBars.bottom, _inner_col_status.bind(true))
	_inner_update_hint(get_right_hints(), HintBars.right, _inner_row_status.bind(true))


func set_counters_visibility(row: Array[int], col: Array[int]) -> void:
	HintBars.left.set_visibility(row)
	HintBars.top.set_visibility(col)


func get_cell(i: int, j: int) -> Node:
	return Columns.get_child(i).get_child(j)


func col_hints_should_be_visible() -> Array[int]:
	return HintBars.top.should_be_visible()


func row_hints_should_be_visible() -> Array[int]:
	return HintBars.left.should_be_visible()


func _connections_down(i: int, j: int, corner: E.Waters) -> Array[int]:
	var conns: Array[int] = []
	var single := (corner == E.Waters.Single)
	# Check down
	if !grid_logic.wall_at(i, j, E.Side.Bottom) and (single or !E.corner_is_top(corner as E.Corner)):
		conns.append(j)
	# Check down right
	if !grid_logic.wall_at(i, j, E.Side.Right) and (single or !E.corner_is_left(corner as E.Corner)):
		var jr := j + 1
		while true:
			var c := grid_logic.get_cell(i, jr)
			if !c.wall_at(E.Walls.IncDiag) and !c.wall_at(E.Walls.Bottom):
				conns.append(jr)
			if c.cell_type() == E.CellType.Single and not c.wall_at(E.Walls.Right):
				jr += 1
			else:
				break
	# Check down left
	if !grid_logic.wall_at(i, j, E.Side.Left) and (single or E.corner_is_left(corner as E.Corner)):
		var jl := j - 1
		while true:
			var c := grid_logic.get_cell(i, jl)
			if !c.wall_at(E.Walls.DecDiag) and !c.wall_at(E.Walls.Bottom):
				conns.append(jl)
			if c.cell_type() == E.CellType.Single and not c.wall_at(E.Walls.Left):
				jl -= 1
			else:
				break
	return conns

func _connections_up(i: int, j: int, corner: E.Waters) -> Array[int]:
	var conns: Array[int] = []
	var single := (corner == E.Waters.Single)
	# Check down
	if !grid_logic.wall_at(i, j, E.Side.Top) and (single or E.corner_is_top(corner as E.Corner)):
		conns.append(j)
	# Check up right
	if !grid_logic.wall_at(i, j, E.Side.Right) and (single or !E.corner_is_left(corner as E.Corner)):
		var jr := j + 1
		while true:
			var c := grid_logic.get_cell(i, jr)
			if !c.wall_at(E.Walls.DecDiag) and !c.wall_at(E.Walls.Top):
				conns.append(jr)
			if c.cell_type() == E.CellType.Single and not c.wall_at(E.Walls.Right):
				jr += 1
			else:
				break
	# Check up left
	if !grid_logic.wall_at(i, j, E.Side.Left) and (single or E.corner_is_left(corner as E.Corner)):
		var jl := j - 1
		while true:
			var c := grid_logic.get_cell(i, jl)
			if !c.wall_at(E.Walls.IncDiag) and !c.wall_at(E.Walls.Top):
				conns.append(jl)
			if c.cell_type() == E.CellType.Single and not c.wall_at(E.Walls.Left):
				jl -= 1
			else:
				break
	return conns

func can_increase_water(i: int, j: int, corner: E.Waters) -> bool:
	var conns := _connections_down(i, j, corner)
	for dj in conns:
		var any := [E.Waters.Single, E.Waters.TopLeft, E.Waters.TopRight].any(func(c):
			return get_cell(i + 1, dj).get_corner_water_level(c) >= 1.0)
		if not any:
			return false
	return true


func can_decrease_water(i : int, j : int, corner : E.Waters):
	var conns := _connections_up(i, j, corner)
	for dj in conns:
		for c in [E.Waters.Single, E.Waters.BottomLeft, E.Waters.BottomRight]:
			if get_cell(i - 1, dj).get_corner_water_level(c) > 0.0:
				return false
	return true


func is_at_surface(i: int, j: int, corner: E.Waters) -> bool:
	var conns := _connections_up(i, j, corner)
	for dj in conns:
		for c in [E.Waters.Single, E.Waters.BottomLeft, E.Waters.BottomRight]:
			if get_cell(i - 1, dj).get_water_flag(c):
				return false
	return true


func play_water_sound() -> void:
	AudioManager.play_sfx("splash" + str(randi()%4 + 1))


func generic_error() -> void:
	for i in rows:
		for j in columns:
			highlight_error(i, j, E.Waters.Single, false)
	AudioManager.play_sfx("error")


func highlight_error(i: int, j: int, which: E.Waters, play_sfx := true) -> void:
	mouse_hold_status = E.MouseDragState.None
	var cell = get_cell(i, j)
	cell.play_error(which)
	if play_sfx:
		AudioManager.play_sfx("error")
	mistake_made.emit()


func enable_wall_editor():
	for corner in CellCornerGrid.get_children():
		corner.enable()


func disable_wall_editor():
	for corner in CellCornerGrid.get_children():
		corner.disable()


func cell_corners_error(i1, j1, i2, j2) -> void:
	CellCornerGrid.get_child(i1*(columns+1) + j1).error()
	CellCornerGrid.get_child(i2*(columns+1) + j2).error()


#Implementation assumes you have at least one cell at grid
func get_global_position_by_index(index : Array) -> Vector2:
	var sample_cell = get_cell(0,0)
	var pos = Columns.global_position
	pos.x += index[1]*sample_cell.size.x * scale.x
	pos.y += index[0]*sample_cell.size.y * scale.y
	return pos


func update_drag_preview() -> void:
	var endpoint := get_global_mouse_position()
	if ControllerManager.using_gamepad and gamepad_cursor != null and gamepad_cursor.placed and gamepad_cursor.on_corners():
		endpoint = get_global_position_by_index([gamepad_cursor.corner_row, gamepad_cursor.corner_col])
	if previous_wall_index and mouse_hold_status == E.MouseDragState.Wall:
		DragPreview.default_color = PREVIEW_DRAG_COLORS.adding
		DragPreview.points = [get_global_position_by_index(previous_wall_index), endpoint]
	elif previous_wall_index and mouse_hold_status == E.MouseDragState.RemoveWall:
		DragPreview.default_color = PREVIEW_DRAG_COLORS.removing
		DragPreview.points = [get_global_position_by_index(previous_wall_index), endpoint]
	else:
		DragPreview.points = []


func remove_all_highlights():
	highlight_grid(-1, -1)


func highlight_grid(p_i : int, p_j : int) -> void:
	if Columns.get_child_count() < rows:
		return
	var oi := p_i
	var oj := p_j
	if not Profile.get_option("highlight_grid"):
		# basically removes highlight instead
		p_i = -1
		p_j = -1
	var has_hint: bool = oi >= 0 and oj >= 0 and oi < rows and oj < columns and grid_logic != null and grid_logic.get_cell(oi, oj).hints() != null and Profile.get_option("highlight_cellhint") and not grid_logic.rule_variants().has(GridModel.RuleVariant.Pools)
	for i in rows:
		for j in columns:
			var c := get_cell(i, j)
			c.set_highlight(i == p_i or j == p_j)
			if has_hint and oi >= 0 and oj >= 0:
				if absi(j - oj) <= 1 and absi(i - oi) <= 1:
					c.highlight_cellhint()
	HintBars.left.highlight_hints(p_i)
	HintBars.top.highlight_hints(p_j)
	HintBars.right.highlight_hints(p_i)
	HintBars.bottom.highlight_hints(p_j)


func show_boat_preview(p_i : int, p_j : int) -> void:
	remove_all_preview(false)
	if not Profile.get_option("show_grid_preview"):
		return
	var grid_cell := get_cell(p_i, p_j)
	if grid_logic.get_cell(p_i, p_j).boat_possible(false) and not grid_cell.has_boat():
		grid_cell.set_boat_preview(true)
		var affected_cells = grid_logic.get_cell(p_i, p_j).boat_would_flood_which()
		for cell_data in affected_cells:
			var cell = get_cell(cell_data.i, cell_data.j)
			cell.set_water_preview(cell_data.loc, true)


func show_preview(p_i : int, p_j : int, which : E.Waters) -> void:
	remove_all_preview(false)
	if not Profile.get_option("show_grid_preview"):
		return
	var corner := which as E.Corner if which != E.Waters.Single else E.Corner.TopLeft
	var affected_cells = grid_logic.get_cell(p_i, p_j).water_would_flood_which(corner)
	for cell_data in affected_cells:
		var cell = get_cell(cell_data.i, cell_data.j)
		cell.set_water_preview(cell_data.loc, true)


func remove_all_preview(out := true) -> void:
	if out:
		last_cell_entered = null
	if Columns.get_child_count() < rows:
		return
	for i in rows:
		for j in columns:
			get_cell(i, j).remove_all_preview()


func highlight_row(idx: int) -> void:
	for bar in [HintBars.left, HintBars.right]:
		bar.highlight_hints(idx)
	for j in columns:
		get_cell(idx, j).set_highlight(true)


func highlight_column(idx: int) -> void:
	for bar in [HintBars.top, HintBars.bottom]:
		bar.highlight_hints(idx)
	for i in rows:
		get_cell(i, idx).set_highlight(true)


func check_for_feedback(i: int, j: int, prev_status: PreviousStatus) -> void:
	for i2 in rows:
		var feedback := grid_logic.row_hints()[i2].water_count != -1 and\
		  prev_status.row_waters[i2] != E.HintStatus.Satisfied and\
		  _inner_row_status(i2, E.HintContent.Water) == E.HintStatus.Satisfied
		feedback = feedback or (grid_logic.row_hints()[i2].boat_count != -1 and\
		  prev_status.row_boats[i2] != E.HintStatus.Satisfied and\
		  _inner_row_status(i2, E.HintContent.Boat) == E.HintStatus.Satisfied)
		if feedback:
			start_row_feedback(i2, j)
	for j2 in columns:
		var feedback := grid_logic.col_hints()[j2].water_count != -1 and\
		  prev_status.col_waters[j2] != E.HintStatus.Satisfied and\
		  _inner_col_status(j2, E.HintContent.Water) == E.HintStatus.Satisfied
		feedback = feedback or (grid_logic.col_hints()[j2].boat_count != -1 and\
		  prev_status.col_boats[j2] != E.HintStatus.Satisfied and\
		  _inner_col_status(j2, E.HintContent.Boat) == E.HintStatus.Satisfied)
		if feedback:
			start_col_feedback(i, j2)


func start_row_feedback(i, j):
	AudioManager.play_sfx("complete_feedback")
	var idx = 0
	get_cell(i, j).play_feedback_animation()
	while true:
		idx += 1
		await get_tree().create_timer(FEEDBACK_DELAY).timeout
		var propagated = false
		if j + idx <= columns - 1:
			propagated = true
			get_cell(i, j + idx).play_feedback_animation()
		if j - idx >= 0:
			propagated = true
			get_cell(i, j - idx).play_feedback_animation()
		if not propagated:
			break


func start_col_feedback(i, j):
	AudioManager.play_sfx("complete_feedback")
	var idx = 0
	var propagated
	get_cell(i, j).play_feedback_animation()
	while true:
		await get_tree().create_timer(FEEDBACK_DELAY).timeout
		
		idx += 1
		propagated = false
		if i + idx <= rows - 1:
			propagated = true
			get_cell(i + idx, j).play_feedback_animation()
		if i - idx >= 0:
			propagated = true
			get_cell(i - idx, j).play_feedback_animation()
		
		if not propagated:
			break


func _on_cell_pressed_button(i: int, j: int, which: E.Waters, button: MouseButton) -> void:
	if not Global.is_mobile and Profile.get_option("invert_mouse"):
		if button == MOUSE_BUTTON_LEFT:
			button = MOUSE_BUTTON_RIGHT
		elif button == MOUSE_BUTTON_RIGHT:
			button = MOUSE_BUTTON_LEFT
	if button == MOUSE_BUTTON_LEFT:
		cell_pressed_main_button(i, j, which, -1)
	elif button == MOUSE_BUTTON_RIGHT:
		cell_pressed_second_button(i, j, which)
	elif button == MOUSE_BUTTON_MIDDLE:
		cell_pressed_main_button(i, j, which, E.BrushMode.Boat)


func _on_cell_released_main_button(_i: int, _j: int, _which: E.Waters) -> void:
	if not LongTouchTimer.is_stopped():
		LongTouchTimer.stop()
		_process_click(pending_long_touch.x, pending_long_touch.y, pending_long_touch.z, brush_mode)
		# The mouse released already happened in this case
		mouse_hold_status = E.MouseDragState.None
		pending_long_touch = Vector3i(-1, -1, -1)


func _on_long_touch_timer_timeout() -> void:
	_show_preview(pending_long_touch.x, pending_long_touch.y, pending_long_touch.z)
	is_long_touching = true
	pending_long_touch = Vector3i(-1, -1, -1)


func cell_pressed_main_button(i: int, j: int, which: E.Waters, override_brush: int) -> void:
	if disabled:
		return

	current_brush_override = 0
	remove_all_preview()
	
	var used_brush := brush_mode
	if override_brush != -1:
		used_brush = override_brush as E.BrushMode
	if Global.is_mobile:
		pending_long_touch = Vector3i(i, j, which)
		LongTouchTimer.start()
		highlight_grid(i, j)
	else:
		_process_click(i, j, which, used_brush)


class PreviousStatus:
	var row_waters: Array[E.HintStatus]
	var col_waters: Array[E.HintStatus]
	var row_boats: Array[E.HintStatus]
	var col_boats: Array[E.HintStatus]


func get_prev_status() -> PreviousStatus:
	var p := PreviousStatus.new()
	for i in rows:
		p.row_waters.append(_inner_row_status(i, E.HintContent.Water))
		p.row_boats.append(_inner_row_status(i, E.HintContent.Boat))
	for j in columns:
		p.col_waters.append(_inner_col_status(j, E.HintContent.Water))
		p.col_boats.append(_inner_col_status(j, E.HintContent.Boat))
	return p


func try_to_fill_column_with_air(col : int) -> void:
	if grid_logic and grid_logic.col_hints()[col].water_count != -1 and _inner_col_status(col, E.HintContent.Water) == E.HintStatus.Satisfied:
		for i in rows:
			var cell_data = grid_logic.get_cell(i, col)
			for corner in E.Corner.values():
				if cell_data.nothing_at(corner):
					cell_data.put_nowater(corner, false)
		update()


func try_to_fill_row_with_air(row : int) -> void:
	if grid_logic and grid_logic.row_hints()[row].water_count != -1 and _inner_row_status(row, E.HintContent.Water) == E.HintStatus.Satisfied:
		for j in columns:
			var cell_data = grid_logic.get_cell(row, j)
			for corner in E.Corner.values():
				if cell_data.nothing_at(corner):
					cell_data.put_nowater(corner, false)
		update()


func _process_click(i: int, j: int, which: E.Waters, used_brush: int) -> void:
	var cell_data := grid_logic.get_cell(i, j)
	var corner := E.Corner.BottomLeft if which == E.Single else (which as E.Corner)
	var prev_status := get_prev_status()
	match used_brush:
		E.BrushMode.Water:
			grid_logic.push_empty_undo()
			if cell_data.water_at(corner):
				mouse_hold_status = E.MouseDragState.RemoveWater
				cell_data.remove_content(corner, false)
				play_water_sound()
			else:
				mouse_hold_status = E.MouseDragState.Water
				if cell_data.put_water(corner, false):
					check_for_feedback(i, j, prev_status)
					play_water_sound()
				else:
					highlight_error(i, j, which)
		E.BrushMode.NoWater:
			grid_logic.push_empty_undo()
			if cell_data.nowater_at(corner):
				mouse_hold_status = E.MouseDragState.RemoveNoWater
				cell_data.remove_nowater(corner, false)
				AudioManager.play_sfx("nowater_remove")
			else:
				mouse_hold_status = E.MouseDragState.NoWater
				if cell_data.put_nowater(corner, false):
					AudioManager.play_sfx("nowater_put")
				else:
					highlight_error(i, j, which)
		E.BrushMode.Boat:
			grid_logic.push_empty_undo()
			if cell_data.has_boat():
				mouse_hold_status = E.MouseDragState.RemoveBoat
				cell_data.remove_content(E.Corner.BottomLeft, false)
				AudioManager.play_sfx("boat_remove")
			else:
				mouse_hold_status = E.MouseDragState.Boat
				if cell_data.put_boat(false):
					check_for_feedback(i, j, prev_status)
					AudioManager.play_sfx("boat_put")
				else:
					highlight_error(i, j, which)
		E.BrushMode.NoBoat:
			grid_logic.push_empty_undo()
			if cell_data.noboat_at(corner):
				mouse_hold_status = E.MouseDragState.RemoveNoBoat
				cell_data.remove_noboat(corner, false)
				AudioManager.play_sfx("nowater_remove")
			else:
				mouse_hold_status = E.MouseDragState.NoBoat
				if cell_data.put_noboat(corner, false):
					AudioManager.play_sfx("nowater_put")
				else:
					highlight_error(i, j, which)
		E.BrushMode.Block:
			grid_logic.push_empty_undo()
			if cell_data.block_at(corner):
				mouse_hold_status = E.MouseDragState.RemoveBlock
				cell_data.remove_content(corner, false)
				AudioManager.play_sfx("block_remove")
			else:
				mouse_hold_status = E.MouseDragState.Block
				if not cell_data.put_block(corner, false):
					highlight_error(i, j, which)
				else:
					AudioManager.play_sfx("block_put")
			get_cell(i, j).update_blocks(cell_data)
		E.BrushMode.CellHints:
			grid_logic.push_empty_undo()
			if cell_data.hints() != null:
				cell_data.rem_cell_hints(true)
				AudioManager.play_sfx("block_remove")
			else:
				cell_data.add_cell_hints(true)
				AudioManager.play_sfx("block_put")
	update()


func cell_pressed_second_button(i: int, j: int, which: E.Waters) -> void:
	if disabled:
		return
	var cell_data := grid_logic.get_cell(i, j)
	var corner = E.Corner.BottomLeft if which == E.Single else (which as E.Corner)
	
	# On cellhints brush, just remove cellhints
	if brush_mode == E.BrushMode.CellHints:
		if cell_data.hints() != null:
			cell_data.rem_cell_hints(true)
			AudioManager.play_sfx("block_remove")
		else:
			highlight_error(i, j, which)
	# Prioritize removing noboats if boat-related brush is on
	elif (brush_mode == E.BrushMode.Boat or brush_mode == E.BrushMode.NoBoat) and cell_data.noboat_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveNoBoat
		cell_data.remove_noboat(corner)
		AudioManager.play_sfx("nowater_remove")
	elif brush_mode == E.BrushMode.Boat and cell_data.nowater_at(corner) and not cell_data.noboat_at(corner):
		mouse_hold_status = E.MouseDragState.NoBoat
		if cell_data.put_noboat(corner):
			AudioManager.play_sfx("nowater_put")
		else:
			highlight_error(i, j, which)
	elif brush_mode == E.BrushMode.Water and cell_data.noboat_at(corner) and not cell_data.nowater_at(corner):
		mouse_hold_status = E.MouseDragState.NoWater
		if cell_data.put_nowater(corner):
			AudioManager.play_sfx("nowater_put")
		else:
			highlight_error(i, j, which)
	elif brush_mode == E.BrushMode.NoWater:
		_process_click(i, j, which, E.BrushMode.NoWater)
	elif brush_mode == E.BrushMode.NoBoat:
		_process_click(i, j, which, E.BrushMode.NoBoat)
	elif cell_data.nowater_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveNoWater
		cell_data.remove_nowater(corner)
		AudioManager.play_sfx("nowater_remove")
	elif cell_data.noboat_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveNoBoat
		cell_data.remove_noboat(corner)
		AudioManager.play_sfx("nowater_remove")
	elif cell_data.has_boat():
		mouse_hold_status = E.MouseDragState.RemoveBoat
		cell_data.remove_content(corner)
		AudioManager.play_sfx("boat_remove")
	elif cell_data.block_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveBlock
		cell_data.remove_content(corner)
		get_cell(i, j).update_blocks(cell_data)
		AudioManager.play_sfx("block_remove")
	else:
		if brush_mode == E.BrushMode.NoWater or brush_mode == E.BrushMode.NoBoat:
			pass #Do unknown stuff here
		elif brush_mode == E.BrushMode.Boat:
			mouse_hold_status = E.MouseDragState.NoBoat
			if cell_data.put_noboat(corner):
				AudioManager.play_sfx("nowater_put")
			else:
				highlight_error(i, j, which)
		else:
			mouse_hold_status = E.MouseDragState.NoWater
			if cell_data.put_nowater(corner):
				AudioManager.play_sfx("nowater_put")
			else:
				highlight_error(i, j, which)
	update()


func cell_remove_in_editor(i: int, j: int, which: E.Waters) -> void:
	if disabled or not editor_mode:
		return
	var cell_data := grid_logic.get_cell(i, j)
	var corner := E.Corner.BottomLeft if which == E.Single else (which as E.Corner)
	grid_logic.push_empty_undo()
	if brush_mode == E.BrushMode.CellHints and cell_data.hints() != null:
		cell_data.rem_cell_hints(false)
		AudioManager.play_sfx("block_remove")
	elif cell_data.has_boat():
		mouse_hold_status = E.MouseDragState.RemoveBoat
		cell_data.remove_content(corner, false)
		AudioManager.play_sfx("boat_remove")
	elif cell_data.block_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveBlock
		cell_data.remove_content(corner, false)
		get_cell(i, j).update_blocks(cell_data)
		AudioManager.play_sfx("block_remove")
	elif cell_data.water_at(corner):
		mouse_hold_status = E.MouseDragState.RemoveWater
		cell_data.remove_content(corner, false)
		play_water_sound()
	elif cell_data.hints() != null:
		cell_data.rem_cell_hints(false)
		AudioManager.play_sfx("block_remove")
	update()


func _show_preview(i: int, j: int, which: E.Waters) -> void:
	if ControllerManager.using_gamepad and not editor_mode:
		if (brush_mode == E.BrushMode.Boat or brush_mode == E.BrushMode.NoBoat) and is_brush_enabled(E.BrushMode.Boat):
			show_boat_preview(i, j)
		else:
			show_preview(i, j, which)
		return
	if brush_mode == E.BrushMode.Water:
		show_preview(i, j, which)
	elif brush_mode == E.BrushMode.Boat:
		show_boat_preview(i, j)


func _on_cell_mouse_entered(i: int, j: int, which: E.Waters) -> void:
	if disabled:
		return

	last_cell_entered = get_cell(i, j)
	last_cell_entered_waters = which
	highlight_grid(i, j)
	if is_long_touching:
		return _show_preview(i, j, which)
	if not LongTouchTimer.is_stopped():
		LongTouchTimer.stop()
		_process_click(pending_long_touch.x, pending_long_touch.y, pending_long_touch.z, brush_mode)
	

	if mouse_hold_status == E.MouseDragState.None:
		if not Global.is_mobile:
			_show_preview(i, j, which)
		return
	elif not Profile.get_option("drag_content") and mouse_hold_status != E.MouseDragState.Wall and mouse_hold_status != E.MouseDragState.RemoveWall:
		mouse_hold_status = E.MouseDragState.None
		return
	
	var cell_data := grid_logic.get_cell(i, j)
	var corner = E.Corner.BottomLeft if which == E.Single else (which as E.Corner)
	var prev_status := get_prev_status()
	if mouse_hold_status == E.MouseDragState.Water and cell_data.nothing_at(corner):
		if cell_data.put_water(corner, false):
			check_for_feedback(i, j, prev_status)
			play_water_sound()
		else:
			highlight_error(i, j, which)
	elif mouse_hold_status == E.MouseDragState.NoWater and\
		 (cell_data.noboat_at(corner) or cell_data.nothing_at(corner)):
		if cell_data.put_nowater(corner, false):
			AudioManager.play_sfx("nowater_put")
		else:
			highlight_error(i, j, which)
	elif mouse_hold_status == E.MouseDragState.NoBoat and\
		 (cell_data.nowater_at(corner) or cell_data.nothing_at(corner)):
		if cell_data.put_noboat(corner, false):
			AudioManager.play_sfx("nowater_put")
		else:
			highlight_error(i, j, which)
	elif mouse_hold_status == E.MouseDragState.Boat and cell_data.nothing_at(corner):
		if cell_data.put_boat(false):
			check_for_feedback(i, j, prev_status)
			AudioManager.play_sfx("boat_put")
		else:
			highlight_error(i, j, which)
	elif mouse_hold_status == E.MouseDragState.Block and cell_data.nothing_at(corner):
		if cell_data.put_block(corner, false):
			get_cell(i, j).update_blocks(cell_data)
		else:
			highlight_error(i, j, which)
	elif mouse_hold_status == E.MouseDragState.RemoveWater and cell_data.water_at(corner):
		cell_data.remove_content(corner, false)
		play_water_sound()
	elif mouse_hold_status == E.MouseDragState.RemoveNoWater and cell_data.nowater_at(corner):
		cell_data.remove_nowater(corner, false)
		AudioManager.play_sfx("nowater_remove")
	elif mouse_hold_status == E.MouseDragState.RemoveNoBoat and cell_data.noboat_at(corner):
		cell_data.remove_noboat(corner, false)
		AudioManager.play_sfx("nowater_remove")
	elif mouse_hold_status == E.MouseDragState.RemoveBoat and cell_data.has_boat():
		cell_data.remove_content(corner, false)
		AudioManager.play_sfx("boat_remove")
	elif mouse_hold_status == E.MouseDragState.RemoveBlock and cell_data.block_at(corner):
		cell_data.remove_content(corner, false)
		get_cell(i, j).update_blocks(cell_data)
	
	update()


func _on_cell_corner_pressed_button(i: int, j: int, main: bool) -> void:
	if Profile.get_option("invert_mouse"):
		main = not main
	if main:
		cell_corner_pressed_main_button(i, j)
	else:
		cell_corner_pressed_second_button(i, j)

func cell_corner_pressed_main_button(i: int, j: int) -> void:
	if disabled:
		return
	mouse_hold_status = E.MouseDragState.Wall
	previous_wall_index = [i, j]


func cell_corner_pressed_second_button(i: int, j: int) -> void:
	if disabled:
		return
	mouse_hold_status = E.MouseDragState.RemoveWall
	previous_wall_index = [i, j]


func _on_cell_corner_mouse_entered(i: int, j: int) -> void:
	if disabled:
		return
	var new_index = [i, j]
	if not previous_wall_index.is_empty():
		if mouse_hold_status == E.MouseDragState.Wall:
			if not grid_logic.put_wall_from_idx(previous_wall_index[0], previous_wall_index[1],\
										 new_index[0], new_index[1], false):
				cell_corners_error(i, j, previous_wall_index[0], previous_wall_index[1])
			update(true, true)
		if mouse_hold_status == E.MouseDragState.RemoveWall:
			if not grid_logic.remove_wall_from_idx(previous_wall_index[0], previous_wall_index[1],\
											new_index[0], new_index[1], false):
				cell_corners_error(i, j, previous_wall_index[0], previous_wall_index[1])
			update(true, true)
	else:
		# First wall should be its own undo part
		grid_logic.push_empty_undo()
	previous_wall_index = new_index


func _add_col():
	if grid_logic.cols() < MAX_GRID_C:
		grid_logic.add_col()
		update()
		emit_signal("updated_size")
	else:
		generic_error()


func _rem_row():
	if grid_logic.rows() > MIN_GRID_R:
		grid_logic.rem_row()
		update()
		emit_signal("updated_size")
	else:
		generic_error()


func _rem_col():
	if grid_logic.cols() > MIN_GRID_C:
		grid_logic.rem_col()
		update()
		emit_signal("updated_size")
	else:
		generic_error()


func _add_row():
	if grid_logic.rows() < MAX_GRID_R:
		grid_logic.add_row()
		update()
		emit_signal("updated_size")
	else:
		generic_error()


func _row_col_button_mouse_entered():
	AudioManager.play_sfx("button_hover")
	_on_left_grid()


func _on_left_grid():
	remove_all_highlights()
	remove_all_preview()


func _on_hint_bar_top_mouse_entered_hint(idx):
	if disabled:
		return
	remove_all_highlights()
	highlight_column(idx)
	remove_all_preview()


func _on_hint_bar_left_mouse_entered_hint(idx):
	if disabled:
		return
	remove_all_highlights()
	highlight_row(idx)
	remove_all_preview()


func _on_block_mouse_entered(row : int, column : int):
	if disabled:
		return
	highlight_grid(row, column)
	remove_all_preview()


func _on_hint_bar_right_mouse_entered_hint(idx: int) -> void:
	if disabled:
		return
	remove_all_highlights()
	highlight_row(idx)
	remove_all_preview()


func _on_hint_bar_bottom_mouse_entered_hint(idx: int) -> void:
	if disabled:
		return
	remove_all_highlights()
	highlight_column(idx)
	remove_all_preview()


func _on_line_info_changed() -> void:
	setup_hints(true)
	update_hints()

func _on_hint_bar_top_left_clicked_hint(idx):
	if disabled:
		return
	try_to_fill_column_with_air(idx)


func _on_hint_bar_left_left_clicked_hint(idx):
	if disabled:
		return
	try_to_fill_row_with_air(idx)
