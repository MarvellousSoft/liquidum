extends Control

const IMAGES = {
	"dark": {
		"picker_pressed": preload("res://assets/images/ui/brush/brush_picker_pressed_dark.png"),
		"picker_hover": preload("res://assets/images/ui/brush/brush_picker_hover_dark.png"),
	},
	"normal": {
		"picker_pressed": preload("res://assets/images/ui/brush/brush_picker_pressed.png"),
		"picker_hover": preload("res://assets/images/ui/brush/brush_picker_hover.png"),
	}
}
const MARKER_SIZES = [
	{
		"width": 15,
		"icon": preload("res://assets/images/ui/icons/small_brush.png"),
	},
	{
		"width": 20,
		"icon": preload("res://assets/images/ui/icons/medium_brush.png"),
	},
	{
		"width": 30,
		"icon": preload("res://assets/images/ui/icons/large_brush.png"),
	},
]
const MARKER_COLORS = [Color(1.0,0.416,0.416), Color(0.1,0.2,1.0), Color(1.0,0.95,0.45), Color("#3adc6b")]
const GLYPH_SIZE := 85.0
const GLYPH_MARGIN := 8.0

signal brushed_picked(mode : E.BrushMode)
signal marker_button_toggled(on : bool)
signal clear_markers
signal toggle_marker_visibility(off : bool)
signal toggle_marker_eraser(on : bool)
signal change_marker_width(width : float)
signal change_marker_color(color : Color)

var editor_mode := false
var active := true
var marker_color_idx = 0
var marker_size_idx = 0
var marker_mode_active = false
var _brush_glyphs := {}
var _cycle_prev: GamepadGlyph
var _cycle_next: GamepadGlyph
var _dpad_left: GamepadGlyph
var _dpad_right: GamepadGlyph
var _selected_mode: E.BrushMode = E.BrushMode.Water

@onready var Images = {
	"self": $CenterContainer/HBoxContainer/PanelContainer/Images,
	E.BrushMode.Water: $CenterContainer/HBoxContainer/PanelContainer/Images/Water,
	E.BrushMode.NoWater: $CenterContainer/HBoxContainer/PanelContainer/Images/NoWater,
	E.BrushMode.Boat: $CenterContainer/HBoxContainer/PanelContainer/Images/Boat,
	E.BrushMode.NoBoat: $CenterContainer/HBoxContainer/PanelContainer/Images/NoBoat,
	E.BrushMode.Wall: $CenterContainer/HBoxContainer/PanelContainer/Images/Wall,
	E.BrushMode.Block: $CenterContainer/HBoxContainer/PanelContainer/Images/Block,
	E.BrushMode.CellHints: $CenterContainer/HBoxContainer/PanelContainer/Images/CellHints,
}
@onready var ButtonsContainer = $CenterContainer/HBoxContainer/PanelContainer/Buttons
@onready var Buttons = {
	E.BrushMode.Water: $CenterContainer/HBoxContainer/PanelContainer/Buttons/Water,
	E.BrushMode.NoWater: $CenterContainer/HBoxContainer/PanelContainer/Buttons/NoWater,
	E.BrushMode.Boat: $CenterContainer/HBoxContainer/PanelContainer/Buttons/Boat,
	E.BrushMode.NoBoat: $CenterContainer/HBoxContainer/PanelContainer/Buttons/NoBoat,
	E.BrushMode.Wall: $CenterContainer/HBoxContainer/PanelContainer/Buttons/Wall,
	E.BrushMode.Block: $CenterContainer/HBoxContainer/PanelContainer/Buttons/Block,
	E.BrushMode.CellHints: $CenterContainer/HBoxContainer/PanelContainer/Buttons/CellHints,
}
@onready var AnimPlayer: AnimationPlayer = $AnimationPlayer

func _ready():
	%PanelContainer.visible = true
	%MarkerContainer.visible = false
	Profile.dark_mode_toggled.connect(_on_dark_mode_changed)
	Profile.invert_mouse_changed.connect(_on_invert_mouse_changed)
	ControllerManager.device_changed.connect(_on_device_changed)
	_on_dark_mode_changed(Profile.get_option("dark_mode"))
	setup(editor_mode, false)
	for button in E.BrushMode.values():
		(Buttons[button] as TextureButton).pressed.connect(_on_button_pressed.bind(button))
	_build_gamepad_glyphs()
	AnimPlayer.play("startup")


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_on_device_changed):
		ControllerManager.device_changed.disconnect(_on_device_changed)
	if Profile.invert_mouse_changed.is_connected(_on_invert_mouse_changed):
		Profile.invert_mouse_changed.disconnect(_on_invert_mouse_changed)


func _on_invert_mouse_changed(_on: bool) -> void:
	_update_brush_glyphs()


