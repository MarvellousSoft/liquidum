class_name GamepadCellHighlight
extends Control

## Draws the rounded fill and corner brackets indicating the gamepad cursor
## on a RegularCell (full cell or diagonal half-cell).

const CELL_SIZE := 500.0
const CORNER_RADIUS := 44.0
const CORNER_LEG := 132.0
const STROKE_WIDTH := 22.0
const FILL_COLOR_LIGHT := Color(0.14, 0.56, 0.84, 0.26)
const STROKE_COLOR_LIGHT := Color(0.055, 0.36, 0.62, 0.92)
const FILL_COLOR_DARK := Color(0.24, 0.76, 0.92, 0.24)
const STROKE_COLOR_DARK := Color(0.48, 0.92, 1.0, 0.92)

var shape: int = E.None
var fill_color := FILL_COLOR_LIGHT
var stroke_color := STROKE_COLOR_LIGHT


func _init() -> void:
	name = "ControllerSelect"
	size = Vector2(CELL_SIZE, CELL_SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func set_shape(which: int) -> void:
	if shape == which and visible == (which != E.None):
		return
	shape = which
	visible = (which != E.None)
	queue_redraw()


func update_dark_mode(is_dark: bool) -> void:
	fill_color = FILL_COLOR_DARK if is_dark else FILL_COLOR_LIGHT
	stroke_color = STROKE_COLOR_DARK if is_dark else STROKE_COLOR_LIGHT
	queue_redraw()


func _draw() -> void:
	if shape == E.None:
		return
	var pts := _shape_points(shape)
	if pts.is_empty():
		return
	draw_colored_polygon(_round_polygon(pts, CORNER_RADIUS), fill_color)
	var n := pts.size()
	for i in n:
		draw_polyline(
			_corner_bracket(pts[(i + n - 1) % n], pts[i], pts[(i + 1) % n]),
			stroke_color,
			STROKE_WIDTH,
			true
		)


static func _shape_points(which: int) -> PackedVector2Array:
	if which == E.Waters.Single:
		return PackedVector2Array([
			Vector2(24.0, 24.0),
			Vector2(476.0, 24.0),
			Vector2(476.0, 476.0),
			Vector2(24.0, 476.0),
		])
	var m := 28.0
	var h := CELL_SIZE - m
	var diag_in := 36.0
	match which:
		E.Waters.TopLeft:
			return PackedVector2Array([Vector2(m, m), Vector2(h - diag_in, m), Vector2(m, h - diag_in)])
		E.Waters.TopRight:
			return PackedVector2Array([Vector2(m + diag_in, m), Vector2(h, m), Vector2(h, h - diag_in)])
		E.Waters.BottomRight:
			return PackedVector2Array([Vector2(h, m + diag_in), Vector2(h, h), Vector2(m + diag_in, h)])
		E.Waters.BottomLeft:
			return PackedVector2Array([Vector2(m, m + diag_in), Vector2(h - diag_in, h), Vector2(m, h)])
	return PackedVector2Array()


## Only each corner is stroked, with a short leg running down the two edges
## that meet there, so every shape reads from its corners alone. The short
## diagonal of a half cell clamps the leg so the legs never meet.
static func _corner_bracket(prev: Vector2, curr: Vector2, next: Vector2) -> PackedVector2Array:
	var to_prev := (prev - curr).normalized()
	var to_next := (next - curr).normalized()
	var to_prev_len := curr.distance_to(prev)
	var to_next_len := curr.distance_to(next)
	var radius := minf(CORNER_RADIUS, minf(to_prev_len, to_next_len) * 0.3)
	var prev_leg := maxf(minf(CORNER_LEG, to_prev_len * 0.4), radius)
	var next_leg := maxf(minf(CORNER_LEG, to_next_len * 0.4), radius)
	var out := PackedVector2Array([curr + to_prev * prev_leg])
	_append_corner_arc(out, curr + to_prev * radius, curr, curr + to_next * radius, 8)
	out.append(curr + to_next * next_leg)
	return out


static func _round_polygon(pts: PackedVector2Array, radius: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	for i in n:
		var prev := pts[(i + n - 1) % n]
		var curr := pts[i]
		var next := pts[(i + 1) % n]
		var v1 := (prev - curr).normalized()
		var v2 := (next - curr).normalized()
		var r := minf(radius, minf(curr.distance_to(prev), curr.distance_to(next)) * 0.4)
		_append_corner_arc(out, curr + v1 * r, curr, curr + v2 * r, 6)
	return out


static func _append_corner_arc(
	out: PackedVector2Array,
	start: Vector2,
	corner: Vector2,
	end: Vector2,
	steps: int
) -> void:
	for s in steps + 1:
		var t := float(s) / float(steps)
		var u := 1.0 - t
		out.append(u * u * start + 2.0 * u * t * corner + t * t * end)
