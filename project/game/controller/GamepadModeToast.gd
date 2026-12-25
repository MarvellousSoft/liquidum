class_name GamepadModeToast
extends RefCounted

## Floating bottom-right notification banner shown when switching between
## controller and keyboard/mouse input.

const FONT_SIZE := 44
const FADE_IN_DURATION := 0.15
const HOLD_DURATION := 1.6
const FADE_OUT_DURATION := 0.45

var _owner: Node
var _layer: CanvasLayer = null
var _panel: PanelContainer = null
var _label: Label = null
var _tween: Tween = null


func _init(owner_node: Node) -> void:
	_owner = owner_node


func show_mode(is_gamepad: bool) -> void:
	if Global.is_mobile:
		return
	_ensure_ui()
	_label.text = GamepadNav.tr_fallback("CONTROLLER_DETECTED", "Controller detected") \
		if is_gamepad else GamepadNav.tr_fallback("KEYBOARD_DETECTED", "Keyboard detected")
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_panel.show()
	_panel.modulate.a = 0.0
	_tween = _owner.create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_property(_panel, "modulate:a", 1.0, FADE_IN_DURATION)
	_tween.tween_interval(HOLD_DURATION)
	_tween.tween_property(_panel, "modulate:a", 0.0, FADE_OUT_DURATION)
	_tween.tween_callback(_panel.hide)


func apply_colors(is_dark: bool) -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	GamepadNav.apply_floating_panel_colors(_panel, is_dark, 0.92, 0.90, 0.7, 0.55)
	if _label != null and is_instance_valid(_label):
		_label.add_theme_color_override(&"font_color", GamepadNav.FLOATING_TEXT_COLOR)


func _ensure_ui() -> void:
	if _layer != null and is_instance_valid(_layer):
		return
	_layer = CanvasLayer.new()
	_layer.name = "ControllerModeToastLayer"
	_layer.layer = 10
	_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	_owner.add_child(_layer)

	_panel = PanelContainer.new()
	_panel.name = "ControllerModeToast"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.focus_mode = Control.FOCUS_NONE
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_right = -40.0
	_panel.offset_bottom = -36.0
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_panel.add_theme_stylebox_override(&"panel", GamepadNav.create_floating_panel_style(18, 28.0, 14.0, 3))
	_panel.modulate.a = 0.0
	_panel.hide()
	_layer.add_child(_panel)

	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_override(&"font", GamepadNav.TOAST_FONT)
	_label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	_panel.add_child(_label)

	apply_colors(Profile.get_option("dark_mode"))
