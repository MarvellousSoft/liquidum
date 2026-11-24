extends Control

## The pencil's tip when there is no mouse to put it where the player is looking.
##
## It is a Control rather than a drawing, because it doubles as the thing that
## holds the focus ring: while it has focus the stick moves it and A draws, and
## a press on the d-pad walks the ring off it onto the pencil's toolbar, the same
## way it walks off the board onto the brush picker. Nudging the stick brings it
## back. That is why it is kept small and sitting on the tip - Godot picks the
## next control by where this one is, so it has to be where the player is.

const SIZE := 120.0
## How fast the tip crosses the screen, in canvas pixels a second. The canvas is
## 3840 wide, so this is about two seconds from edge to edge.
const SPEED := 2000.0

## Which way each direction sends the ring when it walks off the paper.
const DIRECTIONS := {
	&"ui_up": SIDE_TOP,
	&"ui_down": SIDE_BOTTOM,
	&"ui_left": SIDE_LEFT,
	&"ui_right": SIDE_RIGHT,
}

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
	# Turning the pencil on should put the player straight on the paper.
	add_to_group(ControllerManager.FIRST_FOCUS_GROUP)
	# The node stays visible so that ControllerManager can see it and offer it
	# the ring; it is _draw that keeps quiet until it has it.
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


## The d-pad walks the ring off the paper and onto the pencil's own buttons.
## ControllerManager does the picking, because Godot's own search cannot see out
## of the CanvasLayer the pencil lives in.
func _gui_input(event: InputEvent) -> void:
	if not is_drawing_tip():
		return
	for action in DIRECTIONS:
		if event.is_action_pressed(action, true):
			if ControllerManager.focus_in_direction(self, DIRECTIONS[action]):
				accept_event()
			return


## True while this is the pencil's tip rather than the mouse.
func is_drawing_tip() -> bool:
	return enabled and has_focus()


## Takes the ring back, for when the player reaches for the stick again.
func claim() -> void:
	if focus_mode != Control.FOCUS_NONE and not has_focus():
		grab_focus()


## Asked by ControllerManager before it offers the ring.
func gamepad_can_focus() -> bool:
	return enabled


## Where the tip is, in the coordinates of the node the lines are drawn in.
func tip() -> Vector2:
	return _tip


## Where the tip was before the last move, for erasing along the path.
func last_tip() -> Vector2:
	return _last_tip


func place_at(p: Vector2) -> void:
	_tip = p
	_last_tip = p
	_sync_position()


## Moves with the stick, clamped to the band the pencil is allowed to draw in so
## the tip is never somewhere a press would do nothing.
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
	# A ring in the pencil's own colour, so it is obvious what it will draw with,
	# with a dark outline to keep it visible over both water and the background.
	draw_arc(middle, radius + 3.0, 0.0, TAU, 48, Color(0, 0, 0, 0.6), 7.0, true)
	draw_arc(middle, radius, 0.0, TAU, 48, color, 6.0, true)
	draw_line(middle - Vector2(radius, 0), middle + Vector2(radius, 0), color, 3.0, true)
	draw_line(middle - Vector2(0, radius), middle + Vector2(0, radius), color, 3.0, true)
