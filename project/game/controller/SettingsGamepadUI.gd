class_name SettingsGamepadUI
extends RefCounted

## Manages SettingsScreen's gamepad controls list, tab-bar bumper glyphs,
## Invert A/B glyph label, bumper tab switching, and vertical focus navigation.

## The gamepad half of the control list. In code, not in the scene, so the two
## columns cannot drift out of step.
const GAMEPAD_CONTROLS := [
	{"glyphs": ["lstick"], "what": "PAD_GRID_MOVE"},
	{"glyphs": ["dpad"], "what": "PAD_TOOLBAR_NAV"},
	{"glyphs": ["a"], "what": "PLACE_BRUSH"},
	{"glyphs": ["b"], "what": "PLACE_NOWATER"},
	{"glyphs": ["x"], "what": "PLACE_BOAT"},
	{"glyphs": ["y"], "what": "PLACE_NOBOAT"},
	{"glyphs": ["lb", "rb"], "what": "PAD_UNDO_REDO"},
	{"glyphs": ["r3"], "what": "SHOW_PREVIEW"},
	{"glyphs": ["l3"], "what": "PAD_TOOLBAR"},
	{"glyphs": ["start"], "what": "SETTINGS_CONTROL"},
	{"glyphs": ["back"], "what": "TOGGLE_MARKER_MODE"},
	{"glyphs": ["lstick"], "what": "PAD_PENCIL_TIP"},
	{"glyphs": ["a"], "what": "PAD_WALL"},
]

## Both columns give a glyph row this height, so the two stay side by side.
const GLYPH_ROW_HEIGHT := 110.0
const INVERT_GLYPH_HEIGHT := 96.0
const TAB_GLYPH_HEIGHT := 96.0
const PAUSE_GLYPH_HEIGHT := 240.0

const CONTROL_COLUMNS := "Settings/CenterContainer/VBoxContainer/TabContainer/CONTROLS/VBox/Controls/ScrollContainer/HBoxContainer"
const CONTROLS_SCROLL_PATH := "Settings/CenterContainer/VBoxContainer/TabContainer/CONTROLS/VBox/Controls/ScrollContainer"
const TAB_CONTAINER_PATH := "Settings/CenterContainer/VBoxContainer/TabContainer"

var _screen: SettingsScreen
var _tab_prev: GamepadGlyph = null
var _tab_next: GamepadGlyph = null
var _keyboard_control_nodes: Array[Control] = []
var _gamepad_control_nodes: Array[Control] = []
var _invert_pad_box: HBoxContainer = null
var _invert_glyph_a: GamepadGlyph = null
var _invert_glyph_b: GamepadGlyph = null


func _init(screen: SettingsScreen) -> void:
	_screen = screen


func setup() -> void:
	_screen.get_node("Settings").add_to_group(ControllerManager.MODAL_GROUP)
	if Global.is_mobile:
		return
	GamepadGlyph.pin_below(_screen.PauseButton, "start", PAUSE_GLYPH_HEIGHT)
	_build_controls_list()
	_build_invert_controller_display()
	sync_controls_mode()
	_setup_tab_glyphs()
	if _screen.has_node(CONTROLS_SCROLL_PATH):
		_screen.get_node(CONTROLS_SCROLL_PATH).add_to_group(ControllerManager.FOCUSABLE_GROUP)


func cleanup() -> void:
	if ControllerManager.device_changed.is_connected(_on_device_or_glyphs_changed):
		ControllerManager.device_changed.disconnect(_on_device_or_glyphs_changed)
	if ControllerManager.glyphs_changed.is_connected(_on_device_or_glyphs_changed):
		ControllerManager.glyphs_changed.disconnect(_on_device_or_glyphs_changed)


func on_setup_values() -> void:
	sync_controls_mode()
	_position_tab_glyphs.call_deferred()


