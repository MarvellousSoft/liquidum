extends Node

## Turns the UI's focus navigation on while a gamepad is in use and off again
## when the mouse comes back.
##
## The scenes set `focus_mode = 0` on nearly every button so a mouse click never
## leaves a focus ring behind. That is wanted for the mouse and wrong for a
## gamepad, where the ring is the cursor, so focus_mode and focus_neighbor_* are
## swapped at runtime and put back exactly as the scene had them.

signal device_changed(using_gamepad: bool)
signal pad_family_changed(family: PadFamily)

enum PadFamily { Xbox, PlayStation }

const PLAYSTATION_NAMES := [
	"playstation", "ps1", "ps2", "ps3", "ps4", "ps5",
	"dualshock", "dualsense", "sony",
]

const STICK_DEADZONE := 0.5
const STICK_ACTION_DEADZONE := 0.2
const SCAN_INTERVAL := 0.1

## Bound here and not in project.godot: ProjectSettings.save() does not persist
## the built-in ui_* actions, and hand-writing their serialised events corrupts
## the file.
const GAMEPAD_BUTTON_BINDINGS := {
	"ui_accept": JOY_BUTTON_A,
	"ui_cancel": JOY_BUTTON_B,
	"return": JOY_BUTTON_B,
	"pick_next_brush": JOY_BUTTON_RIGHT_SHOULDER,
	"pick_prev_brush": JOY_BUTTON_LEFT_SHOULDER,
	"toggle_marker_mode": JOY_BUTTON_BACK,
	"skip_splash": JOY_BUTTON_A,
}

const GAMEPAD_AXIS_BINDINGS := {
	"undo": JOY_AXIS_TRIGGER_LEFT,
	"redo": JOY_AXIS_TRIGGER_RIGHT,
}

## The hardware sends one event when a stick or d-pad crosses its deadzone, so
## only the repeats after that first step are made here.
const NAV_FIRST_DELAY := 0.4
const NAV_REPEAT_INTERVAL := 0.11

const DPAD_DIRECTIONS := {
	JOY_BUTTON_DPAD_LEFT: Vector2i(-1, 0),
	JOY_BUTTON_DPAD_RIGHT: Vector2i(1, 0),
	JOY_BUTTON_DPAD_UP: Vector2i(0, -1),
	JOY_BUTTON_DPAD_DOWN: Vector2i(0, 1),
}

const NAV_ACTIONS := {
	Vector2i(-1, 0): &"ui_left",
	Vector2i(1, 0): &"ui_right",
	Vector2i(0, -1): &"ui_up",
	Vector2i(0, 1): &"ui_down",
}

## Actions of our own, so the pencil can have the stick while the d-pad stays
## free to move the focus ring.
const STICK_ACTIONS := {
	&"pad_stick_left": [JOY_AXIS_LEFT_X, -1.0],
	&"pad_stick_right": [JOY_AXIS_LEFT_X, 1.0],
	&"pad_stick_up": [JOY_AXIS_LEFT_Y, -1.0],
	&"pad_stick_down": [JOY_AXIS_LEFT_Y, 1.0],
}

## Controls that take the ring without being buttons.
const FOCUSABLE_GROUP := &"gamepad_focusable"

## Controls that drive their own insides once the ring is on them. Their
## children are not collected and their neighbours are left unwired, so a
## direction they do not use falls through to _unhandled_input.
const OPAQUE_GROUP := &"gamepad_opaque"

## While one of these is visible, nothing outside it can be reached. Goes on the
## node whose visibility already means "the dialog is up".
const MODAL_GROUP := &"gamepad_modal"

## Names the control the ring should start on, where tree order picks badly.
const FIRST_FOCUS_GROUP := &"gamepad_focus_first"

const DIRECTIONS := {
	&"ui_up": SIDE_TOP,
	&"ui_down": SIDE_BOTTOM,
	&"ui_left": SIDE_LEFT,
	&"ui_right": SIDE_RIGHT,
}

var using_gamepad := false:
	set(value):
		if using_gamepad == value:
			return
		using_gamepad = value
		if using_gamepad:
			_enter_gamepad_mode()
		else:
			_leave_gamepad_mode()
		device_changed.emit(using_gamepad)

var pad_family := PadFamily.Xbox:
	set(value):
		if pad_family == value:
			return
		pad_family = value
		pad_family_changed.emit(pad_family)

