extends Node

## Manages seamless mouse/controller switching, Steam Input glyphs,
## viewport-space menu focus navigation, Steam Deck virtual keyboard,
## and the rounded blueish selection backdrop behind focused UI items.

signal device_changed(using_gamepad: bool)
signal glyphs_changed()

const STICK_DEADZONE := 0.5
const STICK_ACTION_DEADZONE := 0.2
const RSTICK_SCROLL_DEADZONE := 0.25
const RSTICK_SCROLL_SPEED := 1600.0
const NAV_FIRST_DELAY := 0.35
const NAV_REPEAT_INTERVAL := 0.10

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
		device_changed.emit(using_gamepad)

var active_device := -1

# Control -> the focus_mode the scene had, for putting it back.
var _borrowed_focus: Dictionary = {}
var _reachable: Array[Control] = []
var _last_focused: Control = null
var _active_modal: Node = null
var _nav_direction := Vector2i.ZERO
var _nav_countdown := 0.0
var _glyph_cache: Dictionary = {}
var _editing_text_field: Control = null
var _steam_kb_open := false
var _steam_kb_target: Control = null
var _backdrop: Panel = null
var _backdrop_owner: Control = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Global.is_mobile:
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		return
	_bind_gamepad_buttons()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	SteamManager.input_devices_changed.connect(_invalidate_glyphs)
	Profile.dark_mode_toggled.connect(_on_dark_mode_toggled)
	if SteamManager.enabled:
		SteamManager.steam.floating_gamepad_text_input_dismissed.connect(_on_floating_kb_dismissed)
		SteamManager.steam.gamepad_text_input_dismissed.connect(_on_gamepad_kb_dismissed)


func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_invalidate_glyphs()


func _invalidate_glyphs() -> void:
	_glyph_cache.clear()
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
	var svg_path: String = steam.getGlyphSVGForActionOrigin(origin, steam.INPUT_GLYPH_STYLE_KNOCKOUT)
	if not svg_path.is_empty() and FileAccess.file_exists(svg_path):
		var svg_data := FileAccess.get_file_as_string(svg_path)
		if not svg_data.is_empty():
			var img := Image.new()
			if img.load_svg_from_string(svg_data, 2.0) == OK:
				return ImageTexture.create_from_image(img)
	var png_path: String = steam.getGlyphPNGForActionOrigin(origin, steam.INPUT_GLYPH_SIZE_LARGE, 0)
	if not png_path.is_empty() and FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if event.pressed:
			var device_changed_id := active_device != event.device
			active_device = event.device
			if device_changed_id:
				_invalidate_glyphs()
			using_gamepad = true
			if _handle_text_field_button(event as InputEventJoypadButton):
				return
	elif event is InputEventMouseMotion:
		if using_gamepad:
			get_viewport().set_input_as_handled()
		return
	elif event is InputEventMouseButton:
		if event.pressed:
			using_gamepad = false
			if event.button_index == MOUSE_BUTTON_LEFT and _should_auto_open_steam_kb():
				call_deferred(&"_maybe_open_kb_for_focused")
	elif event is InputEventScreenTouch:
		if event.pressed:
			using_gamepad = false
			if _should_auto_open_steam_kb():
				call_deferred(&"_maybe_open_kb_for_focused")
	elif event is InputEventKey:
		if event.pressed and not event.echo:
			if not _steam_kb_open and _editing_text_field == null:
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


func _end_text_edit() -> void:
	if _editing_text_field != null and is_instance_valid(_editing_text_field):
		if _editing_text_field is LineEdit:
			(_editing_text_field as LineEdit).unedit()
	_editing_text_field = null
	if _steam_kb_open and SteamManager.enabled:
		SteamManager.steam.dismissFloatingGamepadTextInput()
		_steam_kb_open = false


func _on_line_edit_submitted(_text: String) -> void:
	_editing_text_field = null


func _on_floating_kb_dismissed() -> void:
	_steam_kb_open = false
	if _editing_text_field != null and is_instance_valid(_editing_text_field) and _editing_text_field is LineEdit:
		(_editing_text_field as LineEdit).unedit()
	_editing_text_field = null


func _on_gamepad_kb_dismissed(submitted: bool, entered_text: String, _app_id: int) -> void:
	_steam_kb_open = false
	if submitted and _steam_kb_target != null and is_instance_valid(_steam_kb_target):
		if _steam_kb_target is LineEdit:
			var le := _steam_kb_target as LineEdit
			le.text = entered_text
			le.text_changed.emit(entered_text)
		elif _steam_kb_target is TextEdit:
			var te := _steam_kb_target as TextEdit
			te.text = entered_text
			te.text_changed.emit()
	_steam_kb_target = null
	_editing_text_field = null


