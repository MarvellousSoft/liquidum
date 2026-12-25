class_name LevelGamepadController
extends RefCounted

## Handles Level's gamepad shortcuts, focus visitation rules, HUD/toolbar
## focus navigation, and the bottom-left GamepadHintsBar.

var _level: Control
var _hints_bar: GamepadHintsBar = null
var level_started := false


func _init(level: Control) -> void:
	_level = level


func setup() -> void:
	if Global.is_mobile:
		return
	if _hints_bar != null and is_instance_valid(_hints_bar):
		return
	_hints_bar = GamepadHintsBar.new(_level)
	_level.add_child(_hints_bar)


func refresh_hints() -> void:
	if _hints_bar != null and is_instance_valid(_hints_bar):
		_hints_bar.refresh()


func reset_focus_if_gamepad() -> void:
	if ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")


func focus_grid_if_gamepad() -> void:
	if ControllerManager.using_gamepad and not _level.GridNode.disabled:
		ControllerManager.refresh_focus_scope()
		_level.GridNode.grab_focus()


func focus_continue_after_win() -> void:
	if not ControllerManager.using_gamepad:
		return
	# Waiting for the animation to fade the button in: there is nothing to
	# put a ring around until it has.
	await _level.get_tree().create_timer(0.4).timeout
	if is_instance_valid(_level) and _level.is_inside_tree() and ControllerManager.using_gamepad:
		ControllerManager.refresh_focus_scope()
		_level.get_node("%ContinueButton").grab_focus()


## Returns true if the event was consumed; returns false when Level should
## fall through to its normal return/back logic.
func handle_unhandled_input(event: InputEvent) -> bool:
	var tutorial := _level.get_node_or_null("%TutorialDisplay")
	var tutorial_active: bool = tutorial != null and bool(tutorial.active)
	var paint := _level.get_node_or_null("%PaintManager")
	var paint_active: bool = paint != null and bool(paint.active)

	if event is InputEventJoypadButton and event.pressed:
		var btn := (event as InputEventJoypadButton).button_index
		if btn == JOY_BUTTON_START and not _level.game_won and not _level.Settings.is_disabled \
				and not tutorial_active and not ConfirmationScreen.active:
			_level.Settings.toggle_pause()
			_level.accept_event()
			return true
		if btn == GamepadGridCursor.PREVIEW_TOGGLE_BUTTON and ControllerManager.using_gamepad \
				and not _level.game_won and not _level.Settings.active and not tutorial_active \
				and not ConfirmationScreen.active and not paint_active:
			_level.GridNode.toggle_gamepad_preview()
			_level.accept_event()
			return true
		if btn == JOY_BUTTON_LEFT_STICK and ControllerManager.using_gamepad \
				and not _level.game_won and not _level.Settings.active and not tutorial_active \
				and not paint_active:
			_toggle_grid_toolbar_focus()
			_level.accept_event()
			return true

	if event.is_action_pressed(&"return"):
		if _level.Settings.active or tutorial_active:
			return false
		if ControllerManager.using_gamepad and paint_active and paint.gamepad_cursor != null \
				and not paint.gamepad_cursor.has_focus():
			ControllerManager.refresh_focus_scope()
			paint.gamepad_cursor.claim()
			return true
		if ControllerManager.using_gamepad and not _level.game_won \
				and not _level.GridNode.disabled and not _level.GridNode.has_focus():
			ControllerManager.refresh_focus_scope()
			_level.GridNode.grab_focus()
			return true
	return false


func can_visit_child(child: Node) -> bool:
	if (not level_started or _level.scaling_grid) and not _level.game_won:
		var n := child.name
		if n == &"SettingsScreen" and _level.Settings != null and _level.Settings.active:
			return true
		if n == &"TutorialDisplayContainer" and _level.has_node("%TutorialDisplay") and _level.get_node("%TutorialDisplay").active:
			return true
		return false
	return true