## Mobile lays the same list out as one grid, so it is left alone.
func handle_unhandled_input(event: InputEvent) -> void:
	if Global.is_mobile or not (event is InputEventJoypadButton) or not event.pressed:
		return
	var btn := (event as InputEventJoypadButton).button_index
	var settings_node := _screen.get_node("Settings")
	if btn == JOY_BUTTON_START:
		var parent := _screen.get_parent()
		var won: bool = parent != null and "game_won" in parent and bool(parent.get("game_won"))
		if not _screen.is_disabled and not won and not ControllerManager.has_blocking_modal(settings_node):
			_screen.toggle_pause()
			_screen.get_viewport().set_input_as_handled()
		return
	if not _screen.active or ControllerManager.has_blocking_modal(settings_node):
		return
	if (btn == JOY_BUTTON_LEFT_SHOULDER or btn == JOY_BUTTON_RIGHT_SHOULDER) and _screen.has_node(TAB_CONTAINER_PATH):
		var tabs := _screen.get_node(TAB_CONTAINER_PATH) as TabContainer
		var count := tabs.get_tab_count()
		if count > 0:
			var delta := -1 if btn == JOY_BUTTON_LEFT_SHOULDER else 1
			tabs.current_tab = posmod(tabs.current_tab + delta, count)
			ControllerManager.call_deferred(&"refresh_focus_scope")
		_screen.get_viewport().set_input_as_handled()


func next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	if not _screen.active or Global.is_mobile or not _screen.has_node(TAB_CONTAINER_PATH):
		return null
	var tabs := _screen.get_node(TAB_CONTAINER_PATH) as TabContainer
	var items: Array[Control] = []
	var bar := tabs.get_tab_bar()
	if bar != null and is_instance_valid(bar) and bar.visible:
		items.append(bar)
	var page := tabs.get_current_tab_control()
	if page != null:
		GamepadNav.collect_ordered_focusables(page, items, ControllerManager.FOCUSABLE_GROUP)
	for path in ["%BackButton", "%QuitButton"]:
		GamepadNav.append_usable(items, _screen.get_node_or_null(path))
	var idx := items.find(from)
	if idx == -1:
		return null
	match side:
		SIDE_BOTTOM:
			return GamepadNav.step_list(items, idx, 1, is_repeat)
		SIDE_TOP:
			return GamepadNav.step_list(items, idx, -1, is_repeat)
		SIDE_LEFT, SIDE_RIGHT:
			return from
	return null


func sync_controls_mode() -> void:
	if Global.is_mobile:
		return
	var is_pad := ControllerManager.using_gamepad
	for n in _keyboard_control_nodes:
		if is_instance_valid(n):
			n.visible = not is_pad
	for n in _gamepad_control_nodes:
		if is_instance_valid(n):
			n.visible = is_pad
	if _screen.has_node(CONTROLS_SCROLL_PATH):
		(_screen.get_node(CONTROLS_SCROLL_PATH) as ScrollContainer).scroll_vertical = 0
	_sync_invert_label(is_pad)


func _setup_tab_glyphs() -> void:
	if not _screen.has_node(TAB_CONTAINER_PATH):
		return
	var tabs := _screen.get_node(TAB_CONTAINER_PATH) as TabContainer
	var bar := tabs.get_tab_bar()
	if bar != null:
		bar.add_to_group(ControllerManager.OWN_TAB_SFX_GROUP)
	var settings_ctrl := _screen.get_node("Settings") as Control
	_tab_prev = GamepadGlyph.create_floating("lb", TAB_GLYPH_HEIGHT)
	settings_ctrl.add_child(_tab_prev)
	_tab_next = GamepadGlyph.create_floating("rb", TAB_GLYPH_HEIGHT)
	settings_ctrl.add_child(_tab_next)
	tabs.resized.connect(_schedule_position_tab_glyphs)
	tabs.tab_changed.connect(_on_tab_changed)
	tabs.visibility_changed.connect(_schedule_position_tab_glyphs)
	ControllerManager.device_changed.connect(_on_device_or_glyphs_changed)
	ControllerManager.glyphs_changed.connect(_on_device_or_glyphs_changed)


func _on_tab_changed(_tab: int) -> void:
	_schedule_position_tab_glyphs()


func _schedule_position_tab_glyphs() -> void:
	_position_tab_glyphs.call_deferred()


func _on_device_or_glyphs_changed(_unused: Variant = null) -> void:
	sync_controls_mode()
	_position_tab_glyphs.call_deferred()


