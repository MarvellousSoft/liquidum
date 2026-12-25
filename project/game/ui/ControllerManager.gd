extends Node

## Autoload facade coordinating gamepad/mouse switching, input bindings,
## Steam Input glyphs, mode toast, virtual keyboard, and focus navigation.

signal device_changed(using_gamepad: bool)
signal glyphs_changed()

const STICK_ACTION_DEADZONE := 0.2
const STICK_ENGAGE := 0.45
const STICK_RELEASE := 0.28
const RSTICK_SCROLL_DEADZONE := 0.25

## Bound here and not in project.godot: ProjectSettings.save() does not persist
## the built-in ui_* actions, and hand-writing their serialised events corrupts
## the file.
const GAMEPAD_BUTTON_BINDINGS := {
	"ui_accept": JOY_BUTTON_A,
	"ui_cancel": JOY_BUTTON_B,
	"return": JOY_BUTTON_B,
	"undo": JOY_BUTTON_LEFT_SHOULDER,
	"redo": JOY_BUTTON_RIGHT_SHOULDER,
	"toggle_marker_mode": JOY_BUTTON_BACK,
	"skip_splash": JOY_BUTTON_A,
}

## Actions of our own, so the pencil can have the stick while the d-pad stays
## free to move the focus ring, and the right stick can scroll containers.
const STICK_ACTIONS := {
	&"pad_stick_left": [JOY_AXIS_LEFT_X, -1.0, STICK_ACTION_DEADZONE],
	&"pad_stick_right": [JOY_AXIS_LEFT_X, 1.0, STICK_ACTION_DEADZONE],
	&"pad_stick_up": [JOY_AXIS_LEFT_Y, -1.0, STICK_ACTION_DEADZONE],
	&"pad_stick_down": [JOY_AXIS_LEFT_Y, 1.0, STICK_ACTION_DEADZONE],
	&"pad_rstick_up": [JOY_AXIS_RIGHT_Y, -1.0, RSTICK_SCROLL_DEADZONE],
	&"pad_rstick_down": [JOY_AXIS_RIGHT_Y, 1.0, RSTICK_SCROLL_DEADZONE],
}

const DPAD_DIRECTIONS := {
	JOY_BUTTON_DPAD_LEFT: Vector2i(-1, 0),
	JOY_BUTTON_DPAD_RIGHT: Vector2i(1, 0),
	JOY_BUTTON_DPAD_UP: Vector2i(0, -1),
	JOY_BUTTON_DPAD_DOWN: Vector2i(0, 1),
}

## Controls that take focus without being buttons.
const FOCUSABLE_GROUP := &"gamepad_focusable"

## Controls that drive their own insides once focused. Their children are not
## collected except via gamepad_extra_focusables().
const OPAQUE_GROUP := &"gamepad_opaque"

## While one of these is visible and active, nothing outside it can be reached.
const MODAL_GROUP := &"gamepad_modal"

## Names the control focus should start on where tree order picks badly.
const FIRST_FOCUS_GROUP := &"gamepad_focus_first"

## Nodes in this group (and their descendants) are skipped during focus scans.
const SKIP_GROUP := &"gamepad_skip"

## Controls that render their own focus indicator (no rounded backdrop or hover SFX).
const CUSTOM_FOCUS_GROUP := &"gamepad_custom_focus"

## Nodes that can exclusively claim the left stick (e.g. paint cursor) while active.
const STICK_CLAIMANT_GROUP := &"gamepad_stick_claimant"

## TabBars whose owning screen already plays its own tab_changed SFX.
const OWN_TAB_SFX_GROUP := &"gamepad_own_tab_sfx"

var using_gamepad := false:
	set(value):
		if Global.is_mobile and value:
			return
		if using_gamepad == value:
			return
		using_gamepad = value
		if using_gamepad:
			_enter_gamepad_mode()
		else:
			_leave_gamepad_mode()
		if not _suppress_toast:
			_toast.show_mode(using_gamepad)
		device_changed.emit(using_gamepad)

