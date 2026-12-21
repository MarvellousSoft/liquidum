extends CanvasLayer

signal gamepad_eraser_toggle()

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
const GAMEPAD_CURSOR := preload("res://game/level/GamepadPaintCursor.gd")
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
var _gamepad_drawing := false
var _gamepad_erasing := false

func _ready() -> void:
	Global.starting_quit.connect(hide)
	gamepad_cursor = GAMEPAD_CURSOR.new()
	gamepad_cursor.name = "GamepadCursor"
	add_child(gamepad_cursor)
	gamepad_cursor.place_at(_draw_bounds().get_center())


## The scan is asked for rather than waited on: by the next one the ring has
## settled on a button and is then left alone.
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
	_gamepad_erasing = false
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


## The same band the line functions below enforce.
func _draw_bounds() -> Rect2:
	var threshold = THRESHOLDS.desktop if not Global.is_mobile else THRESHOLDS.mobile
	var width: float = get_viewport().get_visible_rect().size.x
	var top: float = threshold.top
	var bottom: float = 2160 - threshold.bottom
	return Rect2(0, top, width, bottom - top)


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
	# Reaching for the stick means coming back from the toolbar.
	if stick != Vector2.ZERO:
		gamepad_cursor.claim()
	if not gamepad_cursor.has_focus():
		_stop_gamepad_stroke()
		return
	if stick == Vector2.ZERO:
		return
	gamepad_cursor.move(stick, dt, _draw_bounds())
	# A stick sends no motion events, so the stroke grows from here instead.
	if _gamepad_erasing:
		_try_to_erase(%Lines.to_local(gamepad_cursor.last_tip()), %Lines.to_local(gamepad_cursor.tip()))
	elif _gamepad_drawing:
		_increase_line()


func _gamepad_input(event: InputEvent) -> void:
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis == JOY_AXIS_LEFT_X or motion.axis == JOY_AXIS_LEFT_Y:
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventJoypadButton):
		return
	var button := (event as InputEventJoypadButton).button_index
	if button == JOY_BUTTON_B:
		if event.pressed:
			_gamepad_erasing = true
			_gamepad_drawing = false
			_stop_line()
			erasing = true
			var tip_local: Vector2 = %Lines.to_local(gamepad_cursor.tip())
			_try_to_erase(tip_local - Vector2(2.0, 2.0), tip_local + Vector2(2.0, 2.0))
		else:
			_gamepad_erasing = false
			erasing = false
		get_viewport().set_input_as_handled()
		return
	if button != GAMEPAD_DRAW_BUTTON:
		return
	if event.pressed:
		_gamepad_drawing = true
		_gamepad_erasing = false
		erasing = false
		_start_new_line()
	else:
		_gamepad_drawing = false
		_stop_line()
	get_viewport().set_input_as_handled()


func _stop_gamepad_stroke() -> void:
	if not _gamepad_drawing and not _gamepad_erasing:
		return
	_gamepad_drawing = false
	_gamepad_erasing = false
	erasing = false
	_stop_line()


func _paint_position() -> Vector2:
	if _gamepad_drawing or _gamepad_erasing:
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