## Runs after GridView, PaintManager, Slider, TabBar and PopupMenu have had
## first chance at the event.
func _unhandled_input(event: InputEvent) -> void:
	if not using_gamepad or _has_open_popup():
		return
	var focused := _focused_control()
	if focused == null:
		return
	if _editing_text_field == focused:
		return
	for action in DIRECTIONS:
		if event.is_action_pressed(action, true):
			var side: int = DIRECTIONS[action]
			if focused is ScrollContainer and (side == SIDE_TOP or side == SIDE_BOTTOM):
				if _step_scroll_container(focused as ScrollContainer, -1 if side == SIDE_TOP else 1):
					get_viewport().set_input_as_handled()
					return
			if move_focus_in_direction(focused, side):
				get_viewport().set_input_as_handled()
			return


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


func _pencil_owns_stick() -> bool:
	var focused := _focused_control()
	if focused == null or not focused.has_method(&"gamepad_owns_stick"):
		return false
	return focused.gamepad_owns_stick()


func _held_nav_direction() -> Vector2i:
	var held := Vector2.ZERO
	if not _pencil_owns_stick():
		held = read_stick()
	for device in Input.get_connected_joypads():
		for button in DPAD_DIRECTIONS:
			if Input.is_joy_button_pressed(device, button):
				held += Vector2(DPAD_DIRECTIONS[button])
	if absf(held.x) < STICK_DEADZONE and absf(held.y) < STICK_DEADZONE:
		return Vector2i.ZERO
	if absf(held.x) >= absf(held.y):
		return Vector2i(int(signf(held.x)), 0)
	return Vector2i(0, int(signf(held.y)))


func _dir_to_side(dir: Vector2i) -> int:
	if dir.x < 0:
		return SIDE_LEFT
	if dir.x > 0:
		return SIDE_RIGHT
	if dir.y < 0:
		return SIDE_TOP
	return SIDE_BOTTOM


func _repeat_navigation(dt: float) -> void:
	if _has_open_popup() or _editing_text_field != null:
		_nav_direction = Vector2i.ZERO
		return
	var direction := _held_nav_direction()
	if direction != _nav_direction:
		_nav_direction = direction
		_nav_countdown = NAV_FIRST_DELAY
		return
	if direction == Vector2i.ZERO:
		return
	_nav_countdown -= dt
	if _nav_countdown > 0.0:
		return
	_nav_countdown = NAV_REPEAT_INTERVAL
	var focused := _focused_control()
	if focused == null:
		return
	if focused.has_method(&"gamepad_step") and focused.gamepad_step(direction):
		return
	if focused is Slider and direction.x != 0:
		var slider := focused as Slider
		slider.value = clampf(slider.value + slider.step * direction.x, slider.min_value, slider.max_value)
		return
	if focused is TabBar and direction.x != 0:
		var bar := focused as TabBar
		if bar.tab_count > 0:
			bar.current_tab = posmod(bar.current_tab + direction.x, bar.tab_count)
		return
	if focused is ScrollContainer and direction.y != 0:
		if _step_scroll_container(focused as ScrollContainer, direction.y):
			return
	move_focus_in_direction(focused, _dir_to_side(direction))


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
	_repeat_navigation(dt)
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
	if c is BaseButton or c is TabBar or c is Slider or c is LineEdit or c is TextEdit:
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


func move_focus_in_direction(from: Control, side: int) -> bool:
	refresh_focus_scope()
	var target := _nearest_in_direction(from, side)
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
		if along <= 1.0:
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


func _detach_backdrop() -> void:
	if _backdrop != null and is_instance_valid(_backdrop):
		_backdrop.hide()
		var p := _backdrop.get_parent()
		if p != null:
			p.remove_child(_backdrop)
	_backdrop_owner = null


func _sync_backdrop() -> void:
	var focused := _focused_control()
	if not using_gamepad or focused == null or not is_instance_valid(focused) \
		or focused.has_method(&"gamepad_owns_input") \
		or focused.has_method(&"toggle_fade") \
		or focused.has_method(&"is_drawing_tip"):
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
	_nav_direction = Vector2i.ZERO
	var focused := _focused_control()
	if focused != null:
		_last_focused = focused
		focused.release_focus()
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