var active_device := -1

var _glyphs := GamepadGlyphLibrary.new()
var _toast: GamepadModeToast
var _text_input: GamepadTextInput
var _focus: GamepadFocusNavigator
var _stick_repeat := GamepadNav.DirectionRepeater.new()
var _dpad_repeat := GamepadNav.DirectionRepeater.new()
var _suppress_toast := false
var _user_input_seen := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_toast = GamepadModeToast.new(self)
	_text_input = GamepadTextInput.new(self)
	_focus = GamepadFocusNavigator.new(self, GamepadFocusBackdrop.new(CUSTOM_FOCUS_GROUP), _text_input)
	if Global.is_mobile:
		set_process(false)
		set_process_input(false)
		return
	_bind_gamepad_buttons()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	SteamManager.input_devices_changed.connect(_on_steam_input_devices_changed)
	Profile.dark_mode_toggled.connect(_on_dark_mode_toggled)
	_text_input.connect_steam_signals()
	if _should_start_in_gamepad_mode():
		_enable_initial_gamepad_mode()


func _exit_tree() -> void:
	if _focus != null:
		_focus.dispose()


func is_primary_inverted() -> bool:
	return not Global.is_mobile and bool(Profile.get_option("invert_mouse"))


func primary_glyph() -> String:
	return "b" if is_primary_inverted() else "a"


func secondary_glyph() -> String:
	return "a" if is_primary_inverted() else "b"


func get_primary_secondary_labels() -> PackedStringArray:
	return _glyphs.get_primary_secondary_labels(active_device)


func get_glyph_texture(which: String) -> Texture2D:
	return _glyphs.get_texture(which, active_device)


func read_stick() -> Vector2:
	return Input.get_vector(
		&"pad_stick_left", &"pad_stick_right", &"pad_stick_up", &"pad_stick_down")


static func read_rstick_y() -> float:
	if not InputMap.has_action(&"pad_rstick_up"):
		return 0.0
	return Input.get_axis(&"pad_rstick_up", &"pad_rstick_down")


func begin_text_edit(field: Control) -> void:
	_text_input.begin_edit(field)


func open_steam_keyboard(field: Control) -> void:
	_text_input.open_steam_keyboard(field)


func refresh_focus_scope() -> void:
	_focus.refresh_scope(using_gamepad)


func move_focus_in_direction(from: Control, side: int, is_repeat := false) -> bool:
	return _focus.move_focus_in_direction(from, side, is_repeat, using_gamepad)


func reset_focus_memory() -> void:
	_text_input.reset()
	_focus.reset_memory(using_gamepad)


func has_open_popup() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	for sub in vp.get_embedded_subwindows():
		if sub.visible:
			return true
	return false


func has_blocking_modal(ignore_modal: Node = null) -> bool:
	if TransitionManager.active or ConfirmationScreen.active or HintAltTextScreen.visible \
			or GeneratingLevel.visible or UploadingToWorkshop.visible or has_open_popup():
		return true
	if _focus == null:
		return false
	var modal := _focus.find_active_modal()
	return modal != null and modal != ignore_modal


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		_handle_joypad_button(event as InputEventJoypadButton)
	elif event is InputEventJoypadMotion:
		var jm := event as InputEventJoypadMotion
		if using_gamepad and not _is_navigation_blocked():
			if jm.axis == JOY_AXIS_LEFT_X or jm.axis == JOY_AXIS_LEFT_Y:
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		if using_gamepad:
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		if event.pressed:
			_switch_to_pointer_mode(event.button_index == MOUSE_BUTTON_LEFT)
	elif event is InputEventScreenTouch:
		if event.pressed:
			_switch_to_pointer_mode(true)
	elif event is InputEventKey:
		if event.pressed and not event.echo:
			if not _text_input.is_keyboard_open() and not _text_input.is_editing():
				_user_input_seen = true
				using_gamepad = false


