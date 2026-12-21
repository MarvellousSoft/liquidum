extends Node

## Manages seamless mouse/controller switching, Steam Input glyphs,
## viewport-space menu focus navigation, Steam Deck virtual keyboard,
## and the rounded blueish selection backdrop behind focused UI items.

signal device_changed(using_gamepad: bool)
signal glyphs_changed()

const STICK_DEADZONE := 0.5
const STICK_ACTION_DEADZONE := 0.2
const STICK_ENGAGE := 0.45
const STICK_RELEASE := 0.28
const RSTICK_SCROLL_DEADZONE := 0.25
const RSTICK_SCROLL_SPEED := 1600.0
const NAV_FIRST_DELAY := 0.34
const NAV_REPEAT_START := 0.22
const NAV_REPEAT_ACCEL := 0.82
const NAV_REPEAT_MIN := 0.085
const TOAST_FONT := preload("res://assets/fonts/Bold.otf")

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

const DIRECTIONS := {
	&"ui_up": SIDE_TOP,
	&"ui_down": SIDE_BOTTOM,
	&"ui_left": SIDE_LEFT,
	&"ui_right": SIDE_RIGHT,
}

## Maps our glyph names to [Steam XBOX_ORIGIN_* (or -1), default INPUT_ACTION_ORIGIN_XBOXONE_*].
const GLYPH_ORIGINS := {
	"a": ["XBOX_ORIGIN_A", "INPUT_ACTION_ORIGIN_XBOXONE_A"],
	"b": ["XBOX_ORIGIN_B", "INPUT_ACTION_ORIGIN_XBOXONE_B"],
	"x": ["XBOX_ORIGIN_X", "INPUT_ACTION_ORIGIN_XBOXONE_X"],
	"y": ["XBOX_ORIGIN_Y", "INPUT_ACTION_ORIGIN_XBOXONE_Y"],
	"lb": ["XBOX_ORIGIN_LEFT_BUMPER", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_BUMPER"],
	"rb": ["XBOX_ORIGIN_RIGHT_BUMPER", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_BUMPER"],
	"lt": ["XBOX_ORIGIN_LEFT_TRIGGER_PULL", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_TRIGGER_PULL"],
	"rt": ["XBOX_ORIGIN_RIGHT_TRIGGER_PULL", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_TRIGGER_PULL"],
	"start": ["XBOX_ORIGIN_MENU", "INPUT_ACTION_ORIGIN_XBOXONE_MENU"],
	"back": ["XBOX_ORIGIN_VIEW", "INPUT_ACTION_ORIGIN_XBOXONE_VIEW"],
	"l3": ["XBOX_ORIGIN_LEFT_STICK_CLICK", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_STICK_CLICK"],
	"r3": ["XBOX_ORIGIN_RIGHT_STICK_CLICK", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_STICK_CLICK"],
	"lstick": ["XBOX_ORIGIN_LEFT_STICK_MOVE", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_STICK_MOVE"],
	"rstick": ["XBOX_ORIGIN_RIGHT_STICK_MOVE", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_STICK_MOVE"],
	"dpad": ["", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_MOVE"],
	"dpad_left": ["XBOX_ORIGIN_DPAD_WEST", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_WEST"],
	"dpad_right": ["XBOX_ORIGIN_DPAD_EAST", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_EAST"],
}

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
			_show_mode_toast(using_gamepad)
		device_changed.emit(using_gamepad)

var active_device := -1

# Control -> the focus_mode the scene had, for putting it back.
var _borrowed_focus: Dictionary = {}
# Control -> Dictionary of borrowed hover-focus overrides.
var _borrowed_focus_styles: Dictionary = {}
var _reachable: Array[Control] = []
var _last_focused: Control = null
var _active_modal: Node = null
var _stick_dir := Vector2i.ZERO
var _stick_countdown := 0.0
var _stick_interval := NAV_REPEAT_START
var _dpad_dir := Vector2i.ZERO
var _dpad_countdown := 0.0
var _dpad_interval := NAV_REPEAT_START
var _glyph_cache: Dictionary = {}
var _editing_text_field: Control = null
var _steam_kb_open := false
var _steam_kb_target: Control = null
var _backdrop: Panel = null
var _backdrop_owner: Control = null
var _toast_layer: CanvasLayer = null
var _toast_panel: PanelContainer = null
var _toast_label: Label = null
var _toast_tween: Tween = null
var _suppress_toast := false
var _user_input_seen := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Global.is_mobile:
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		return
	_bind_gamepad_buttons()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	SteamManager.input_devices_changed.connect(_on_steam_input_devices_changed)
	Profile.dark_mode_toggled.connect(_on_dark_mode_toggled)
	if SteamManager.enabled:
		SteamManager.steam.floating_gamepad_text_input_dismissed.connect(_on_floating_kb_dismissed)
		SteamManager.steam.gamepad_text_input_dismissed.connect(_on_gamepad_kb_dismissed)
	if _should_start_in_gamepad_mode():
		_enable_initial_gamepad_mode()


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


func _invalidate_glyphs() -> void:
	_glyph_cache.clear()
	glyphs_changed.emit()


func get_primary_secondary_labels() -> PackedStringArray:
	var name_lc := ""
	var dev := active_device
	if dev < 0:
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			dev = pads[0]
	if dev >= 0:
		name_lc = Input.get_joy_name(dev).to_lower()
	if name_lc.contains("ps4") or name_lc.contains("ps5") or name_lc.contains("playstation") or name_lc.contains("dualshock") or name_lc.contains("dualsense") or name_lc.contains("sony"):
		return PackedStringArray(["X", "O"])
	if name_lc.contains("switch") or name_lc.contains("nintendo") or name_lc.contains("joy-con") or name_lc.contains("pro controller"):
		return PackedStringArray(["B", "A"])
	return PackedStringArray(["A", "B"])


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


func read_stick() -> Vector2:
	return Input.get_vector(
		&"pad_stick_left", &"pad_stick_right", &"pad_stick_up", &"pad_stick_down")


static func read_rstick_y() -> float:
	if not InputMap.has_action(&"pad_rstick_up"):
		return 0.0
	return Input.get_axis(&"pad_rstick_up", &"pad_rstick_down")


func get_glyph_texture(which: String) -> Texture2D:
	if not SteamManager.enabled or not SteamManager.input_enabled:
		return null
	if _glyph_cache.has(which):
		return _glyph_cache[which]
	if not GLYPH_ORIGINS.has(which):
		return null
	var steam = SteamManager.steam
	var spec: Array = GLYPH_ORIGINS[which]
	var xbox_key: String = spec[0]
	var default_key: String = spec[1]
	var default_origin: int = int(steam.get(default_key)) if steam.get(default_key) != null else 0
	var origin := default_origin

	var handle := 0
	if active_device >= 0:
		handle = steam.getControllerForGamepadIndex(active_device)
	if handle == 0:
		var connected: Array = steam.getConnectedControllers()
		if not connected.is_empty():
			handle = int(connected[0])
	if handle != 0 and not xbox_key.is_empty():
		var xbox_val = steam.get(xbox_key)
		if xbox_val != null:
			var resolved: int = steam.getActionOriginFromXboxOrigin(handle, int(xbox_val))
			if resolved != 0:
				origin = resolved

	var tex := _load_steam_origin_texture(origin)
	_glyph_cache[which] = tex
	return tex


func _load_steam_origin_texture(origin: int) -> Texture2D:
	if origin == 0:
		return null
	var steam = SteamManager.steam
	var is_dark: bool = Profile.get_option("dark_mode")
	var style: int = steam.INPUT_GLYPH_STYLE_LIGHT if is_dark else steam.INPUT_GLYPH_STYLE_DARK
	var svg_path: String = steam.getGlyphSVGForActionOrigin(origin, style)
	if svg_path.is_empty() or not FileAccess.file_exists(svg_path):
		svg_path = steam.getGlyphSVGForActionOrigin(origin, steam.INPUT_GLYPH_STYLE_KNOCKOUT)
	if not svg_path.is_empty() and FileAccess.file_exists(svg_path):
		var svg_data := FileAccess.get_file_as_string(svg_path)
		if not svg_data.is_empty():
			var img := Image.new()
			if img.load_svg_from_string(svg_data, 4.0) == OK:
				var used := img.get_used_rect()
				if used.has_area():
					img = img.get_region(used)
				return ImageTexture.create_from_image(img)
	var png_path: String = steam.getGlyphPNGForActionOrigin(origin, steam.INPUT_GLYPH_SIZE_LARGE, 0)
	if not png_path.is_empty() and FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			var used := img.get_used_rect()
			if used.has_area():
				img = img.get_region(used)
			return ImageTexture.create_from_image(img)
	return null


func _tr_fallback(key: String, fallback: String) -> String:
	var t := tr(key)
	return fallback if t == key else t


func _is_splash_scene() -> bool:
	var sc := get_tree().current_scene
	if sc == null:
		return false
	return sc.name == &"Splash" or sc.scene_file_path.ends_with("Splash.tscn")


func _ensure_toast() -> void:
	if _toast_layer != null and is_instance_valid(_toast_layer):
		return
	_toast_layer = CanvasLayer.new()
	_toast_layer.name = "ControllerModeToastLayer"
	_toast_layer.layer = 10
	_toast_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_toast_layer)

	_toast_panel = PanelContainer.new()
	_toast_panel.name = "ControllerModeToast"
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.focus_mode = Control.FOCUS_NONE
	_toast_panel.anchor_left = 1.0
	_toast_panel.anchor_right = 1.0
	_toast_panel.anchor_top = 1.0
	_toast_panel.anchor_bottom = 1.0
	_toast_panel.offset_right = -40.0
	_toast_panel.offset_bottom = -36.0
	_toast_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_toast_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(18)
	style.content_margin_left = 28.0
	style.content_margin_right = 28.0
	style.content_margin_top = 14.0
	style.content_margin_bottom = 14.0
	style.set_border_width_all(3)
	_toast_panel.add_theme_stylebox_override(&"panel", style)
	_toast_panel.modulate.a = 0.0
	_toast_panel.hide()
	_toast_layer.add_child(_toast_panel)

	_toast_label = Label.new()
	_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_label.add_theme_font_override(&"font", TOAST_FONT)
	_toast_label.add_theme_font_size_override(&"font_size", 44)
	_toast_panel.add_child(_toast_label)

	_apply_toast_colors(Profile.get_option("dark_mode"))


func _apply_toast_colors(is_dark: bool) -> void:
	if _toast_panel == null or not is_instance_valid(_toast_panel):
		return
	var style := _toast_panel.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null:
		return
	if is_dark:
		style.bg_color = Color(0.035, 0.212, 0.349, 0.92)
		style.border_color = Color(0.671, 1.0, 0.82, 0.7)
		_toast_label.add_theme_color_override(&"font_color", Color(0.851, 1.0, 0.886, 1.0))
	else:
		style.bg_color = Color(0.016, 0.106, 0.220, 0.90)
		style.border_color = Color(0.671, 1.0, 0.82, 0.55)
		_toast_label.add_theme_color_override(&"font_color", Color(0.851, 1.0, 0.886, 1.0))


func _show_mode_toast(is_gamepad: bool) -> void:
	if Global.is_mobile:
		return
	_ensure_toast()
	_toast_label.text = _tr_fallback("CONTROLLER_DETECTED", "Controller detected") if is_gamepad else _tr_fallback("KEYBOARD_DETECTED", "Keyboard detected")
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast_panel.show()
	_toast_panel.modulate.a = 0.0
	_toast_tween = create_tween()
	_toast_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_toast_tween.tween_property(_toast_panel, "modulate:a", 1.0, 0.15)
	_toast_tween.tween_interval(1.6)
	_toast_tween.tween_property(_toast_panel, "modulate:a", 0.0, 0.45)
	_toast_tween.tween_callback(_toast_panel.hide)


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		var jb := event as InputEventJoypadButton
		if jb.pressed:
			_user_input_seen = true
			var was_gamepad := using_gamepad
			var device_changed_id := active_device != jb.device
			active_device = jb.device
			if device_changed_id:
				_invalidate_glyphs()
			using_gamepad = true
			if not was_gamepad and using_gamepad and not _is_splash_scene():
				_dpad_dir = Vector2i.ZERO
				_stick_dir = Vector2i.ZERO
				get_viewport().set_input_as_handled()
				return
			if _handle_text_field_button(jb):
				return
		if using_gamepad and not _has_open_popup() and _editing_text_field == null and DPAD_DIRECTIONS.has(jb.button_index):
			get_viewport().set_input_as_handled()
			if jb.pressed and not jb.is_echo():
				var dir: Vector2i = DPAD_DIRECTIONS[jb.button_index]
				_dpad_dir = dir
				_dpad_countdown = NAV_FIRST_DELAY
				_dpad_interval = NAV_REPEAT_START
				_step_dpad(dir, false)
			elif not jb.pressed:
				var held := _read_dpad_dir()
				if held != _dpad_dir:
					_dpad_dir = held
					_dpad_countdown = NAV_FIRST_DELAY
					_dpad_interval = NAV_REPEAT_START
			return
	elif event is InputEventJoypadMotion:
		var jm := event as InputEventJoypadMotion
		if using_gamepad and not _has_open_popup() and _editing_text_field == null:
			if jm.axis == JOY_AXIS_LEFT_X or jm.axis == JOY_AXIS_LEFT_Y:
				get_viewport().set_input_as_handled()
				return
	elif event is InputEventMouseMotion:
		if using_gamepad:
			get_viewport().set_input_as_handled()
		return
	elif event is InputEventMouseButton:
		if event.pressed:
			_user_input_seen = true
			using_gamepad = false
			if event.button_index == MOUSE_BUTTON_LEFT and _should_auto_open_steam_kb():
				call_deferred(&"_maybe_open_kb_for_focused")
	elif event is InputEventScreenTouch:
		if event.pressed:
			_user_input_seen = true
			using_gamepad = false
			if _should_auto_open_steam_kb():
				call_deferred(&"_maybe_open_kb_for_focused")
	elif event is InputEventKey:
		if event.pressed and not event.echo:
			if not _steam_kb_open and _editing_text_field == null:
				_user_input_seen = true
				using_gamepad = false


func _should_auto_open_steam_kb() -> bool:
	if not SteamManager.enabled:
		return false
	return SteamManager.is_steam_deck() or SteamManager.steam.isSteamInBigPictureMode()


func _maybe_open_kb_for_focused() -> void:
	var focused := _focused_control()
	if _is_editable_text_field(focused):
		open_steam_keyboard(focused)


func _is_editable_text_field(c: Control) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if c is LineEdit:
		return (c as LineEdit).editable
	if c is TextEdit:
		return (c as TextEdit).editable
	return false


func _handle_text_field_button(event: InputEventJoypadButton) -> bool:
	var focused := _focused_control()
	if focused is SpinBox and event.button_index == JOY_BUTTON_A and _editing_text_field == null:
		var sb := focused as SpinBox
		var le := sb.get_line_edit()
		if le != null and le.editable:
			le.focus_mode = Control.FOCUS_ALL
			le.grab_focus()
			begin_text_edit(le)
			get_viewport().set_input_as_handled()
			return true
		return false
	if not _is_editable_text_field(focused):
		return false
	if _editing_text_field == focused:
		if event.button_index == JOY_BUTTON_B:
			_end_text_edit()
			get_viewport().set_input_as_handled()
			return true
		return false
	if event.button_index == JOY_BUTTON_A:
		begin_text_edit(focused)
		get_viewport().set_input_as_handled()
		return true
	return false


func begin_text_edit(field: Control) -> void:
	if not _is_editable_text_field(field):
		return
	if using_gamepad:
		_editing_text_field = field
		if field is LineEdit:
			(field as LineEdit).edit()
			var le := field as LineEdit
			if not le.text_submitted.is_connected(_on_line_edit_submitted):
				le.text_submitted.connect(_on_line_edit_submitted, CONNECT_ONE_SHOT)
	open_steam_keyboard(field)


func open_steam_keyboard(field: Control) -> void:
	if not SteamManager.enabled or not _is_editable_text_field(field):
		return
	if not using_gamepad and not _should_auto_open_steam_kb():
		return
	var steam = SteamManager.steam
	var is_multiline := field is TextEdit
	var vp_rect := field.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, field.size)
	var vp_size := get_viewport().get_visible_rect().size
	var win_size := Vector2(get_window().size)
	var sx := win_size.x / maxf(vp_size.x, 1.0)
	var sy := win_size.y / maxf(vp_size.y, 1.0)
	var fmode: int = steam.FLOATING_GAMEPAD_TEXT_INPUT_MODE_MULTIPLE_LINES if is_multiline else steam.FLOATING_GAMEPAD_TEXT_INPUT_MODE_SINGLE_LINE
	if steam.showFloatingGamepadTextInput(
		fmode,
		int(vp_rect.position.x * sx),
		int(vp_rect.position.y * sy),
		int(vp_rect.size.x * sx),
		int(vp_rect.size.y * sy)
	):
		_steam_kb_open = true
		_steam_kb_target = null
		return
	if _should_auto_open_steam_kb():
		var lmode: int = steam.GAMEPAD_TEXT_INPUT_LINE_MODE_MULTIPLE_LINES if is_multiline else steam.GAMEPAD_TEXT_INPUT_LINE_MODE_SINGLE_LINE
		var max_len := (field as LineEdit).max_length if field is LineEdit else 0
		if max_len <= 0:
			max_len = 256 if is_multiline else 64
		var desc := (field as LineEdit).placeholder_text if field is LineEdit else (field as TextEdit).placeholder_text
		if steam.showGamepadTextInput(steam.GAMEPAD_TEXT_INPUT_MODE_NORMAL, lmode, desc, max_len, field.text):
			_steam_kb_open = true
			_steam_kb_target = field


func _restore_spinbox_focus(field: Control) -> void:
	if field == null or not is_instance_valid(field):
		return
	var parent := field.get_parent()
	if parent is SpinBox and is_instance_valid(parent):
		var sb := parent as SpinBox
		sb.apply()
		field.focus_mode = Control.FOCUS_NONE
		if using_gamepad:
			sb.grab_focus()


func _end_text_edit() -> void:
	var prev := _editing_text_field
	if prev != null and is_instance_valid(prev):
		if prev is LineEdit:
			(prev as LineEdit).unedit()
	_editing_text_field = null
	_restore_spinbox_focus(prev)
	if _steam_kb_open and SteamManager.enabled:
		SteamManager.steam.dismissFloatingGamepadTextInput()
		_steam_kb_open = false


func _on_line_edit_submitted(_text: String) -> void:
	var prev := _editing_text_field
	_editing_text_field = null
	_restore_spinbox_focus(prev)


func _on_floating_kb_dismissed() -> void:
	_steam_kb_open = false
	var prev := _editing_text_field
	if prev != null and is_instance_valid(prev) and prev is LineEdit:
		(prev as LineEdit).unedit()
	_editing_text_field = null
	_restore_spinbox_focus(prev)


func _on_gamepad_kb_dismissed(submitted: bool, entered_text: String, _app_id: int) -> void:
	_steam_kb_open = false
	var target := _steam_kb_target
	if submitted and target != null and is_instance_valid(target):
		if target is LineEdit:
			var le := target as LineEdit
			le.text = entered_text
			le.text_changed.emit(entered_text)
		elif target is TextEdit:
			var te := target as TextEdit
			te.text = entered_text
			te.text_changed.emit()
	_steam_kb_target = null
	_editing_text_field = null
	_restore_spinbox_focus(target)


## Directional gamepad navigation is handled in _input() and _process()
## so Godot's built-in GUI focus navigation never bypasses hover SFX or custom rules.
func _unhandled_input(_event: InputEvent) -> void:
	pass


func _step_scroll_container(sc: ScrollContainer, dir_y: int) -> bool:
	var bar := sc.get_v_scroll_bar()
	var max_scroll := maxi(0, int(bar.max_value - sc.size.y))
	if max_scroll <= 0:
		return false
	var target := clampi(sc.scroll_vertical + dir_y * 120, 0, max_scroll)
	if target == sc.scroll_vertical:
		return false
	sc.scroll_vertical = target
	return true


func _has_open_popup() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	for sub in vp.get_embedded_subwindows():
		if sub.visible:
			return true
	return false


func _is_paint_mode_active() -> bool:
	var sc := get_tree().current_scene
	if sc == null or not sc.has_node("%PaintManager"):
		return false
	var pm := sc.get_node("%PaintManager")
	return bool(pm.get("active")) and pm.get("gamepad_cursor") != null and bool(pm.get("gamepad_cursor").get("enabled"))


func _find_active_grid() -> Control:
	if _active_modal != null and is_instance_valid(_active_modal):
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
	var threshold := STICK_RELEASE if _stick_dir != Vector2i.ZERO else STICK_ENGAGE
	if absf(raw.x) < threshold and absf(raw.y) < threshold:
		return Vector2i.ZERO
	if absf(raw.x) >= absf(raw.y):
		return Vector2i(int(signf(raw.x)), 0)
	return Vector2i(0, int(signf(raw.y)))


func _dir_to_side(dir: Vector2i) -> int:
	if dir.x < 0:
		return SIDE_LEFT
	if dir.x > 0:
		return SIDE_RIGHT
	if dir.y < 0:
		return SIDE_TOP
	return SIDE_BOTTOM


func _step_stick(dir: Vector2i, is_repeat: bool) -> void:
	var grid := _find_active_grid()
	if grid != null:
		if not grid.has_focus():
			refresh_focus_scope()
			if _reachable.has(grid):
				grid.grab_focus()
				_last_focused = grid
				_sync_backdrop()
			return
		if grid.has_method(&"gamepad_step"):
			grid.gamepad_step(dir, is_repeat)
		return
	_step_menu(dir, is_repeat)


func _step_dpad(dir: Vector2i, is_repeat: bool) -> void:
	_step_menu(dir, is_repeat)


func _step_menu(dir: Vector2i, is_repeat: bool) -> void:
	var focused := _focused_control()
	if focused == null:
		refresh_focus_scope()
		focused = _focused_control()
	if focused == null:
		return
	if focused is Slider and dir.x != 0:
		var slider := focused as Slider
		slider.value = clampf(slider.value + slider.step * dir.x, slider.min_value, slider.max_value)
		return
	if focused is SpinBox and dir.y != 0:
		var sb := focused as SpinBox
		var delta := -dir.y * sb.step
		var next_val := clampf(sb.value + delta, sb.min_value, sb.max_value)
		if next_val != sb.value:
			sb.value = next_val
			AudioManager.play_sfx("button_hover")
		return
	if focused is TabBar and dir.x != 0:
		var bar := focused as TabBar
		if bar.tab_count > 0:
			var next_tab := bar.current_tab + dir.x
			if next_tab < 0 or next_tab >= bar.tab_count:
				if is_repeat:
					return
				next_tab = posmod(next_tab, bar.tab_count)
			bar.current_tab = next_tab
			AudioManager.play_sfx("tab_changed")
		return
	if focused is ScrollContainer and dir.y != 0:
		if _step_scroll_container(focused as ScrollContainer, dir.y):
			return
	move_focus_in_direction(focused, _dir_to_side(dir), is_repeat)


func _update_stick_navigation(dt: float) -> void:
	if _has_open_popup() or _editing_text_field != null or _is_paint_mode_active():
		_stick_dir = Vector2i.ZERO
		return
	var dir := _read_stick_cardinal()
	if dir != _stick_dir:
		_stick_dir = dir
		if dir != Vector2i.ZERO:
			_stick_countdown = NAV_FIRST_DELAY
			_stick_interval = NAV_REPEAT_START
			_step_stick(dir, false)
		return
	if dir == Vector2i.ZERO:
		return
	_stick_countdown -= dt
	if _stick_countdown <= 0.0:
		_stick_countdown = _stick_interval
		_stick_interval = maxf(_stick_interval * NAV_REPEAT_ACCEL, NAV_REPEAT_MIN)
		_step_stick(dir, true)


func _update_dpad_navigation(dt: float) -> void:
	if _has_open_popup() or _editing_text_field != null:
		_dpad_dir = Vector2i.ZERO
		return
	var held := _read_dpad_dir()
	if held == Vector2i.ZERO:
		_dpad_dir = Vector2i.ZERO
		return
	if _dpad_dir == Vector2i.ZERO:
		_dpad_dir = held
		_dpad_countdown = NAV_FIRST_DELAY
		_dpad_interval = NAV_REPEAT_START
		return
	_dpad_countdown -= dt
	if _dpad_countdown <= 0.0:
		_dpad_countdown = _dpad_interval
		_dpad_interval = maxf(_dpad_interval * NAV_REPEAT_ACCEL, NAV_REPEAT_MIN)
		_step_dpad(_dpad_dir, true)


func _scroll_with_right_stick(dt: float) -> void:
	if _has_open_popup() or _editing_text_field != null:
		return
	var ry := read_rstick_y()
	if absf(ry) < RSTICK_SCROLL_DEADZONE:
		return
	var scroller := _find_active_scroll_container()
	if scroller == null:
		return
	var bar := scroller.get_v_scroll_bar()
	var max_scroll := maxi(0, int(bar.max_value - scroller.size.y))
	if max_scroll <= 0:
		return
	scroller.scroll_vertical = clampi(scroller.scroll_vertical + int(ry * RSTICK_SCROLL_SPEED * dt), 0, max_scroll)


func _find_active_scroll_container() -> ScrollContainer:
	var at: Node = _focused_control()
	while at != null:
		if at is ScrollContainer:
			var sc := at as ScrollContainer
			var bar := sc.get_v_scroll_bar()
			if sc.is_visible_in_tree() and bar.max_value > sc.size.y + 1.0:
				return sc
		at = at.get_parent()
	var scope: Node = _active_modal if _active_modal != null and is_instance_valid(_active_modal) else get_tree().current_scene
	if scope == null:
		return null
	return _find_first_scrollable(scope)


func _find_first_scrollable(node: Node) -> ScrollContainer:
	if node is Control and not (node as Control).visible:
		return null
	if node is ScrollContainer:
		var sc := node as ScrollContainer
		var bar := sc.get_v_scroll_bar()
		if sc.is_visible_in_tree() and bar.max_value > sc.size.y + 1.0:
			return sc
	for child in node.get_children():
		var found := _find_first_scrollable(child)
		if found != null:
			return found
	return null


func _process(dt: float) -> void:
	if not using_gamepad:
		return
	if _editing_text_field != null and (not is_instance_valid(_editing_text_field) or not _editing_text_field.has_focus()):
		_editing_text_field = null
	_update_stick_navigation(dt)
	_update_dpad_navigation(dt)
	_scroll_with_right_stick(dt)
	var focused := _focused_control()
	var current_modal := _find_active_modal()
	if current_modal != _active_modal \
		or focused == null \
		or not is_instance_valid(focused) \
		or not focused.is_visible_in_tree() \
		or not _is_reachable(focused):
		refresh_focus_scope()
	_sync_backdrop()


func _should_be_focusable(c: Control) -> bool:
	if c is BaseButton or c is TabBar or c is Slider or c is SpinBox or c is LineEdit or c is TextEdit:
		return true
	return c.is_in_group(FOCUSABLE_GROUP)


func _is_reachable(c: Control) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if c is BaseButton and (c as BaseButton).disabled:
		return false
	if c.has_method(&"gamepad_can_focus") and not c.gamepad_can_focus():
		return false
	return true


func _is_modal_active(node: Node) -> bool:
	if "active" in node:
		return bool(node.get("active"))
	var parent := node.get_parent()
	if parent != null and "active" in parent:
		return bool(parent.get("active"))
	return true


func _find_active_modal() -> Node:
	var modals: Array = []
	_collect_modals(get_tree().root, 0, 1.0, modals)
	var winner: Node = null
	var winner_layer := 0
	for entry in modals:
		if winner == null or entry[0] >= winner_layer:
			winner_layer = entry[0]
			winner = entry[1]
	return winner


func _collect_modals(node: Node, layer: int, alpha: float, modals: Array) -> void:
	if node is CanvasLayer:
		if not (node as CanvasLayer).visible:
			return
		layer = (node as CanvasLayer).layer
	elif node is Control:
		var c := node as Control
		if not c.visible:
			return
		alpha *= c.modulate.a
		if alpha <= 0.01:
			return
	if node.is_in_group(MODAL_GROUP):
		if not _is_modal_active(node):
			return
		modals.append([layer, node])
		return
	for child in node.get_children():
		_collect_modals(child, layer, alpha, modals)


func _collect(node: Node, layer: int, alpha: float, modal: Node, controls: Array, modals: Array) -> void:
	if node.is_in_group(SKIP_GROUP):
		return
	if node is CanvasLayer:
		var canvas := node as CanvasLayer
		if not canvas.visible:
			return
		layer = canvas.layer
	elif node is Control:
		var c := node as Control
		if not c.visible:
			return
		alpha *= c.modulate.a
		if alpha <= 0.01:
			return
		if c is ScrollContainer:
			(c as ScrollContainer).follow_focus = true
		if c is TabContainer and (c as TabContainer).tabs_visible:
			var tab_bar := (c as TabContainer).get_tab_bar()
			if tab_bar != null and is_instance_valid(tab_bar) and tab_bar.visible:
				controls.append([tab_bar, modal])
		if _should_be_focusable(c):
			controls.append([c, modal])
		if c is SpinBox:
			return
		if c.is_in_group(OPAQUE_GROUP):
			if c.has_method(&"gamepad_extra_focusables"):
				for extra in c.gamepad_extra_focusables():
					if is_instance_valid(extra) and extra.is_visible_in_tree() and _is_reachable(extra):
						controls.append([extra, modal])
			return
	if node.is_in_group(MODAL_GROUP):
		if not _is_modal_active(node):
			return
		modal = node
		modals.append([layer, node])
	var filter_children := node.has_method(&"gamepad_can_visit_child")
	for child in node.get_children():
		if filter_children and not node.gamepad_can_visit_child(child):
			continue
		_collect(child, layer, alpha, modal, controls, modals)


func refresh_focus_scope() -> void:
	var controls: Array = []
	var modals: Array = []
	_collect(get_tree().root, 0, 1.0, null, controls, modals)

	var winner: Node = null
	var winner_layer := 0
	for entry in modals:
		if winner == null or entry[0] >= winner_layer:
			winner_layer = entry[0]
			winner = entry[1]
	_active_modal = winner

	var reachable: Array[Control] = []
	var seen := {}
	for entry in controls:
		var c: Control = entry[0]
		if not is_instance_valid(c):
			continue
		seen[c] = true
		if entry[1] == winner and _is_reachable(c):
			if not reachable.has(c):
				reachable.append(c)
			_set_focus_mode(c, Control.FOCUS_ALL)
			_apply_hover_focus_style(c)
		else:
			_set_focus_mode(c, Control.FOCUS_NONE)
	for c in _borrowed_focus.keys():
		if not is_instance_valid(c) or not seen.has(c):
			_restore_focus_mode(c)
	_reachable = reachable

	var focused := _focused_control()
	if focused != null and reachable.has(focused):
		_last_focused = focused
		_sync_backdrop()
		return
	if focused != null:
		focused.release_focus()
	_focus_best(reachable)
	_sync_backdrop()


func move_focus_in_direction(from: Control, side: int, is_repeat := false) -> bool:
	refresh_focus_scope()
	var target: Control = null
	var scope: Node = _active_modal if _active_modal != null and is_instance_valid(_active_modal) else get_tree().current_scene
	var nav_owner: Node = scope
	if nav_owner != null and not nav_owner.has_method(&"gamepad_next_focus") and nav_owner.get_parent() != null and nav_owner.get_parent().has_method(&"gamepad_next_focus"):
		nav_owner = nav_owner.get_parent()
	if nav_owner != null and nav_owner.has_method(&"gamepad_next_focus"):
		var custom = nav_owner.gamepad_next_focus(from, side, is_repeat)
		if custom == from:
			return false
		if custom is Control and is_instance_valid(custom) and _reachable.has(custom):
			target = custom as Control
	if target == null:
		target = _nearest_in_direction(from, side)
	if target == null:
		return false
	target.grab_focus()
	_last_focused = target
	_ensure_visible_in_scroll(target)
	if not (target.has_method(&"gamepad_owns_input")) and not target.has_method(&"is_drawing_tip"):
		AudioManager.play_sfx("button_hover")
	_sync_backdrop()
	return true


func _ensure_visible_in_scroll(target: Control) -> void:
	var at := target.get_parent()
	while at != null:
		if at is ScrollContainer:
			(at as ScrollContainer).ensure_control_visible(target)
		at = at.get_parent()


## Viewport-space center so CanvasLayer controls (PauseButton) and world-space
## controls (LevelHub / MainMenu) compare in the same coordinate space.
func _focus_point(c: Control) -> Vector2:
	if c.has_method(&"gamepad_focus_point"):
		return c.gamepad_focus_point()
	if c is TabBar:
		var bar := c as TabBar
		if bar.tab_count > 0:
			var tab_rect := bar.get_tab_rect(clampi(bar.current_tab, 0, bar.tab_count - 1))
			return (bar.get_global_transform_with_canvas() * tab_rect).get_center()
	return (c.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, c.size)).get_center()


func _nearest_in_direction(from: Control, side: int) -> Control:
	var origin := _focus_point(from)
	var best: Control = null
	var best_score := INF
	for c in _reachable:
		if c == from or not is_instance_valid(c):
			continue
		var delta := _focus_point(c) - origin
		var along := 0.0
		var across := 0.0
		match side:
			SIDE_LEFT:
				along = -delta.x
				across = absf(delta.y)
			SIDE_RIGHT:
				along = delta.x
				across = absf(delta.y)
			SIDE_TOP:
				along = -delta.y
				across = absf(delta.x)
			SIDE_BOTTOM:
				along = delta.y
				across = absf(delta.x)
		if along <= 12.0 or along < across * 0.5:
			continue
		var score := along + across * 2.0
		if score < best_score:
			best_score = score
			best = c
	return best


func _focus_best(reachable: Array[Control]) -> void:
	if _last_focused != null and is_instance_valid(_last_focused) and reachable.has(_last_focused):
		_last_focused.grab_focus()
		return
	for c in reachable:
		if c.is_in_group(FIRST_FOCUS_GROUP):
			c.grab_focus()
			_last_focused = c
			return
	if not reachable.is_empty():
		reachable[0].grab_focus()
		_last_focused = reachable[0]


func _ensure_backdrop() -> Panel:
	if _backdrop != null and is_instance_valid(_backdrop):
		return _backdrop
	_backdrop = Panel.new()
	_backdrop.name = "ControllerSelectionBackdrop"
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.focus_mode = Control.FOCUS_NONE
	_backdrop.show_behind_parent = true
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(28)
	style.corner_detail = 16
	style.anti_aliasing = true
	style.set_border_width_all(6)
	_backdrop.add_theme_stylebox_override(&"panel", style)
	_apply_backdrop_colors(Profile.get_option("dark_mode"))
	return _backdrop


func _apply_backdrop_colors(is_dark: bool) -> void:
	if _backdrop == null or not is_instance_valid(_backdrop):
		return
	var style := _backdrop.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null:
		return
	if is_dark:
		style.bg_color = Color(0.18, 0.62, 0.78, 0.36)
		style.border_color = Color(0.671, 1.0, 0.82, 0.85)
	else:
		style.bg_color = Color(0.055, 0.31, 0.50, 0.42)
		style.border_color = Color(0.035, 0.212, 0.349, 0.85)


func _on_dark_mode_toggled(is_dark: bool) -> void:
	_apply_backdrop_colors(is_dark)
	_apply_toast_colors(is_dark)
	_invalidate_glyphs()


func _detach_backdrop() -> void:
	if _backdrop != null and is_instance_valid(_backdrop):
		_backdrop.hide()
		var p := _backdrop.get_parent()
		if p != null:
			p.remove_child(_backdrop)
	_backdrop_owner = null


func _has_native_focus_style(c: Control) -> bool:
	if c is Button:
		return not (c as Button).flat
	if c is TabBar:
		return true
	if c is TextureButton:
		return not (c as TextureButton).toggle_mode and (c as TextureButton).texture_focused != null
	return false


func _apply_hover_focus_style(c: Control) -> void:
	if _borrowed_focus_styles.has(c):
		return
	var saved := {}
	if c is SpinBox:
		var le := (c as SpinBox).get_line_edit()
		if le != null and le.focus_mode != Control.FOCUS_NONE:
			saved["spinbox_le_focus"] = le.focus_mode
			le.focus_mode = Control.FOCUS_NONE
	elif c is TextureButton:
		var tb := c as TextureButton
		if not tb.toggle_mode and tb.texture_hover != null and tb.texture_focused == null:
			saved["texture_focused"] = null
			tb.texture_focused = tb.texture_hover
	elif c is Button:
		var b := c as Button
		if b.has_theme_stylebox_override(&"hover") and not b.has_theme_stylebox_override(&"focus"):
			saved["style_focus"] = true
			b.add_theme_stylebox_override(&"focus", b.get_theme_stylebox(&"hover"))
		elif b.flat and not b.has_theme_stylebox_override(&"focus"):
			saved["style_focus"] = true
			b.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
		if b.has_theme_color_override(&"icon_hover_color") and not b.has_theme_color_override(&"icon_focus_color"):
			saved["icon_focus_color"] = true
			b.add_theme_color_override(&"icon_focus_color", b.get_theme_color(&"icon_hover_color"))
	if not saved.is_empty():
		_borrowed_focus_styles[c] = saved


func _restore_hover_focus_style(c) -> void:
	if not _borrowed_focus_styles.has(c):
		return
	var saved: Dictionary = _borrowed_focus_styles[c]
	if is_instance_valid(c):
		if saved.has("spinbox_le_focus") and c is SpinBox:
			var le := (c as SpinBox).get_line_edit()
			if le != null:
				le.focus_mode = saved["spinbox_le_focus"]
		if saved.has("texture_focused") and c is TextureButton:
			(c as TextureButton).texture_focused = saved["texture_focused"]
		if saved.has("style_focus") and c is Button:
			(c as Button).remove_theme_stylebox_override(&"focus")
		if saved.has("icon_focus_color") and c is Button:
			(c as Button).remove_theme_color_override(&"icon_focus_color")
	_borrowed_focus_styles.erase(c)


func _sync_backdrop() -> void:
	var focused := _focused_control()
	if not using_gamepad or focused == null or not is_instance_valid(focused) \
		or focused.has_method(&"gamepad_owns_input") \
		or focused.has_method(&"toggle_fade") \
		or focused.has_method(&"is_drawing_tip") \
		or _has_native_focus_style(focused):
		_detach_backdrop()
		return
	var bd := _ensure_backdrop()
	if _backdrop_owner != focused or bd.get_parent() != focused:
		var prev_parent := bd.get_parent()
		if prev_parent != null:
			prev_parent.remove_child(bd)
		focused.add_child(bd)
		focused.move_child(bd, 0)
		_backdrop_owner = focused
	bd.visible = true
	var scale_abs := Vector2(
		maxf(absf(focused.get_global_transform_with_canvas().get_scale().x), 0.1),
		maxf(absf(focused.get_global_transform_with_canvas().get_scale().y), 0.1)
	)
	if focused is TabBar:
		var bar := focused as TabBar
		bd.show_behind_parent = false
		if bar.tab_count > 0:
			var tab_rect := bar.get_tab_rect(clampi(bar.current_tab, 0, bar.tab_count - 1))
			bd.position = tab_rect.position
			bd.size = tab_rect.size
		else:
			bd.hide()
	elif focused.clip_contents or focused is LineEdit or focused is TextEdit:
		bd.show_behind_parent = false
		bd.position = Vector2.ZERO
		bd.size = focused.size
	else:
		var pad := Vector2(
			clampf(20.0 / scale_abs.x, 8.0, 48.0),
			clampf(14.0 / scale_abs.y, 8.0, 48.0)
		)
		bd.show_behind_parent = true
		bd.position = -pad
		bd.size = focused.size + pad * 2.0


func _set_focus_mode(c: Control, mode: Control.FocusMode) -> void:
	if c.focus_mode == mode:
		return
	if not _borrowed_focus.has(c):
		_borrowed_focus[c] = c.focus_mode
	if mode == Control.FOCUS_NONE and c.has_focus():
		c.release_focus()
	c.focus_mode = mode


func _restore_focus_mode(c) -> void:
	_restore_hover_focus_style(c)
	if is_instance_valid(c):
		if c.has_focus():
			c.release_focus()
		c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.erase(c)


func _enter_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	refresh_focus_scope()


func _leave_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_detach_backdrop()
	_editing_text_field = null
	_reachable = []
	_active_modal = null
	_stick_dir = Vector2i.ZERO
	_dpad_dir = Vector2i.ZERO
	var focused := _focused_control()
	if focused != null:
		_last_focused = focused
		focused.release_focus()
	for c in _borrowed_focus_styles.keys():
		_restore_hover_focus_style(c)
	for c in _borrowed_focus.keys():
		if is_instance_valid(c):
			c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.clear()


func _focused_control() -> Control:
	var vp := get_viewport()
	return vp.gui_get_focus_owner() if vp != null else null


func reset_focus_memory() -> void:
	_last_focused = null
	_active_modal = null
	_editing_text_field = null
	_detach_backdrop()
	if using_gamepad:
		refresh_focus_scope()