func _position_tab_glyphs() -> void:
	if not is_instance_valid(_screen) or _tab_prev == null or _tab_next == null or not _screen.has_node(TAB_CONTAINER_PATH):
		return
	var tabs := _screen.get_node(TAB_CONTAINER_PATH) as TabContainer
	var bar := tabs.get_tab_bar()
	if bar == null or bar.tab_count <= 0:
		return
	var settings_ctrl := _screen.get_node("Settings") as Control
	var to_local := settings_ctrl.get_global_transform_with_canvas().affine_inverse() * bar.get_global_transform_with_canvas()
	var first_rect := to_local * bar.get_tab_rect(0)
	var last_rect := to_local * bar.get_tab_rect(bar.tab_count - 1)
	_tab_prev.position = Vector2(first_rect.position.x - _tab_prev.size.x - 20.0, first_rect.get_center().y - _tab_prev.size.y * 0.5)
	_tab_next.position = Vector2(last_rect.end.x + 20.0, last_rect.get_center().y - _tab_next.size.y * 0.5)


func _build_controls_list() -> void:
	if not _screen.has_node(CONTROL_COLUMNS):
		return
	var columns := _screen.get_node(CONTROL_COLUMNS)
	if columns.get_child_count() < 2:
		return
	var keys: Node = columns.get_child(0)
	var what: Node = columns.get_child(1)
	for col in [keys, what]:
		for child in col.get_children():
			if child is Control:
				_keyboard_control_nodes.append(child as Control)
	for row in GAMEPAD_CONTROLS:
		var cell := _new_glyph_cell(row.glyphs)
		var what_label := _add_control_row(keys, what, cell, row.what, GLYPH_ROW_HEIGHT)
		_gamepad_control_nodes.append(cell)
		_gamepad_control_nodes.append(what_label)


func _build_invert_controller_display() -> void:
	var container := _screen.get_node_or_null("%InvertMouseContainer")
	if container == null:
		return
	var orig_label := container.get_node_or_null("Label") as Label
	var font_size := orig_label.get_theme_font_size(&"font_size") if orig_label != null else -1

	_invert_pad_box = HBoxContainer.new()
	_invert_pad_box.add_theme_constant_override(&"separation", 16)
	_invert_pad_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_invert_pad_box.add_child(_make_invert_label("INVERT_CONTROLLER", font_size))

	_invert_glyph_a = GamepadGlyph.create_inline("a", INVERT_GLYPH_HEIGHT, true)
	_invert_pad_box.add_child(_invert_glyph_a)
	_invert_pad_box.add_child(_make_invert_label("/", font_size))
	_invert_glyph_b = GamepadGlyph.create_inline("b", INVERT_GLYPH_HEIGHT, true)
	_invert_pad_box.add_child(_invert_glyph_b)
	_invert_pad_box.hide()
	container.add_child(_invert_pad_box)


func _sync_invert_label(is_pad: bool) -> void:
	var container := _screen.get_node_or_null("%InvertMouseContainer")
	if container == null:
		return
	var lbl := container.get_node_or_null("Label") as Label
	if lbl == null:
		return
	if not is_pad:
		lbl.text = "INVERT_MOUSE"
		lbl.show()
		if _invert_pad_box != null:
			_invert_pad_box.hide()
		return
	var has_glyphs := ControllerManager.get_glyph_texture("a") != null and ControllerManager.get_glyph_texture("b") != null
	if has_glyphs and _invert_pad_box != null:
		lbl.hide()
		_invert_glyph_a.custom_minimum_size = GamepadGlyph.natural_size("a", INVERT_GLYPH_HEIGHT)
		_invert_glyph_b.custom_minimum_size = GamepadGlyph.natural_size("b", INVERT_GLYPH_HEIGHT)
		_invert_pad_box.show()
	else:
		if _invert_pad_box != null:
			_invert_pad_box.hide()
		var pair := ControllerManager.get_primary_secondary_labels()
		lbl.text = GamepadNav.tr_fallback("INVERT_CONTROLLER_TEXT", "Invert %s/%s") % [pair[0], pair[1]]
		lbl.show()


static func _make_invert_label(text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if font_size > 0:
		label.add_theme_font_size_override(&"font_size", font_size)
	return label


static func _new_glyph_cell(which: Array) -> Control:
	var box := HBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override(&"separation", 12)
	for button in which:
		box.add_child(GamepadGlyph.create_inline(str(button), GLYPH_ROW_HEIGHT, true))
	return box


static func _add_control_row(keys: Node, what: Node, cell: Control, what_text: String, height: float) -> Label:
	cell.custom_minimum_size.y = maxf(cell.custom_minimum_size.y, height)
	keys.add_child(cell)
	var what_label := Label.new()
	what_label.text = what_text
	what_label.custom_minimum_size.y = height
	what_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	what.add_child(what_label)
	return what_label