func _on_device_changed(_using_gamepad: bool) -> void:
	_sync_brush_button_pressed()


func _sync_brush_button_pressed() -> void:
	var hide_selection: bool = not editor_mode and ControllerManager.using_gamepad
	for button in Buttons.keys():
		(Buttons[button] as BaseButton).set_pressed_no_signal(false if hide_selection else (button == _selected_mode))


func _build_gamepad_glyphs() -> void:
	if Global.is_mobile:
		return
	for brush in Buttons:
		var button: Control = Buttons[brush]
		_brush_glyphs[brush] = GamepadGlyph.pin_below(button, "a", GLYPH_SIZE)
	# Anchor LB/RB directly under MarkerColor (no per-frame _process polling).
	var marker_color := %MarkerColor as Control
	var cap_size := GamepadGlyph.natural_size("lb", 72.0)
	_cycle_prev = _new_glyph("lb")
	_cycle_prev.size = cap_size
	_cycle_prev.anchor_left = 0.5
	_cycle_prev.anchor_right = 0.5
	_cycle_prev.anchor_top = 1.0
	_cycle_prev.anchor_bottom = 1.0
	_cycle_prev.offset_left = -cap_size.x - 6.0
	_cycle_prev.offset_right = -6.0
	_cycle_prev.offset_top = 6.0
	_cycle_prev.offset_bottom = 6.0 + cap_size.y
	marker_color.add_child(_cycle_prev)

	_cycle_next = _new_glyph("rb")
	_cycle_next.size = cap_size
	_cycle_next.anchor_left = 0.5
	_cycle_next.anchor_right = 0.5
	_cycle_next.anchor_top = 1.0
	_cycle_next.anchor_bottom = 1.0
	_cycle_next.offset_left = 6.0
	_cycle_next.offset_right = 6.0 + cap_size.x
	_cycle_next.offset_top = 6.0
	_cycle_next.offset_bottom = 6.0 + cap_size.y
	marker_color.add_child(_cycle_next)

	GamepadGlyph.pin_below(%Eraser, "b", 76.0)
	GamepadGlyph.pin_below(%Visibility, "x", 76.0)
	var clear_btn := get_node_or_null("CenterContainer/HBoxContainer/MarkerContainer/Buttons/Clear") as Control
	if clear_btn != null:
		GamepadGlyph.pin_below(clear_btn, "y", 76.0)

	GamepadGlyph.pin_below(%MarkerButton, "back", 104.0)
	var hbox := $CenterContainer/HBoxContainer as HBoxContainer
	_dpad_left = GamepadGlyph.new()
	_dpad_left.glyph = "dpad_left"
	_dpad_left.custom_minimum_size = Vector2(96.0, 96.0)
	_dpad_left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(_dpad_left)
	hbox.move_child(_dpad_left, 0)

	_dpad_right = GamepadGlyph.new()
	_dpad_right.glyph = "dpad_right"
	_dpad_right.custom_minimum_size = Vector2(96.0, 96.0)
	_dpad_right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(_dpad_right)
	_sync_gamepad_focus_access()
	_update_brush_glyphs()


func _new_glyph(which: String) -> GamepadGlyph:
	var glyph := GamepadGlyph.new()
	glyph.glyph = which
	glyph.size = GamepadGlyph.natural_size(which, GLYPH_SIZE)
	return glyph


func _selected_brush() -> E.BrushMode:
	return _selected_mode


func get_ordered_focusables() -> Array[Control]:
	var out: Array[Control] = []
	if not visible:
		return out
	var container_path := "%MarkerContainer/Buttons" if marker_mode_active else "%PanelContainer/Buttons"
	var container := get_node_or_null(container_path)
	if container != null:
		for child in container.get_children():
			if child is BaseButton and (child as BaseButton).visible and not (child as BaseButton).disabled:
				out.append(child as Control)
	if has_node("%MarkerButton") and %MarkerButton.visible and not %MarkerButton.disabled:
		out.append(%MarkerButton)
	return out


func get_focus_target() -> Control:
	if not visible:
		return null
	if marker_mode_active:
		var mc := get_node_or_null("%MarkerColor") as Control
		if mc != null and mc.visible:
			return mc
		var ordered := get_ordered_focusables()
		return ordered[0] if not ordered.is_empty() else null
	for brush in get_valid_buttons():
		if Buttons[brush].button_pressed:
			return Buttons[brush]
	var valid := get_valid_buttons()
	if not valid.is_empty():
		return Buttons[valid[0]]
	return null


