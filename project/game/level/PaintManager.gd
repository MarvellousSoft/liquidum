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

var default_color = Color(1.0,0.416,0.416)
var default_width = 15
var current_line
var active := false:
	set(value):
		if active == value:
			return
		active = value
		if gamepad_cursor != null:
			gamepad_cursor.sync_availability()
var eraser_mode := false
var erasing := false
var cooldown := 0.0
var gamepad_cursor: GamepadPaintCursor = null

func _ready() -> void:
	Global.starting_quit.connect(hide)
	gamepad_cursor = GamepadPaintCursor.new(self)
	add_child(gamepad_cursor)
	gamepad_cursor.place_at(get_draw_bounds().get_center())


func _process(dt):
	if cooldown > 0.0:
		cooldown = max(cooldown - dt, 0.0)
	if gamepad_cursor != null:
		gamepad_cursor.update_movement(dt)

func _input(event):
	if not active or cooldown > 0.0 or not %Lines.visible:
		return
	if gamepad_cursor != null and gamepad_cursor.handle_input(event):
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
	if gamepad_cursor != null:
		gamepad_cursor.reset_stroke_flags()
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
	if gamepad_cursor != null:
		gamepad_cursor.sync_availability()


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


func is_gamepad_usable() -> bool:
	return active and %Lines.visible and not Global.is_mobile


## The same band the line functions below enforce.
func get_draw_bounds() -> Rect2:
	var threshold = THRESHOLDS.desktop if not Global.is_mobile else THRESHOLDS.mobile
	var width: float = get_viewport().get_visible_rect().size.x
	var top: float = threshold.top
	var bottom: float = 2160 - threshold.bottom
	return Rect2(0, top, width, bottom - top)


func to_lines_local(pos: Vector2) -> Vector2:
	return %Lines.to_local(pos)


func begin_stroke() -> void:
	_start_new_line()


func continue_stroke() -> void:
	_increase_line()


func end_stroke() -> void:
	_stop_line()


func erase_segment(from: Vector2, to: Vector2) -> void:
	_try_to_erase(from, to)


func _paint_position() -> Vector2:
	if gamepad_cursor != null and gamepad_cursor.is_stroking():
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
