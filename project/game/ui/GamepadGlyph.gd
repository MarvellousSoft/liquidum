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

const CAP_GLYPHS := ["lb", "rb", "lt", "rt", "start", "back"]
const BACKING_COLOR := Color(0.0, 0.035, 0.141, 0.82)
const TINT_COLOR := Color("#d9ffe2")


static func natural_size(which: String, height: float) -> Vector2:
	var is_cap := which in CAP_GLYPHS
	return Vector2(height * (1.35 if is_cap else 1.0), height)


## Hangs a glyph off a button's top-right corner, outside it so that it never
## covers the label.
static func pin_to(button: Control, which: String, height := 90.0) -> GamepadGlyph:
	var node := GamepadGlyph.new()
	node.glyph = which
	var wanted := natural_size(which, height)
	node.anchor_left = 1.0
	node.anchor_right = 1.0
	node.offset_left = -wanted.x * 0.15
	node.offset_right = wanted.x * 0.85
	node.offset_top = -wanted.y * 0.5
	node.offset_bottom = wanted.y * 0.5
	button.add_child(node)
	return node


## Sits a glyph under a button, for one whose sides are taken.
static func pin_below(button: Control, which: String, height := 90.0) -> GamepadGlyph:
	var node := GamepadGlyph.new()
	node.glyph = which
	var wanted := natural_size(which, height)
	node.anchor_left = 0.5
	node.anchor_right = 0.5
	node.anchor_top = 1.0
	node.anchor_bottom = 1.0
	node.offset_left = -wanted.x / 2.0
	node.offset_right = wanted.x / 2.0
	node.offset_top = 6.0
	node.offset_bottom = 6.0 + wanted.y
	button.add_child(node)
	return node


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	ControllerManager.device_changed.connect(_on_refresh)
	ControllerManager.glyphs_changed.connect(_on_refresh)
	_sync_visibility()


func _on_refresh(_unused: Variant = null) -> void:
	_sync_visibility()


func _sync_visibility() -> void:
	var tex := ControllerManager.get_glyph_texture(glyph)
	visible = active and tex != null and (always_shown or ControllerManager.using_gamepad)
	queue_redraw()


func _draw() -> void:
	var tex := ControllerManager.get_glyph_texture(glyph)
	if tex == null:
		return
	var tex_size := tex.get_size()
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return
	var pad := minf(size.x, size.y) * 0.08
	var avail := Vector2(maxf(size.x - pad * 2.0, 1.0), maxf(size.y - pad * 2.0, 1.0))
	var scale_f := minf(avail.x / tex_size.x, avail.y / tex_size.y)
	var draw_size := tex_size * scale_f
	var draw_pos := (size - draw_size) * 0.5
	var center := size * 0.5
	if glyph in CAP_GLYPHS:
		var bg := Rect2(draw_pos - Vector2(pad, pad * 0.6), draw_size + Vector2(pad * 2.0, pad * 1.2))
		var style := StyleBoxFlat.new()
		style.bg_color = BACKING_COLOR
		style.set_corner_radius_all(int(minf(bg.size.x, bg.size.y) * 0.25))
		draw_style_box(style, bg)
	else:
		draw_circle(center, minf(draw_size.x, draw_size.y) * 0.5 + pad * 0.5, BACKING_COLOR)
	draw_texture_rect(tex, Rect2(draw_pos, draw_size), false, TINT_COLOR)