func _sync_gamepad_focus_access() -> void:
	for node in [%PanelContainer, %MarkerContainer, %MarkerButton]:
		if node == null:
			continue
		if editor_mode:
			if node.is_in_group(ControllerManager.SKIP_GROUP):
				node.remove_from_group(ControllerManager.SKIP_GROUP)
		else:
			if not node.is_in_group(ControllerManager.SKIP_GROUP):
				node.add_to_group(ControllerManager.SKIP_GROUP)
	var show_dpad: bool = editor_mode and not marker_mode_active
	if _dpad_left != null:
		_dpad_left.active = show_dpad
	if _dpad_right != null:
		_dpad_right.active = show_dpad


func _update_brush_glyphs() -> void:
	if _brush_glyphs.is_empty():
		return
	var selected := _selected_brush()
	var inverted: bool = not Global.is_mobile and Profile.get_option("invert_mouse")
	var primary_glyph := "b" if inverted else "a"
	var secondary_glyph := "a" if inverted else "b"
	if editor_mode:
		var alt := E.BrushMode.Water if selected == E.BrushMode.Boat else E.BrushMode.Boat
		for brush in _brush_glyphs:
			var g: GamepadGlyph = _brush_glyphs[brush]
			if brush == selected:
				g.glyph = primary_glyph
				g.active = true
			elif brush == alt:
				g.glyph = "x"
				g.active = true
			else:
				g.active = false
		return
	var fixed_map := {
		E.BrushMode.Water: primary_glyph,
		E.BrushMode.NoWater: secondary_glyph,
		E.BrushMode.Boat: "x",
		E.BrushMode.NoBoat: "y",
	}
	for brush in _brush_glyphs:
		var g: GamepadGlyph = _brush_glyphs[brush]
		if fixed_map.has(brush) and Buttons[brush].visible:
			g.glyph = fixed_map[brush]
			g.active = true
		else:
			g.active = false


func _unhandled_input(event):
	if not active:
		return
	if marker_mode_active and event is InputEventJoypadButton and event.pressed:
		var btn := (event as InputEventJoypadButton).button_index
		if btn == JOY_BUTTON_LEFT_SHOULDER:
			pick_previous_marker_color()
			accept_event()
			return
		elif btn == JOY_BUTTON_RIGHT_SHOULDER:
			pick_next_marker_color()
			accept_event()
			return
		elif btn == JOY_BUTTON_X:
			switch_marker_visibility_mode()
			accept_event()
			return
		elif btn == JOY_BUTTON_Y:
			_on_clear_pressed()
			accept_event()
			return
	if event.is_action_pressed("pick_prev_brush"):
		if not marker_mode_active:
			pick_previous_brush()
		else:
			pick_previous_marker_color()
	elif event.is_action_pressed("pick_next_brush"):
		if not marker_mode_active:
			pick_next_brush()
		else:
			pick_next_marker_color()
	elif event.is_action_pressed("toggle_marker_mode"):
		%MarkerButton.button_pressed = not marker_mode_active
	if event is InputEventKey:
		if event.pressed and event.keycode >= KEY_1 and event.keycode <= KEY_9:
			var valid := get_valid_buttons()
			if event.keycode - KEY_1 < valid.size():
				_on_button_pressed(valid[event.keycode - KEY_1])


func set_paint_mode_visible(status : bool):
	%MarkerButton.visible = status


func nowater_finger_anim(should_show: bool) -> void:
	if should_show:
		%NoWater/FingerAnim.show()
	else:
		%NoWater/FingerAnim.queue_free()



func disable():
	active = false
	hide()


func setup(editor_mode_: bool, fast_mode: bool) -> void:
	editor_mode = editor_mode_
	for editor_button in [E.BrushMode.Wall, E.BrushMode.Block, E.BrushMode.CellHints]:
		Images[editor_button].set_visible(editor_mode)
		Buttons[editor_button].set_visible(editor_mode)
	for editor_button in [E.BrushMode.NoWater, E.BrushMode.NoBoat]:
		Images[editor_button].set_visible(not editor_mode)
		Buttons[editor_button].set_visible(not editor_mode)
	_selected_mode = E.BrushMode.Water
	_sync_brush_button_pressed()
	_sync_gamepad_focus_access()
	_update_brush_glyphs()
	custom_minimum_size = ButtonsContainer.size
	if fast_mode:
		AnimPlayer.advance(AnimPlayer.current_animation_length)


func enable_brush(brush_type : E.BrushMode) -> void:
	Images[brush_type].set_visible(true)
	Buttons[brush_type].set_visible(true)
	_update_brush_glyphs()


func disable_brush(brush_type : E.BrushMode) -> void:
	Images[brush_type].set_visible(false)
	Buttons[brush_type].set_visible(false)
	_update_brush_glyphs()


