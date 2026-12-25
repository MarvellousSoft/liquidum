class_name BrushPickerGamepadUI
extends RefCounted

## Manages BrushPicker's controller glyphs, focus-skip access in puzzle mode,
## toolbar focus ordering, and marker-mode gamepad shortcuts.

const GLYPH_SIZE := 85.0
const MARKER_COLOR_GLYPH_HEIGHT := 72.0
const MARKER_ACTION_GLYPH_HEIGHT := 76.0
const MARKER_TOGGLE_GLYPH_HEIGHT := 104.0
const DPAD_GLYPH_HEIGHT := 96.0

var _picker: Control
var _brush_glyphs := {}
var _dpad_left: GamepadGlyph = null
var _dpad_right: GamepadGlyph = null


func _init(picker: Control) -> void:
	_picker = picker


func setup() -> void:
	Profile.invert_mouse_changed.connect(_on_invert_mouse_changed)
	ControllerManager.device_changed.connect(_on_device_changed)
	if Global.is_mobile:
		return
	for brush in _picker.Buttons:
		_brush_glyphs[brush] = GamepadGlyph.pin_below(_picker.Buttons[brush], "a", GLYPH_SIZE)
	GamepadGlyph.pin_pair_below(_picker.get_node("%MarkerColor"), "lb", "rb", MARKER_COLOR_GLYPH_HEIGHT)
	GamepadGlyph.pin_below(_picker.get_node("%Eraser"), "b", MARKER_ACTION_GLYPH_HEIGHT)
	GamepadGlyph.pin_below(_picker.get_node("%Visibility"), "x", MARKER_ACTION_GLYPH_HEIGHT)
	var clear_btn := _picker.get_node_or_null("CenterContainer/HBoxContainer/MarkerContainer/Buttons/Clear") as Control
	if clear_btn != null:
		GamepadGlyph.pin_below(clear_btn, "y", MARKER_ACTION_GLYPH_HEIGHT)
	GamepadGlyph.pin_below(_picker.get_node("%MarkerButton"), "back", MARKER_TOGGLE_GLYPH_HEIGHT)

	var hbox := _picker.get_node("CenterContainer/HBoxContainer") as HBoxContainer
	_dpad_left = GamepadGlyph.create_inline("dpad_left", DPAD_GLYPH_HEIGHT)
	hbox.add_child(_dpad_left)
	hbox.move_child(_dpad_left, 0)
	_dpad_right = GamepadGlyph.create_inline("dpad_right", DPAD_GLYPH_HEIGHT)
	hbox.add_child(_dpad_right)

	sync_focus_access()
	update_brush_glyphs()


func cleanup() -> void:
	if ControllerManager.device_changed.is_connected(_on_device_changed):
		ControllerManager.device_changed.disconnect(_on_device_changed)
	if Profile.invert_mouse_changed.is_connected(_on_invert_mouse_changed):
		Profile.invert_mouse_changed.disconnect(_on_invert_mouse_changed)


func sync_brush_button_pressed() -> void:
	var hide_selection: bool = not _picker.editor_mode and ControllerManager.using_gamepad
	for button in _picker.Buttons.keys():
		(_picker.Buttons[button] as BaseButton).set_pressed_no_signal(
			false if hide_selection else (button == _picker.selected_mode)
		)


func sync_focus_access() -> void:
	for path in ["%PanelContainer", "%MarkerContainer", "%MarkerButton"]:
		var node := _picker.get_node_or_null(path)
		if node == null:
			continue
		if _picker.editor_mode:
			if node.is_in_group(ControllerManager.SKIP_GROUP):
				node.remove_from_group(ControllerManager.SKIP_GROUP)
		else:
			if not node.is_in_group(ControllerManager.SKIP_GROUP):
				node.add_to_group(ControllerManager.SKIP_GROUP)
	var show_dpad: bool = _picker.editor_mode and not _picker.marker_mode_active
	if _dpad_left != null:
		_dpad_left.active = show_dpad
	if _dpad_right != null:
		_dpad_right.active = show_dpad


func update_brush_glyphs() -> void:
	if _brush_glyphs.is_empty():
		return
	var primary := ControllerManager.primary_glyph()
	var secondary := ControllerManager.secondary_glyph()
	if _picker.editor_mode:
		var selected: E.BrushMode = _picker.selected_mode
		var alt := E.BrushMode.Water if selected == E.BrushMode.Boat else E.BrushMode.Boat
		for brush in _brush_glyphs:
			var g: GamepadGlyph = _brush_glyphs[brush]
			if brush == selected:
				g.glyph = primary
				g.active = true
			elif brush == alt:
				g.glyph = "x"
				g.active = true
			else:
				g.active = false
		return
	var fixed_map := {
		E.BrushMode.Water: primary,
		E.BrushMode.NoWater: secondary,
		E.BrushMode.Boat: "x",
		E.BrushMode.NoBoat: "y",
	}
	for brush in _brush_glyphs:
		var g: GamepadGlyph = _brush_glyphs[brush]
		if fixed_map.has(brush) and _picker.Buttons[brush].visible:
			g.glyph = fixed_map[brush]
			g.active = true
		else:
			g.active = false


func get_ordered_focusables() -> Array[Control]:
	var out: Array[Control] = []
	if not _picker.visible:
		return out
	var container_path := "%MarkerContainer/Buttons" if _picker.marker_mode_active else "%PanelContainer/Buttons"
	GamepadNav.collect_usable_buttons(_picker.get_node_or_null(container_path), out)
	var marker_btn := _picker.get_node_or_null("%MarkerButton") as BaseButton
	if marker_btn != null and marker_btn.visible and not marker_btn.disabled:
		out.append(marker_btn)
	return out


func get_focus_target() -> Control:
	if not _picker.visible or not _picker.editor_mode:
		return null
	if _picker.marker_mode_active:
		var mc := _picker.get_node_or_null("%MarkerColor") as Control
		if mc != null and mc.visible:
			return mc
		var ordered := get_ordered_focusables()
		return ordered[0] if not ordered.is_empty() else null
	var valid: Array[E.BrushMode] = _picker.get_valid_buttons()
	for brush in valid:
		if _picker.Buttons[brush].button_pressed:
			return _picker.Buttons[brush]
	if not valid.is_empty():
		return _picker.Buttons[valid[0]]
	return null


func handle_marker_input(event: InputEvent) -> bool:
	if not _picker.marker_mode_active or not (event is InputEventJoypadButton) or not event.pressed:
		return false
	match (event as InputEventJoypadButton).button_index:
		JOY_BUTTON_LEFT_SHOULDER:
			_picker.pick_previous_marker_color()
		JOY_BUTTON_RIGHT_SHOULDER:
			_picker.pick_next_marker_color()
		JOY_BUTTON_X:
			_picker.switch_marker_visibility_mode()
		JOY_BUTTON_Y:
			_picker._on_clear_pressed()
		_:
			return false
	_picker.accept_event()
	return true


func _on_invert_mouse_changed(_on: bool) -> void:
	update_brush_glyphs()


func _on_device_changed(_using_gamepad: bool) -> void:
	sync_brush_button_pressed()
