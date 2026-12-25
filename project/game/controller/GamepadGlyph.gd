class_name GamepadGlyph
extends Control

## Displays a Steam Input glyph icon for a controller button.
## Hides automatically in mouse/keyboard mode or when Steam Input is unavailable.

@export var glyph: String = "a":
	set(value):
		if glyph == value:
			return
		glyph = value
		_sync_visibility()

## For the settings control list, which is read before picking up a controller.
@export var always_shown := false

## Hides the glyph while a gamepad is still in use, for a shortcut that only
## applies at that moment.
var active := true:
	set(value):
		if active == value:
			return
		active = value
		_sync_visibility()

enum PinMode { NONE, BELOW, BELOW_LEFT, BELOW_RIGHT }

const PIN_VERTICAL_GAP := 6.0

var _pin_mode: PinMode = PinMode.NONE
var _base_height: float = 0.0
var _pair_half_gap: float = 6.0


static func size_for_texture(tex: Texture2D, height: float) -> Vector2:
	if tex == null:
		return Vector2(height, height)
	var ts := tex.get_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return Vector2(height, height)
	var raw_aspect := ts.x / ts.y
	if raw_aspect <= 1.15:
		return Vector2(height, height)
	var width_mult := clampf(raw_aspect * 0.75, 1.0, 1.95)
	return Vector2(height * width_mult, height)


static func natural_size(which: String, height: float) -> Vector2:
	return size_for_texture(ControllerManager.get_glyph_texture(which), height)


## Inline glyph sized via custom_minimum_size for BoxContainer layouts.
static func create_inline(which: String, height: float, always_shown_ := false) -> GamepadGlyph:
	var node := GamepadGlyph.new()
	node.glyph = which
	node.always_shown = always_shown_
	node._base_height = height
	node.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node.custom_minimum_size = natural_size(which, height)
	return node


## Free-positioned glyph sized via Control.size (e.g., beside a TabBar).
static func create_floating(which: String, height: float) -> GamepadGlyph:
	var node := GamepadGlyph.new()
	node.glyph = which
	node._base_height = height
	node.size = natural_size(which, height)
	return node


## Sits a glyph centered under a button, for one whose sides are taken.
static func pin_below(button: Control, which: String, height := 90.0) -> GamepadGlyph:
	return _attach_pinned(button, which, height, PinMode.BELOW, 0.0)


## Sits two glyphs side by side centered underneath a button.
static func pin_pair_below(
	button: Control,
	left_which: String,
	right_which: String,
	height := 72.0,
	gap := 12.0
) -> Array[GamepadGlyph]:
	var half_gap := gap * 0.5
	return [
		_attach_pinned(button, left_which, height, PinMode.BELOW_LEFT, half_gap),
		_attach_pinned(button, right_which, height, PinMode.BELOW_RIGHT, half_gap),
	]


static func _attach_pinned(
	button: Control,
	which: String,
	height: float,
	mode: PinMode,
	half_gap: float
) -> GamepadGlyph:
	var node := GamepadGlyph.new()
	node.glyph = which
	node._base_height = height
	node._pin_mode = mode
	node._pair_half_gap = half_gap
	node.anchor_left = 0.5
	node.anchor_right = 0.5
	node.anchor_top = 1.0
	node.anchor_bottom = 1.0
	node._apply_layout_size(ControllerManager.get_glyph_texture(which))
	button.add_child(node)
	return node


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	if _base_height <= 0.0:
		_base_height = custom_minimum_size.y if custom_minimum_size.y > 0.0 else size.y
	_sync_visibility()


func _enter_tree() -> void:
	if not ControllerManager.device_changed.is_connected(_on_refresh):
		ControllerManager.device_changed.connect(_on_refresh)
	if not ControllerManager.glyphs_changed.is_connected(_on_refresh):
		ControllerManager.glyphs_changed.connect(_on_refresh)
	_sync_visibility()


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_on_refresh):
		ControllerManager.device_changed.disconnect(_on_refresh)
	if ControllerManager.glyphs_changed.is_connected(_on_refresh):
		ControllerManager.glyphs_changed.disconnect(_on_refresh)


func _on_refresh(_unused: Variant = null) -> void:
	_sync_visibility()


func _apply_layout_size(tex: Texture2D) -> void:
	if _base_height <= 0.0:
		return
	var wanted := size_for_texture(tex, _base_height)
	match _pin_mode:
		PinMode.BELOW:
			offset_left = -wanted.x * 0.5
			offset_right = wanted.x * 0.5
			offset_top = PIN_VERTICAL_GAP
			offset_bottom = PIN_VERTICAL_GAP + wanted.y
		PinMode.BELOW_LEFT:
			offset_left = -wanted.x - _pair_half_gap
			offset_right = -_pair_half_gap
			offset_top = PIN_VERTICAL_GAP
			offset_bottom = PIN_VERTICAL_GAP + wanted.y
		PinMode.BELOW_RIGHT:
			offset_left = _pair_half_gap
			offset_right = _pair_half_gap + wanted.x
			offset_top = PIN_VERTICAL_GAP
			offset_bottom = PIN_VERTICAL_GAP + wanted.y
		_:
			if custom_minimum_size.y > 0.0:
				custom_minimum_size = wanted
			else:
				size = wanted


func _sync_visibility() -> void:
	var tex := ControllerManager.get_glyph_texture(glyph)
	if tex != null and _base_height > 0.0:
		_apply_layout_size(tex)
	visible = active and tex != null and (always_shown or ControllerManager.using_gamepad)
	queue_redraw()


func _draw() -> void:
	var tex := ControllerManager.get_glyph_texture(glyph)
	if tex == null:
		return
	var tex_size := tex.get_size()
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return
	var pad := minf(size.x, size.y) * 0.04
	var avail := Vector2(maxf(size.x - pad * 2.0, 1.0), maxf(size.y - pad * 2.0, 1.0))
	var scale_f := minf(avail.x / tex_size.x, avail.y / tex_size.y)
	var draw_size := tex_size * scale_f
	var draw_pos := (size - draw_size) * 0.5
	draw_texture_rect(tex, Rect2(draw_pos + Vector2(2.0, 3.0), draw_size), false, Color(0.0, 0.0, 0.0, 0.28))
	draw_texture_rect(tex, Rect2(draw_pos, draw_size), false, Color.WHITE)