func get_valid_buttons() -> Array[E.BrushMode]:
	var valid_buttons: Array[E.BrushMode] = []
	for button_key in Buttons.keys():
		var button_node = Buttons[button_key]
		if button_node.visible:
			valid_buttons.push_back(button_key)
	return valid_buttons


func pick_next_brush() -> void:
	var valid_buttons := get_valid_buttons()
	assert(not valid_buttons.is_empty(), "No brush visible to pick next")
	
	var i = 0
	for button_key in valid_buttons:
		i += 1
		if button_key == _selected_mode:
			break
	i = i % valid_buttons.size()
	_on_button_pressed(valid_buttons[i])


func pick_previous_brush() -> void:
	var valid_buttons := get_valid_buttons()
	assert(not valid_buttons.is_empty(), "No brush visible to pick next")
	
	var i = valid_buttons.size() - 1
	for button_key in valid_buttons:
		if button_key == _selected_mode:
			break
		i += 1
	i = i % valid_buttons.size()
	_on_button_pressed(valid_buttons[i])


func unpress_marker_button():
	if %MarkerButton.button_pressed:
		%MarkerButton.button_pressed = false


func switch_eraser_mode():
	%Eraser.button_pressed = not %Eraser.button_pressed 


func switch_marker_visibility_mode():
	%Visibility.button_pressed = not %Visibility.button_pressed 


func return_marker_buttons_state():
	if %Eraser.button_pressed:
		switch_eraser_mode()
	if %Visibility.button_pressed:
		switch_marker_visibility_mode()


func pick_next_marker_color():
	return_marker_buttons_state()
	marker_color_idx = (marker_color_idx + 1)%MARKER_COLORS.size()
	var color = MARKER_COLORS[marker_color_idx]
	%MarkerColor.modulate = color
	change_marker_color.emit(color)


func pick_previous_marker_color():
	return_marker_buttons_state()
	marker_color_idx = (marker_color_idx - 1)%MARKER_COLORS.size()
	var color = MARKER_COLORS[marker_color_idx]
	%MarkerColor.modulate = color
	change_marker_color.emit(color)


func _on_button_pressed(mode: E.BrushMode):
	AudioManager.play_sfx("change_brush")
	if mode == E.BrushMode.NoWater and %NoWater.has_node("FingerAnim"):
		var player: AnimationPlayer = %NoWater/FingerAnim/AnimationPlayer
		if player.assigned_animation != "disappear":
			player.play(&"disappear")
	# Doing radio logic by hand since Godot`s isn`t working for some reason
	_selected_mode = mode
	_sync_brush_button_pressed()
	_update_brush_glyphs()
	brushed_picked.emit(mode)


func _on_dark_mode_changed(is_dark):
	var color = Global.get_color(is_dark)
	var images = IMAGES.dark if is_dark else IMAGES.normal
	%Boat.modulate = color.dark
	%Wall.modulate = color.dark
	%Block.modulate = color.dark
	%CellHints.modulate = color.dark
	%Water.material.set_shader_parameter(&"water_color", color.water_color)
	%Water.material.set_shader_parameter(&"depth_color", color.depth_color)
	%Water.material.set_shader_parameter(&"ray_value", color.ray_value)
	%NoBoat.self_modulate = color.dark
	for button in Buttons.values():
		button.texture_pressed = images.picker_pressed
		button.texture_hover = images.picker_hover


func _on_button_mouse_entered():
	AudioManager.play_sfx("button_hover")


func _on_marker_button_toggled(button_pressed):
	AudioManager.play_sfx("change_brush")
	marker_mode_active = button_pressed
	%PanelContainer.visible = not button_pressed
	%MarkerContainer.visible = button_pressed
	if marker_mode_active:
		return_marker_buttons_state()
	_sync_gamepad_focus_access()
	marker_button_toggled.emit(button_pressed)


func _on_clear_pressed():
	return_marker_buttons_state()
	AudioManager.play_sfx("button_pressed")
	clear_markers.emit()


func _on_visibility_toggled(button_pressed):
	if button_pressed:
		AudioManager.play_sfx("button_back")
		%Visibility.modulate.a = 0.5
	else:
		AudioManager.play_sfx("button_pressed")
		%Visibility.modulate.a = 1.0
	toggle_marker_visibility.emit(button_pressed)


func _on_eraser_toggled(button_pressed):
	AudioManager.play_sfx("button_pressed")
	toggle_marker_eraser.emit(button_pressed)


func _on_brush_color_pressed():
	pick_next_marker_color()


func _on_brush_size_pressed():
	return_marker_buttons_state()
	marker_size_idx = (marker_size_idx + 1)%MARKER_SIZES.size()
	var data = MARKER_SIZES[marker_size_idx]
	%MarkerSize.icon = data.icon
	change_marker_width.emit(data.width)
