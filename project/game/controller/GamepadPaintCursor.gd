class_name GamepadPaintCursor
extends Control

## The pencil's tip and controller input handler when there is no mouse.
##
## A Control, not a drawing, because it also holds the focus ring: the d-pad
## walks the ring off it onto the pencil's toolbar, and nudging the stick takes
## it back. It is kept small and on the tip because the ring's next stop is
## chosen by where this one is.

const SIZE := 120.0
## Canvas pixels a second, on a canvas 3840 wide.
const SPEED := 2000.0
const DRAW_BUTTON := JOY_BUTTON_A
const ERASE_BUTTON := JOY_BUTTON_B

var color := Color.WHITE:
	set(value):
		color = value
		queue_redraw()

## True only while the pencil is out and visible on a desktop gamepad session.
var enabled := false

var _paint: Node = null
var _tip := Vector2.ZERO
var _last_tip := Vector2.ZERO
var _drawing := false
var _erasing := false


func _init(paint_manager: Node = null) -> void:
	_paint = paint_manager
	name = "GamepadCursor"


func _ready() -> void:
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = Vector2(SIZE, SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_to_group(ControllerManager.FOCUSABLE_GROUP)
	add_to_group(ControllerManager.OPAQUE_GROUP)
	add_to_group(ControllerManager.FIRST_FOCUS_GROUP)
	add_to_group(ControllerManager.CUSTOM_FOCUS_GROUP)
	add_to_group(ControllerManager.STICK_CLAIMANT_GROUP)
	# Stays visible so ControllerManager can see it; _draw keeps quiet instead.
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func is_drawing_tip() -> bool:
	return enabled and has_focus()


func is_stroking() -> bool:
	return _drawing or _erasing


func claim() -> void:
	if focus_mode != Control.FOCUS_NONE and not has_focus():
		grab_focus()


func gamepad_can_focus() -> bool:
	return enabled


func gamepad_claims_stick() -> bool:
	return enabled


func tip() -> Vector2:
	return _tip


func last_tip() -> Vector2:
	return _last_tip


func place_at(p: Vector2) -> void:
	_tip = p
	_last_tip = p
	_sync_position()


## The scan is asked for rather than waited on: by the next one the ring has
## settled on a button and is then left alone.
func sync_availability() -> void:
	if _paint == null or not ControllerManager.using_gamepad:
		return
	enabled = _paint.is_gamepad_usable()
	ControllerManager.refresh_focus_scope()
	if _paint.active:
		claim()


func update_movement(dt: float) -> void:
	if _paint == null:
		return
	enabled = _paint.is_gamepad_usable() and ControllerManager.using_gamepad
	color = _paint.default_color
	if not enabled:
		stop_stroke()
		return
	var stick := ControllerManager.read_stick()
	# Reaching for the stick means coming back from the toolbar.
	if stick != Vector2.ZERO:
		claim()
	if not has_focus():
		stop_stroke()
		return
	if stick == Vector2.ZERO:
		return
	move(stick, dt, _paint.get_draw_bounds())
	# A stick sends no motion events, so the stroke grows from here instead.
	if _erasing:
		_paint.erase_segment(_paint.to_lines_local(_last_tip), _paint.to_lines_local(_tip))
	elif _drawing:
		_paint.continue_stroke()


## Returns true when the gamepad consumed/handled the event; leaves mouse and
## keyboard events alone so switching back from gamepad to mouse works on click 1.
func handle_input(event: InputEvent) -> bool:
	if _paint == null or not ControllerManager.using_gamepad or not has_focus():
		return false
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis == JOY_AXIS_LEFT_X or motion.axis == JOY_AXIS_LEFT_Y:
			get_viewport().set_input_as_handled()
		return true
	if not (event is InputEventJoypadButton):
		return false
	var button := (event as InputEventJoypadButton).button_index
	if button == ERASE_BUTTON:
		if event.pressed:
			_erasing = true
			_drawing = false
			_paint.end_stroke()
			_paint.erasing = true
			var tip_local: Vector2 = _paint.to_lines_local(_tip)
			_paint.erase_segment(tip_local - Vector2(2.0, 2.0), tip_local + Vector2(2.0, 2.0))
		else:
			_erasing = false
			_paint.erasing = false
		get_viewport().set_input_as_handled()
		return true
	if button != DRAW_BUTTON:
		return true
	if event.pressed:
		_drawing = true
		_erasing = false
		_paint.erasing = false
		_paint.begin_stroke()
	else:
		_drawing = false
		_paint.end_stroke()
	get_viewport().set_input_as_handled()
	return true


func stop_stroke() -> void:
	if not _drawing and not _erasing:
		return
	_drawing = false
	_erasing = false
	if _paint != null:
		_paint.erasing = false
		_paint.end_stroke()


func reset_stroke_flags() -> void:
	_drawing = false
	_erasing = false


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