func get_active_grid() -> Control:
	var tutorial := _level.get_node_or_null("%TutorialDisplay")
	if _level.game_won or _level.GridNode.disabled or _level.Settings.active \
			or (tutorial != null and bool(tutorial.active)) or ConfirmationScreen.active:
		return null
	var paint := _level.get_node_or_null("%PaintManager")
	if paint != null and bool(paint.active):
		return null
	return _level.GridNode


func next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	var paint := _level.get_node_or_null("%PaintManager")
	var paint_cursor: Control = paint.gamepad_cursor if paint != null else null
	var on_canvas: bool = from == _level.GridNode or (paint_cursor != null and from == paint_cursor)
	if not _level.editor_mode():
		return _next_puzzle_focus(from, side, is_repeat, on_canvas)
	return _next_editor_focus(from, side, is_repeat, on_canvas)


func _toggle_grid_toolbar_focus() -> void:
	if _level.GridNode.has_focus():
		var target: Control = _level.BrushPicker.get_focus_target()
		if target == null:
			target = _level.BackButton
		if target != null and is_instance_valid(target):
			ControllerManager.refresh_focus_scope()
			target.grab_focus()
	elif not _level.GridNode.disabled:
		ControllerManager.refresh_focus_scope()
		_level.GridNode.grab_focus()


func _next_puzzle_focus(from: Control, side: int, is_repeat: bool, on_canvas: bool) -> Control:
	var left_buttons: Array[Control] = []
	for c in [_level.BackButton, _level.get_node_or_null("%TutorialButton")]:
		GamepadNav.append_usable(left_buttons, c)
	var right_buttons: Array[Control] = []
	for c in [_level.ResetButton, _level.Settings.PauseButton if _level.Settings != null else null]:
		GamepadNav.append_usable(right_buttons, c)
	var hud_buttons: Array[Control] = []
	hud_buttons.append_array(left_buttons)
	hud_buttons.append_array(right_buttons)

	if on_canvas:
		if hud_buttons.is_empty():
			return null
		if side == SIDE_TOP or side == SIDE_LEFT:
			return left_buttons[0] if not left_buttons.is_empty() else hud_buttons[0]
		if side == SIDE_BOTTOM or side == SIDE_RIGHT:
			return right_buttons[0] if not right_buttons.is_empty() else hud_buttons[hud_buttons.size() - 1]
		return null

	var idx := hud_buttons.find(from)
	if idx == -1:
		return null
	match side:
		SIDE_LEFT:
			return GamepadNav.step_list(hud_buttons, idx, -1, is_repeat)
		SIDE_RIGHT:
			return GamepadNav.step_list(hud_buttons, idx, 1, is_repeat)
		SIDE_BOTTOM:
			return left_buttons[1] if (from == _level.BackButton and left_buttons.size() > 1) else from
		SIDE_TOP:
			return left_buttons[0] if (left_buttons.size() > 1 and from == left_buttons[1]) else from
	return null


func _next_editor_focus(from: Control, side: int, is_repeat: bool, on_canvas: bool) -> Control:
	var top_row: Array[Control] = []
	GamepadNav.append_usable(top_row, _level.BackButton)
	if _level.BrushPicker != null and _level.BrushPicker.is_visible_in_tree():
		for b in _level.BrushPicker.get_ordered_focusables():
			GamepadNav.append_usable(top_row, b)
	for c in [_level.ResetButton, _level.Settings.PauseButton if _level.Settings != null else null]:
		GamepadNav.append_usable(top_row, c)

	if on_canvas:
		if side == SIDE_TOP and not top_row.is_empty():
			var anchor: Control = _level.BrushPicker.get_focus_target() if _level.BrushPicker != null else null
			return anchor if (anchor != null and top_row.has(anchor)) else top_row[0]
		return null

	var idx := top_row.find(from)
	if idx == -1:
		return null
	match side:
		SIDE_LEFT:
			return GamepadNav.step_list(top_row, idx, -1, is_repeat)
		SIDE_RIGHT:
			return GamepadNav.step_list(top_row, idx, 1, is_repeat)
		SIDE_TOP:
			return from
		SIDE_BOTTOM:
			return null
	return null