func _process(dt: float) -> void:
	if not using_gamepad:
		return
	_text_input.sync_focus()
	_update_stick_navigation(dt)
	_update_dpad_navigation(dt)
	_scroll_with_right_stick(dt)
	_focus.sync_if_needed(using_gamepad)


func _handle_joypad_button(jb: InputEventJoypadButton) -> void:
	if jb.pressed:
		_user_input_seen = true
		var was_gamepad := using_gamepad
		var device_changed_id := active_device != jb.device
		active_device = jb.device
		if device_changed_id:
			_invalidate_glyphs()
		using_gamepad = true
		if not was_gamepad and using_gamepad and not _is_splash_scene():
			_dpad_repeat.reset()
			_stick_repeat.reset()
			get_viewport().set_input_as_handled()
			return
		if _text_input.handle_button(jb, _focus.focused_control()):
			return
	if using_gamepad and not _is_navigation_blocked() and DPAD_DIRECTIONS.has(jb.button_index):
		get_viewport().set_input_as_handled()
		if jb.pressed and not jb.is_echo():
			var dir: Vector2i = DPAD_DIRECTIONS[jb.button_index]
			_dpad_repeat.engage(dir)
			_focus.step_menu(dir, false, using_gamepad)
		elif not jb.pressed:
			var held := _read_dpad_dir()
			if held == Vector2i.ZERO:
				_dpad_repeat.reset()
			elif held != _dpad_repeat.dir:
				_dpad_repeat.engage(held)


func _switch_to_pointer_mode(may_open_kb: bool) -> void:
	_user_input_seen = true
	using_gamepad = false
	if may_open_kb and _text_input.should_auto_open_steam_kb():
		call_deferred(&"_maybe_open_kb_for_focused")


func _maybe_open_kb_for_focused() -> void:
	_text_input.maybe_open_kb_for_focused(_focus.focused_control())


func _should_start_in_gamepad_mode() -> bool:
	if Global.is_mobile:
		return false
	if SteamManager.is_steam_deck():
		return true
	var pads := Input.get_connected_joypads()
	if not pads.is_empty():
		if active_device < 0:
			active_device = pads[0]
		return true
	if SteamManager.enabled and SteamManager.input_enabled:
		var steam_pads: Array = SteamManager.steam.getConnectedControllers()
		if not steam_pads.is_empty():
			return true
	return false


func _enable_initial_gamepad_mode() -> void:
	if using_gamepad or Global.is_mobile:
		return
	_suppress_toast = true
	using_gamepad = true
	_suppress_toast = false


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	_invalidate_glyphs()
	if connected and not using_gamepad and not _user_input_seen:
		active_device = device
		_enable_initial_gamepad_mode()


func _on_steam_input_devices_changed() -> void:
	_invalidate_glyphs()
	if not using_gamepad and not _user_input_seen and _should_start_in_gamepad_mode():
		_enable_initial_gamepad_mode()


func _on_dark_mode_toggled(is_dark: bool) -> void:
	_focus.apply_dark_mode(is_dark)
	_toast.apply_colors(is_dark)
	_invalidate_glyphs()


func _invalidate_glyphs() -> void:
	_glyphs.invalidate()
	glyphs_changed.emit()


func _bind_gamepad_buttons() -> void:
	for action in GAMEPAD_BUTTON_BINDINGS:
		var button: JoyButton = GAMEPAD_BUTTON_BINDINGS[action]
		var has_button := func(e): return e is InputEventJoypadButton and e.button_index == button
		if not _needs_binding(action, has_button):
			continue
		var event := InputEventJoypadButton.new()
		event.button_index = button
		InputMap.action_add_event(action, event)
	for action in STICK_ACTIONS:
		if InputMap.has_action(action):
			continue
		var spec: Array = STICK_ACTIONS[action]
		InputMap.add_action(action, spec[2])
		var motion := InputEventJoypadMotion.new()
		motion.axis = spec[0]
		motion.axis_value = spec[1]
		InputMap.action_add_event(action, motion)