# Control -> the focus_mode the scene had, for putting it back.
var _borrowed_focus: Dictionary = {}
# Control -> its four focus_neighbor_* paths before they were wired.
var _wired: Dictionary = {}
var _wiring_signature := 0
var _nav_direction := Vector2i.ZERO
var _nav_countdown := 0.0
var _last_focused: Control = null
var _reachable: Array[Control] = []
var _scan_cooldown := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bind_gamepad_buttons()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	for device in Input.get_connected_joypads():
		_adopt_device(device)


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if connected:
		_adopt_device(device)


func _adopt_device(device: int) -> void:
	var pad_name := Input.get_joy_name(device).to_lower()
	for word in PLAYSTATION_NAMES:
		if pad_name.contains(word):
			pad_family = PadFamily.PlayStation
			return
	pad_family = PadFamily.Xbox


func _bind_gamepad_buttons() -> void:
	for action in GAMEPAD_BUTTON_BINDINGS:
		var button: int = GAMEPAD_BUTTON_BINDINGS[action]
		var has_button := func(e): return e is InputEventJoypadButton and e.button_index == button
		if not _needs_binding(action, has_button):
			continue
		var event := InputEventJoypadButton.new()
		event.button_index = button
		InputMap.action_add_event(action, event)
	for action in STICK_ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, STICK_ACTION_DEADZONE)
		var motion := InputEventJoypadMotion.new()
		motion.axis = STICK_ACTIONS[action][0]
		motion.axis_value = STICK_ACTIONS[action][1]
		InputMap.action_add_event(action, motion)
	for action in GAMEPAD_AXIS_BINDINGS:
		var axis: int = GAMEPAD_AXIS_BINDINGS[action]
		var has_axis := func(e): return e is InputEventJoypadMotion and e.axis == axis
		if not _needs_binding(action, has_axis):
			continue
		var event := InputEventJoypadMotion.new()
		event.axis = axis
		event.axis_value = 1.0
		InputMap.action_add_event(action, event)


func _needs_binding(action: StringName, matches: Callable) -> bool:
	if not InputMap.has_action(action):
		push_warning("ControllerManager: no action named %s" % action)
		return false
	for e in InputMap.action_get_events(action):
		if matches.call(e):
			return false
	return true


static func read_stick() -> Vector2:
	return Input.get_vector(
		&"pad_stick_left", &"pad_stick_right", &"pad_stick_up", &"pad_stick_down")


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if event.pressed:
			_adopt_device(event.device)
			using_gamepad = true
	elif event is InputEventJoypadMotion:
		if absf(event.axis_value) >= STICK_DEADZONE:
			_adopt_device(event.device)
			using_gamepad = true
	elif event is InputEventMouseMotion or event is InputEventMouseButton:
		using_gamepad = false
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		using_gamepad = false
	if using_gamepad and event.is_action_pressed(&"ui_cancel"):
		_maybe_leave_text_field()


## Without this a gamepad cannot get out of a text field: nothing else takes the
## focus away from one.
func _maybe_leave_text_field() -> void:
	var focused := _focused_control()
	if focused is LineEdit or focused is TextEdit:
		focused.release_focus()
		_scan_cooldown = 0.0
		get_viewport().set_input_as_handled()


## In _unhandled_input so that a board moving its own cursor, a button
## activating, and Godot's own navigation all get the event first.
func _unhandled_input(event: InputEvent) -> void:
	if not using_gamepad:
		return
	var focused := _focused_control()
	if focused == null:
		return
	for action in DIRECTIONS:
		if event.is_action_pressed(action, true):
			if _focus_in_direction(focused, DIRECTIONS[action]):
				get_viewport().set_input_as_handled()
			return


## Only the stick: the d-pad still has to walk the ring off the pencil.
func _pencil_owns_stick() -> bool:
	var focused := _focused_control()
	if focused == null or not focused.has_method(&"gamepad_owns_stick"):
		return false
	return focused.gamepad_owns_stick()


func _held_nav_direction() -> Vector2i:
	var held := Vector2.ZERO
	if not _pencil_owns_stick():
		held = read_stick()
	for device in Input.get_connected_joypads():
		for button in DPAD_DIRECTIONS:
			if Input.is_joy_button_pressed(device, button):
				held += Vector2(DPAD_DIRECTIONS[button])
	if absf(held.x) < STICK_DEADZONE and absf(held.y) < STICK_DEADZONE:
		return Vector2i.ZERO
	if absf(held.x) >= absf(held.y):
		return Vector2i(int(signf(held.x)), 0)
	return Vector2i(0, int(signf(held.y)))


