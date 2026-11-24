extends CanvasLayer

const COOLDOWN = 0.15
const THRESHOLDS = {
	"desktop": {
		"top": 350,
		"bottom": 180,
	},
	"mobile": {
		"top": 230,
		"bottom": 1150,
	}
}
## The pencil has no pointer to follow when the player is on a gamepad, so it
## carries its own. See GamepadPaintCursor for how it shares the d-pad with the
## pencil's toolbar.
const GAMEPAD_CURSOR := preload("res://game/level/GamepadPaintCursor.gd")
## Held down, it draws. A doubles as ui_accept, which is what presses the
## toolbar's buttons once the ring has walked over to them.
const GAMEPAD_DRAW_BUTTON := JOY_BUTTON_A

var default_color = Color(1.0,0.416,0.416)
var default_width = 15
var current_line
var active := false:
	set(value):
		if active == value:
			return
		active = value
		_hand_pencil_to_gamepad()
var eraser_mode := false
var erasing := false
var cooldown := 0.0
var gamepad_cursor: Control = null
# True between pressing and letting go of the draw button on a gamepad. The
# mouse has a button release to end a stroke with; a stick does not.
var _gamepad_drawing := false

func _ready() -> void:
	Global.starting_quit.connect(hide)
	gamepad_cursor = GAMEPAD_CURSOR.new()
	gamepad_cursor.name = "GamepadCursor"
	add_child(gamepad_cursor)
	gamepad_cursor.place_at(_draw_bounds().get_center())


## Taking the pencil out should put a gamepad player straight on the paper,
## rather than leaving the ring on the button they just pressed. Waiting for the
## next scan is too late: by then the ring has settled somewhere and is left
## alone, so the scan is asked for now.
func _hand_pencil_to_gamepad() -> void:
	if gamepad_cursor == null or not ControllerManager.using_gamepad:
		return
	gamepad_cursor.enabled = active and %Lines.visible and not Global.is_mobile
	ControllerManager.refresh_focus_scope()
	if active:
		gamepad_cursor.claim()


func _process(dt):
	if cooldown > 0.0:
		cooldown = max(cooldown - dt, 0.0)
	_move_gamepad_cursor(dt)

func _input(event):
	if not active or cooldown > 0.0 or not %Lines.visible:
		return
	#For debugging
#	if event is InputEventKey and event.pressed and event.keycode == KEY_5:
#		set_eraser_mode(not eraser_mode)
	if _gamepad_has_the_pencil():
		_gamepad_input(event)
		return
	if not eraser_mode:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_start_new_line()
			else:
				_stop_line()
		elif event is InputEventMouseMotion:
			_increase_line()
	else:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			erasing = event.pressed
		elif event is InputEventMouseMotion:
			if erasing:
				_try_to_erase(%Lines.get_local_mouse_position(), %Lines.get_local_mouse_position() + event.relative)


func apply_cooldown():
	erasing = false
	_gamepad_drawing = false
	_stop_line()
	cooldown += COOLDOWN


func set_default_width(width : Color):
	default_width = width


func set_default_color(color : Color):
	default_color = color


func set_eraser_mode(value : bool):
	eraser_mode = value


func set_visibility(status : bool):
	%Lines.visible = status
	_hand_pencil_to_gamepad()


func clear():
	for child in %Lines.get_children():
		child.queue_free()


func import(data : Array):
	clear()
	for line_data in data:
		var line = _create_line(line_data.color, line_data.width, line_data.points)
		%Lines.add_child(line)


func export():
	var data = []
	for line in %Lines.get_children():
		data.append({
			"points" : line.points,
			"color" : line.default_color,
			"width" : line.width,
		})
	return data


## The band the pencil is allowed to draw in, which is the same one the line
## functions below enforce. The tip is kept inside it so that it can never sit
## somewhere a press would quietly do nothing.
func _draw_bounds() -> Rect2:
	var threshold = THRESHOLDS.desktop if not Global.is_mobile else THRESHOLDS.mobile
	var width: float = get_viewport().get_visible_rect().size.x
	var top: float = threshold.top
	var bottom: float = 2160 - threshold.bottom
	return Rect2(0, top, width, bottom - top)


