class_name GamepadGlyph
extends Control

## A picture of one gamepad button, drawn next to whatever it does. Shown only
## while a gamepad is in use, in the shapes of whichever pad is in hand.

## Which button, as named in BUTTONS.
@export var glyph: String = "a":
	set(value):
		if glyph == value:
			return
		glyph = value
		queue_redraw()

const BUTTONS := {
	"a": {"shape": "face", "xbox": "A", "ps": "cross"},
	"b": {"shape": "face", "xbox": "B", "ps": "circle"},
	"x": {"shape": "face", "xbox": "X", "ps": "square"},
	"y": {"shape": "face", "xbox": "Y", "ps": "triangle"},
	"lb": {"shape": "cap", "xbox": "LB", "ps": "L1"},
	"rb": {"shape": "cap", "xbox": "RB", "ps": "R1"},
	"lt": {"shape": "cap", "xbox": "LT", "ps": "L2"},
	"rt": {"shape": "cap", "xbox": "RT", "ps": "R2"},
	"back": {"shape": "cap", "xbox": "BACK", "ps": "CREATE"},
}

const XBOX_COLORS := {
	"A": Color("#62b54a"),
	"B": Color("#d14b3d"),
	"X": Color("#3b7dd8"),
	"Y": Color("#e8b52b"),
}
const PS_COLORS := {
	"cross": Color("#5b8fd4"),
	"circle": Color("#d9566b"),
	"square": Color("#d96fb2"),
	"triangle": Color("#4fc0a0"),
}
const CAP_COLOR := Color("#3f4654")
const INK := Color.WHITE
const EDGE := Color(0, 0, 0, 0.65)

## For the settings' control list, which is read before picking a pad up.
@export var always_shown := false

## Hides the glyph while a gamepad is still in use, for a shortcut that only
## applies at that moment.
var active := true:
	set(value):
		if active == value:
			return
		active = value
		_sync_visibility()


## A keycap needs room for its name; a face button is a circle and wants a square.
static func natural_size(which: String, height: float) -> Vector2:
	var is_cap: bool = BUTTONS.get(which, BUTTONS["a"]).shape == "cap"
	return Vector2(height * (1.7 if is_cap else 1.0), height)


## Hangs a glyph off a button's top-right corner, outside it so that it never
## covers the label.
static func pin_to(button: Control, which: String, height := 90.0) -> GamepadGlyph:
	var glyph := GamepadGlyph.new()
	glyph.glyph = which
	var wanted := natural_size(which, height)
	glyph.anchor_left = 1.0
	glyph.anchor_right = 1.0
	glyph.offset_left = -wanted.x * 0.15
	glyph.offset_right = wanted.x * 0.85
	glyph.offset_top = -wanted.y * 0.5
	glyph.offset_bottom = wanted.y * 0.5
	button.add_child(glyph)
	return glyph


## Sits a glyph under a button, for one whose sides are taken.
static func pin_below(button: Control, which: String, height := 90.0) -> GamepadGlyph:
	var glyph := GamepadGlyph.new()
	glyph.glyph = which
	var wanted := natural_size(which, height)
	glyph.anchor_left = 0.5
	glyph.anchor_right = 0.5
	glyph.anchor_top = 1.0
	glyph.anchor_bottom = 1.0
	glyph.offset_left = -wanted.x / 2.0
	glyph.offset_right = wanted.x / 2.0
	glyph.offset_top = 6.0
	glyph.offset_bottom = 6.0 + wanted.y
	button.add_child(glyph)
	return glyph


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	ControllerManager.device_changed.connect(_on_device_changed)
	ControllerManager.pad_family_changed.connect(_on_family_changed)
	_sync_visibility()


func _on_device_changed(_using_gamepad: bool) -> void:
	_sync_visibility()


func _sync_visibility() -> void:
	visible = active and (always_shown or ControllerManager.using_gamepad)
	queue_redraw()


func _on_family_changed(_family: int) -> void:
	queue_redraw()


func _label() -> String:
	var entry: Dictionary = BUTTONS.get(glyph, BUTTONS["a"])
	if ControllerManager.pad_family == ControllerManager.PadFamily.PlayStation:
		return entry.ps
	return entry.xbox


func _is_face() -> bool:
	return BUTTONS.get(glyph, BUTTONS["a"]).shape == "face"


func _draw() -> void:
	if _is_face():
		_draw_face()
	else:
		_draw_cap()


func _draw_face() -> void:
	var middle := size / 2.0
	var radius := minf(size.x, size.y) / 2.0 - 3.0
	var label := _label()
	var color: Color = XBOX_COLORS.get(label, PS_COLORS.get(label, CAP_COLOR))
	draw_circle(middle, radius + 3.0, EDGE)
	draw_circle(middle, radius, color)
	if PS_COLORS.has(label):
		_draw_ps_shape(label, middle, radius * 0.52)
	else:
		_draw_centered_text(label, radius * 1.25)


func _draw_ps_shape(shape: String, middle: Vector2, r: float) -> void:
	var width := maxf(r * 0.28, 2.0)
	match shape:
		"cross":
			var d := Vector2(r, r) * 0.78
			draw_line(middle - d, middle + d, INK, width, true)
			draw_line(middle - Vector2(d.x, -d.y), middle + Vector2(d.x, -d.y), INK, width, true)
		"circle":
			draw_arc(middle, r * 0.82, 0.0, TAU, 32, INK, width, true)
		"square":
			var half := r * 0.72
			var corners := [
				middle + Vector2(-half, -half), middle + Vector2(half, -half),
				middle + Vector2(half, half), middle + Vector2(-half, half),
				middle + Vector2(-half, -half),
			]
			draw_polyline(PackedVector2Array(corners), INK, width, true)
		"triangle":
			var points := [
				middle + Vector2(0, -r * 0.9), middle + Vector2(r * 0.86, r * 0.62),
				middle + Vector2(-r * 0.86, r * 0.62), middle + Vector2(0, -r * 0.9),
			]
			draw_polyline(PackedVector2Array(points), INK, width, true)


func _draw_cap() -> void:
	var rect := Rect2(Vector2(1.5, size.y * 0.16), Vector2(size.x - 3.0, size.y * 0.68))
	draw_rect(rect.grow(3.0), EDGE, true)
	draw_rect(rect, CAP_COLOR, true)
	_draw_centered_text(_label(), rect.size.y * 0.74)


func _draw_centered_text(text: String, font_size: float) -> void:
	var font := get_theme_default_font()
	if font == null:
		return
	var fs := int(maxf(font_size, 8.0))
	var text_width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, fs).x
	var room := size.x * 0.82
	if text_width > room:
		fs = int(fs * room / text_width)
	var height := font.get_height(fs)
	var baseline := (size.y + height) / 2.0 - font.get_descent(fs)
	draw_string(font, Vector2(0, baseline), text, HORIZONTAL_ALIGNMENT_CENTER,
			size.x, fs, INK)