func _repeat_navigation(dt: float) -> void:
	var direction := _held_nav_direction()
	if direction != _nav_direction:
		_nav_direction = direction
		_nav_countdown = NAV_FIRST_DELAY
		return
	if direction == Vector2i.ZERO:
		return
	_nav_countdown -= dt
	if _nav_countdown > 0.0:
		return
	_nav_countdown = NAV_REPEAT_INTERVAL
	# Godot's own navigation takes ui_* while the GUI has it, well before
	# _unhandled_input, so a control that moves within itself is told directly.
	var focused := _focused_control()
	if focused != null and focused.has_method(&"gamepad_step"):
		if focused.gamepad_step(direction):
			return
	_send_action(NAV_ACTIONS[direction])


## Released at once, so nothing stays latched for whoever polls the action.
func _send_action(action: StringName) -> void:
	var press := InputEventAction.new()
	press.action = action
	press.pressed = true
	Input.parse_input_event(press)
	var release := InputEventAction.new()
	release.action = action
	release.pressed = false
	Input.parse_input_event(release)


func _process(dt: float) -> void:
	if not using_gamepad:
		return
	_repeat_navigation(dt)
	_scan_cooldown -= dt
	if _scan_cooldown > 0.0:
		return
	_scan_cooldown = SCAN_INTERVAL
	refresh_focus_scope()


func _should_be_focusable(c: Control) -> bool:
	if c is BaseButton or c is TabBar or c is Slider or c is LineEdit:
		return true
	return c.is_in_group(FOCUSABLE_GROUP)


func _is_reachable(c: Control) -> bool:
	if c is BaseButton and (c as BaseButton).disabled:
		return false
	if c.has_method(&"gamepad_can_focus") and not c.gamepad_can_focus():
		return false
	return true


func _collect(node: Node, layer: int, alpha: float, modal: Node, controls: Array, modals: Array) -> void:
	if node is CanvasLayer:
		var canvas: CanvasLayer = node
		if not canvas.visible:
			return
		layer = canvas.layer
	elif node is Control:
		var c: Control = node
		if not c.visible:
			return
		# Faded out counts as not there, and `visible` alone does not say so.
		alpha *= c.modulate.a
		if alpha <= 0.01:
			return
		if c is ScrollContainer:
			(c as ScrollContainer).follow_focus = true
		if _should_be_focusable(c):
			controls.append([c, modal])
		if c.is_in_group(OPAQUE_GROUP):
			if c.has_method(&"gamepad_extra_focusables"):
				for extra in c.gamepad_extra_focusables():
					if extra.is_visible_in_tree() and _is_reachable(extra):
						controls.append([extra, modal])
			return
	if node.is_in_group(MODAL_GROUP):
		modal = node
		modals.append([layer, node])
	for child in node.get_children():
		_collect(child, layer, alpha, modal, controls, modals)


func refresh_focus_scope() -> void:
	var controls: Array = []
	var modals: Array = []
	_collect(get_tree().root, 0, 1.0, null, controls, modals)

	# Highest layer wins, and between equals the one further down the tree.
	var winner: Node = null
	var winner_layer := 0
	for entry in modals:
		if winner == null or entry[0] >= winner_layer:
			winner_layer = entry[0]
			winner = entry[1]

	var reachable: Array[Control] = []
	var seen := {}
	for entry in controls:
		var c: Control = entry[0]
		seen[c] = true
		if entry[1] == winner and _is_reachable(c):
			reachable.append(c)
			_set_focus_mode(c, Control.FOCUS_ALL)
		else:
			_set_focus_mode(c, Control.FOCUS_NONE)
	for c in _borrowed_focus.keys():
		if not is_instance_valid(c) or not seen.has(c):
			_restore_focus_mode(c)
	_reachable = reachable
	_rewire(reachable)

	var focused := _focused_control()
	if focused != null and _is_inside(focused, winner):
		if reachable.has(focused):
			_last_focused = focused
		return
	if focused != null:
		focused.release_focus()
	_focus_best(reachable)


func _is_inside(c: Node, ancestor: Node) -> bool:
	if ancestor == null:
		return true
	var at := c
	while at != null:
		if at == ancestor:
			return true
		at = at.get_parent()
	return false


