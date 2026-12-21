extends Control

## The pencil's tip when there is no mouse.
##
## A Control, not a drawing, because it also holds the focus ring: the d-pad
## walks the ring off it onto the pencil's toolbar, and nudging the stick takes
## it back. It is kept small and on the tip because the ring's next stop is
## chosen by where this one is.

const SIZE := 120.0
## Canvas pixels a second, on a canvas 3840 wide.
const SPEED := 2000.0

var color := Color.WHITE:
	set(value):
		color = value
		queue_redraw()

## Set by PaintManager: the ring may only land here while the pencil is out.
var enabled := false

var _tip := Vector2.ZERO
var _last_tip := Vector2.ZERO


func _ready() -> void:
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = Vector2(SIZE, SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_to_group(ControllerManager.FOCUSABLE_GROUP)
	add_to_group(ControllerManager.OPAQUE_GROUP)
	add_to_group(ControllerManager.FIRST_FOCUS_GROUP)
	# Stays visible so ControllerManager can see it; _draw keeps quiet instead.
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func is_drawing_tip() -> bool:
	return enabled and has_focus()


func claim() -> void:
	if focus_mode != Control.FOCUS_NONE and not has_focus():
		grab_focus()


func gamepad_can_focus() -> bool:
	return enabled


func gamepad_owns_stick() -> bool:
	return enabled and has_focus()


## In the coordinates of the node the lines are drawn in.
func tip() -> Vector2:
	return _tip


## Where it was before the last move, for erasing along the path.
func last_tip() -> Vector2:
	return _last_tip


func place_at(p: Vector2) -> void:
	_tip = p
	_last_tip = p
	_sync_position()


## Clamped to the band the pencil may draw in, so the tip is never somewhere a
## press would quietly do nothing.
func move(stick: Vector2, dt: float, bounds: Rect2) -> void:
	_last_tip = _tip
	_tip += stick * SPEED * dt
	_tip.x = clampf(_tip.x, bounds.position.x, bounds.end.x)
	_tip.y = clampf(_tip.y, bounds.position.y, bounds.end.y)
	_sync_position()


func _sync_position() -> void:
	position = _tip - Vector2(SIZE, SIZE) / 2.0


func _draw() -> void:
	if not is_drawing_tip():
		return
	var middle := Vector2(SIZE, SIZE) / 2.0
	var radius := SIZE / 2.0 - 6.0
	draw_arc(middle, radius + 3.0, 0.0, TAU, 48, Color(0, 0, 0, 0.6), 7.0, true)
	draw_arc(middle, radius, 0.0, TAU, 48, color, 6.0, true)
	draw_line(middle - Vector2(radius, 0), middle + Vector2(radius, 0), color, 3.0, true)
	draw_line(middle - Vector2(0, radius), middle + Vector2(0, radius), color, 3.0, true)