func _needs_binding(action: StringName, matches: Callable) -> bool:
	if not InputMap.has_action(action):
		push_warning("ControllerManager: no action named %s" % action)
		return false
	for e in InputMap.action_get_events(action):
		if matches.call(e):
			return false
	return true


func _is_splash_scene() -> bool:
	var sc := get_tree().current_scene
	if sc == null:
		return false
	return sc.name == &"Splash" or sc.scene_file_path.ends_with("Splash.tscn")


func _is_navigation_blocked() -> bool:
	return has_open_popup() or _text_input.is_editing()


func _is_stick_claimed() -> bool:
	if _focus.has_active_modal():
		return false
	for node in get_tree().get_nodes_in_group(STICK_CLAIMANT_GROUP):
		if is_instance_valid(node) and node.has_method(&"gamepad_claims_stick") and node.gamepad_claims_stick():
			return true
	return false


func _find_active_grid() -> Control:
	if _focus.has_active_modal():
		return null
	var sc := get_tree().current_scene
	if sc != null and sc.has_method(&"get_active_gamepad_grid"):
		var g = sc.get_active_gamepad_grid()
		if g is Control and is_instance_valid(g):
			return g as Control
	return null


func _read_dpad_dir() -> Vector2i:
	var held := Vector2i.ZERO
	for device in Input.get_connected_joypads():
		for button in DPAD_DIRECTIONS:
			if Input.is_joy_button_pressed(device, button):
				held += DPAD_DIRECTIONS[button]
	if held == Vector2i.ZERO:
		return Vector2i.ZERO
	if absi(held.x) >= absi(held.y):
		return Vector2i(clampi(held.x, -1, 1), 0)
	return Vector2i(0, clampi(held.y, -1, 1))


func _read_stick_cardinal() -> Vector2i:
	var raw := read_stick()
	var threshold := STICK_RELEASE if _stick_repeat.dir != Vector2i.ZERO else STICK_ENGAGE
	if absf(raw.x) < threshold and absf(raw.y) < threshold:
		return Vector2i.ZERO
	if absf(raw.x) >= absf(raw.y):
		return Vector2i(int(signf(raw.x)), 0)
	return Vector2i(0, int(signf(raw.y)))


func _step_stick(dir: Vector2i, is_repeat: bool) -> void:
	var grid := _find_active_grid()
	if grid != null:
		if not grid.has_focus():
			_focus.focus_control(grid, using_gamepad)
			return
		if grid.has_method(&"gamepad_step"):
			grid.gamepad_step(dir, is_repeat)
		return
	_focus.step_menu(dir, is_repeat, using_gamepad)


func _update_stick_navigation(dt: float) -> void:
	if _is_navigation_blocked() or _is_stick_claimed():
		_stick_repeat.reset()
		return
	var dir := _read_stick_cardinal()
	if dir != _stick_repeat.dir:
		if dir != Vector2i.ZERO:
			_stick_repeat.engage(dir)
			_step_stick(dir, false)
		else:
			_stick_repeat.reset()
	elif _stick_repeat.tick(dt):
		_step_stick(dir, true)


func _update_dpad_navigation(dt: float) -> void:
	if _is_navigation_blocked():
		_dpad_repeat.reset()
		return
	var held := _read_dpad_dir()
	if held == Vector2i.ZERO:
		_dpad_repeat.reset()
	elif _dpad_repeat.dir == Vector2i.ZERO:
		_dpad_repeat.engage(held)
	elif _dpad_repeat.tick(dt):
		_focus.step_menu(_dpad_repeat.dir, true, using_gamepad)


func _scroll_with_right_stick(dt: float) -> void:
	if _is_navigation_blocked():
		return
	var ry := read_rstick_y()
	if absf(ry) < RSTICK_SCROLL_DEADZONE:
		return
	_focus.scroll_with_right_stick(dt, ry)


func _enter_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	_focus.enter_gamepad_mode()


func _leave_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_text_input.reset()
	_stick_repeat.reset()
	_dpad_repeat.reset()
	_focus.leave_gamepad_mode()