## Godot's own directional search only looks inside the focused control's own
## branch of the tree, which makes an island of anything in its own CanvasLayer,
## such as the pause button. Wiring focus_neighbor_* ourselves spans the whole
## screen. Only redone when the set of reachable controls changes, since the
## search behind it is quadratic.
func _rewire(reachable: Array[Control]) -> void:
	var signature := 0
	for c in reachable:
		signature = hash([signature, c.get_instance_id()])
	if signature == _wiring_signature:
		return
	_wiring_signature = signature
	_unwire()
	for c in reachable:
		if c.is_in_group(OPAQUE_GROUP):
			continue
		_wired[c] = {
			SIDE_TOP: c.focus_neighbor_top,
			SIDE_BOTTOM: c.focus_neighbor_bottom,
			SIDE_LEFT: c.focus_neighbor_left,
			SIDE_RIGHT: c.focus_neighbor_right,
		}
		for side in [SIDE_TOP, SIDE_BOTTOM, SIDE_LEFT, SIDE_RIGHT]:
			_wire_side(c, side)


func _wire_side(c: Control, side: int) -> void:
	if not (_wired[c][side] as NodePath).is_empty():
		return
	var target := _nearest_in_direction(c, side)
	var path: NodePath = NodePath() if target == null else c.get_path_to(target)
	_set_neighbor(c, side, path)


func _set_neighbor(c: Control, side: int, path: NodePath) -> void:
	match side:
		SIDE_TOP:
			c.focus_neighbor_top = path
		SIDE_BOTTOM:
			c.focus_neighbor_bottom = path
		SIDE_LEFT:
			c.focus_neighbor_left = path
		SIDE_RIGHT:
			c.focus_neighbor_right = path


func _unwire() -> void:
	for c in _wired:
		if not is_instance_valid(c):
			continue
		for side in _wired[c]:
			_set_neighbor(c, side, _wired[c][side])
	_wired.clear()


func _focus_in_direction(from: Control, side: int) -> bool:
	var target := _nearest_in_direction(from, side)
	if target == null:
		return false
	target.grab_focus()
	_last_focused = target
	return true


## Where a control counts as being, for working out what is next to what. The
## board is the whole screen's middle, so it answers with its cell cursor
## instead; without that, nothing around it is in any direction from it.
func _focus_point(c: Control) -> Vector2:
	if c.has_method(&"gamepad_focus_point"):
		return c.gamepad_focus_point()
	return c.get_global_rect().get_center()


func _nearest_in_direction(from: Control, side: int) -> Control:
	var origin := _focus_point(from)
	var best: Control = null
	var best_score := INF
	for c in _reachable:
		if c == from or not is_instance_valid(c):
			continue
		var delta := _focus_point(c) - origin
		var along := 0.0
		var across := 0.0
		match side:
			SIDE_LEFT:
				along = -delta.x
				across = absf(delta.y)
			SIDE_RIGHT:
				along = delta.x
				across = absf(delta.y)
			SIDE_TOP:
				along = -delta.y
				across = absf(delta.x)
			SIDE_BOTTOM:
				along = delta.y
				across = absf(delta.x)
		if along <= 0.0:
			continue
		# Straight ahead beats far off to one side.
		var score := along + across * 2.0
		if score < best_score:
			best_score = score
			best = c
	return best


func _focus_best(reachable: Array[Control]) -> void:
	if _last_focused != null and reachable.has(_last_focused):
		_last_focused.grab_focus()
		return
	for c in reachable:
		if c.is_in_group(FIRST_FOCUS_GROUP):
			c.grab_focus()
			_last_focused = c
			return
	if not reachable.is_empty():
		reachable[0].grab_focus()
		_last_focused = reachable[0]


func _set_focus_mode(c: Control, mode: int) -> void:
	if c.focus_mode == mode:
		return
	if not _borrowed_focus.has(c):
		_borrowed_focus[c] = c.focus_mode
	if mode == Control.FOCUS_NONE and c.has_focus():
		c.release_focus()
	c.focus_mode = mode


func _restore_focus_mode(c) -> void:
	if is_instance_valid(c):
		if c.has_focus():
			c.release_focus()
		c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.erase(c)


func _enter_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	_scan_cooldown = SCAN_INTERVAL
	refresh_focus_scope()


func _leave_gamepad_mode() -> void:
	if not Global.is_mobile:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_unwire()
	_wiring_signature = 0
	_reachable = []
	var focused := _focused_control()
	if focused != null:
		_last_focused = focused
		focused.release_focus()
	for c in _borrowed_focus.keys():
		if is_instance_valid(c):
			c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.clear()


func _focused_control() -> Control:
	var vp := get_viewport()
	return vp.gui_get_focus_owner() if vp != null else null


func reset_focus_memory() -> void:
	_last_focused = null
	if using_gamepad:
		refresh_focus_scope()