## True while the gamepad's tip, rather than the mouse, is what the pencil
## follows. It holds the focus ring to say so, the way the board does.
func _gamepad_has_the_pencil() -> bool:
	return ControllerManager.using_gamepad and gamepad_cursor != null \
			and gamepad_cursor.has_focus()


func _move_gamepad_cursor(dt: float) -> void:
	if gamepad_cursor == null:
		return
	var usable: bool = active and %Lines.visible and not Global.is_mobile
	gamepad_cursor.enabled = usable and ControllerManager.using_gamepad
	gamepad_cursor.color = default_color
	if not gamepad_cursor.enabled:
		_stop_gamepad_stroke()
		return
	var stick := ControllerManager.read_stick()
	# Reaching for the stick means going back to drawing rather than to the
	# toolbar the d-pad walked off to.
	if stick != Vector2.ZERO:
		gamepad_cursor.claim()
	if not gamepad_cursor.has_focus():
		_stop_gamepad_stroke()
		return
	if stick == Vector2.ZERO:
		return
	gamepad_cursor.move(stick, dt, _draw_bounds())
	# A stick sends no motion events, so the stroke grows from here instead.
	if not _gamepad_drawing:
		return
	if eraser_mode:
		_try_to_erase(%Lines.to_local(gamepad_cursor.last_tip()), _paint_position())
	else:
		_increase_line()


func _gamepad_input(event: InputEvent) -> void:
	if not (event is InputEventJoypadButton):
		return
	if (event as InputEventJoypadButton).button_index != GAMEPAD_DRAW_BUTTON:
		return
	if event.pressed:
		_gamepad_drawing = true
		if eraser_mode:
			erasing = true
		else:
			_start_new_line()
	else:
		_stop_gamepad_stroke()
	get_viewport().set_input_as_handled()


func _stop_gamepad_stroke() -> void:
	if not _gamepad_drawing:
		return
	_gamepad_drawing = false
	erasing = false
	_stop_line()


## Where the next point of the stroke goes: under the mouse, or at the gamepad's
## tip when that is what the pencil is following.
func _paint_position() -> Vector2:
	if _gamepad_drawing:
		return %Lines.to_local(gamepad_cursor.tip())
	return %Lines.get_local_mouse_position()


func _start_new_line():
	var m_pos = _paint_position()
	var threshold = THRESHOLDS.desktop if not Global.is_mobile else THRESHOLDS.mobile
	if m_pos.y < threshold.top or m_pos.y > 2160 - threshold.bottom:
		return
	current_line = _create_line(default_color, default_width)
	%Lines.add_child(current_line)
	current_line.add_point(m_pos)


func _stop_line():
	current_line = null


func _increase_line():
	var m_pos = _paint_position()
	var threshold = THRESHOLDS.desktop if not Global.is_mobile else THRESHOLDS.mobile
	if not current_line or m_pos.y < threshold.top or m_pos.y > 2160 - threshold.bottom:
		return
	current_line.add_point(m_pos)


func _try_to_erase(from, to):
	var to_delete = []
	for line in %Lines.get_children():
		var idx = 0
		while idx + 1 < line.points.size():
			if Geometry2D.segment_intersects_segment(from, to, line.points[idx], line.points[idx + 1]):
				to_delete.append(line)
				break
			idx += 1
	for line in to_delete:
		line.queue_free()


func _create_line(new_color : Color, new_width : float, points := PackedVector2Array()) -> Line2D:
	var line = Line2D.new()
	line.default_color = new_color
	line.width = new_width
	line.joint_mode = Line2D.LINE_JOINT_BEVEL
	line.begin_cap_mode = Line2D.LINE_CAP_ROUND
	line.end_cap_mode = Line2D.LINE_CAP_ROUND
	line.points = points
	return line
