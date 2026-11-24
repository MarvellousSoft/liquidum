extends Node

## Tracks whether the player is driving the game with a gamepad and turns the
## UI's focus navigation on and off to match.
##
## The scenes disable focus almost everywhere (250 `focus_mode = 0` across 45
## scenes) so that clicking with a mouse never leaves a focus ring behind. That
## is the right look for a mouse and the wrong one for a gamepad, where the ring
## IS the cursor. Rather than edit every scene and lose the mouse behaviour,
## focus is switched at runtime: when a gamepad is used, every button that opted
## out of focus gets it back; when the mouse moves again, they go back to how
## the scene author set them and the ring disappears.
##
## A screen in the MODAL_GROUP takes the ring for itself while it is visible, so
## the d-pad cannot wander from a dialog onto the screen it is covering.
##
## The control that had focus is remembered while the mouse is in charge, so
## picking the gamepad back up continues from where it was instead of jumping to
## the top of the screen.

signal device_changed(using_gamepad: bool)
## The player swapped to a pad whose buttons are drawn differently.
signal pad_family_changed(family: PadFamily)

## Which set of button pictures to show. A pad that says nothing useful about
## itself gets the Xbox ones, which are what most games print.
enum PadFamily { Xbox, PlayStation }

## Words in a pad's reported name that mean its buttons are PlayStation shapes.
const PLAYSTATION_NAMES := [
	"playstation", "ps1", "ps2", "ps3", "ps4", "ps5",
	"dualshock", "dualsense", "sony",
]

## Sticks report tiny values at rest; below this a motion event is not the
## player reaching for the gamepad.
const STICK_DEADZONE := 0.5

## How often the tree is re-scanned for buttons. Menus open, close and animate
## in, so what is reachable changes without any input happening. Ten times a
## second is far below anything a player notices and keeps the walk off the
## frame budget.
const SCAN_INTERVAL := 0.1

## Gamepad buttons for actions that only had keys. These are registered here
## rather than in project.godot because the built-in ui_* actions are not
## persisted by ProjectSettings.save(), and hand-writing their serialised event
## objects into the file is a good way to corrupt it.
const GAMEPAD_BUTTON_BINDINGS := {
	"ui_accept": JOY_BUTTON_A,
	"ui_cancel": JOY_BUTTON_B,
	"return": JOY_BUTTON_B,
	"pick_next_brush": JOY_BUTTON_RIGHT_SHOULDER,
	"pick_prev_brush": JOY_BUTTON_LEFT_SHOULDER,
	"toggle_marker_mode": JOY_BUTTON_BACK,
	"skip_splash": JOY_BUTTON_A,
}

## Undo and redo live on the triggers: they are the one pair of actions a player
## reaches for as a pair, and the triggers are the one pair of inputs left.
const GAMEPAD_AXIS_BINDINGS := {
	"undo": JOY_AXIS_TRIGGER_LEFT,
	"redo": JOY_AXIS_TRIGGER_RIGHT,
}

## Moving the pencil's tip should answer a gentle push, unlike the threshold
## above, which only asks "has the player picked the gamepad up".
const STICK_ACTION_DEADZONE := 0.2

## The pencil needs the left stick to itself: the d-pad has to stay free to
## carry the focus ring off the paper and onto the pencil's own buttons. No such
## actions exist in project.godot, so they are made here, and reading them
## through the InputMap rather than off the axes keeps one deadzone for all of it.
const STICK_ACTIONS := {
	&"pad_stick_left": [JOY_AXIS_LEFT_X, -1.0],
	&"pad_stick_right": [JOY_AXIS_LEFT_X, 1.0],
	&"pad_stick_up": [JOY_AXIS_LEFT_Y, -1.0],
	&"pad_stick_down": [JOY_AXIS_LEFT_Y, 1.0],
}


## Controls that take the focus ring without being buttons: the board, so that
## walking off its edge lands on the toolbar and back, and a line's hint, which
## does something when clicked.
const FOCUSABLE_GROUP := &"gamepad_focusable"

## Controls that run their own show once the ring is on them: the board moves a
## cell cursor rather than letting the ring land on each cell, and the pencil's
## tip moves with the stick. Nothing inside them is collected and their
## neighbours are left unwired, so a direction they do not use falls through to
## _unhandled_input and is worked out from where they are at that moment.
const OPAQUE_GROUP := &"gamepad_opaque"

## While one of these is visible it owns the ring, and nothing outside it can be
## reached. Put it on the node whose visibility already means "the dialog is up".
const MODAL_GROUP := &"gamepad_modal"

## Which way each direction sends the ring.
const DIRECTIONS := {
	&"ui_up": SIDE_TOP,
	&"ui_down": SIDE_BOTTOM,
	&"ui_left": SIDE_LEFT,
	&"ui_right": SIDE_RIGHT,
}


## A screen can name the control the ring should start on, for when tree order
## would pick an odd one.
const FIRST_FOCUS_GROUP := &"gamepad_focus_first"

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

## Which pictures the on-screen prompts should use. Follows whichever pad the
## player actually pressed something on.
var pad_family := PadFamily.Xbox:
	set(value):
		if pad_family == value:
			return
		pad_family = value
		pad_family_changed.emit(pad_family)

# Controls whose focus_mode this manager changed, and what it was before, so
# going back to the mouse restores exactly what the scene asked for.
var _borrowed_focus: Dictionary = {}
# Where the gamepad was last pointing, to come back to it.
var _last_focused: Control = null
var _scan_cooldown := 0.0
# Everything the ring could land on as of the last scan.
var _reachable: Array[Control] = []
# Controls whose focus_neighbor_* this manager wired, and what they were before.
var _wired: Dictionary = {}
var _wiring_signature := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bind_gamepad_buttons()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	for device in Input.get_connected_joypads():
		_adopt_device(device)


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if connected:
		_adopt_device(device)


## Reads the pictures to show off the pad's own name. Godot reports whatever the
## driver says, so this looks for the words rather than an exact match.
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
		# Triggers rest at zero and climb to one, so this fires on the way up.
		event.axis_value = 1.0
		InputMap.action_add_event(action, event)


## False when the action is missing or already carries an event like this one,
## so that nothing ever stacks duplicates onto the same action.
func _needs_binding(action: StringName, matches: Callable) -> bool:
	if not InputMap.has_action(action):
		push_warning("ControllerManager: no action named %s" % action)
		return false
	for e in InputMap.action_get_events(action):
		if matches.call(e):
			return false
	return true


## How far the left stick is pushed, or zero while it rests.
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
	if using_gamepad and event.is_action_pressed(&"ui_cancel"):
		_maybe_leave_text_field()
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		using_gamepad = false


## A text field keeps the focus until something takes it, and a gamepad has no
## way to click elsewhere. Backing out of one has to put the ring back on the
## buttons, or the player is stuck in it.
func _maybe_leave_text_field() -> void:
	var focused := _focused_control()
	if focused is LineEdit or focused is TextEdit:
		focused.release_focus()
		_scan_cooldown = 0.0
		get_viewport().set_input_as_handled()


## Moving the ring. Being in _unhandled_input is the whole point: the board
## moving its own cell cursor, and a button activating, consume the event before
## it gets here. Godot's own navigation runs first and may already have moved the
## ring; where it did, the event is marked handled and never reaches this.
func _unhandled_input(event: InputEvent) -> void:
	if not using_gamepad:
		return
	var focused := _focused_control()
	if focused == null:
		return
	for action in DIRECTIONS:
		if event.is_action_pressed(action, true):
			if focus_in_direction(focused, DIRECTIONS[action]):
				get_viewport().set_input_as_handled()
			return


func _process(dt: float) -> void:
	if not using_gamepad:
		return
	_scan_cooldown -= dt
	if _scan_cooldown > 0.0:
		return
	_scan_cooldown = SCAN_INTERVAL
	refresh_focus_scope()


## True when this control is something the gamepad should be able to land on.
## A TabBar is here because left and right on a focused one switch tabs, which
## is the only way to reach the settings tabs; a Slider because the volumes are
## sliders; a LineEdit because a name has to be typed into one. A ring on
## anything else - a label, a panel - would be noise.
func _should_be_focusable(c: Control) -> bool:
	if c is BaseButton or c is TabBar or c is Slider or c is LineEdit:
		return true
	return c.is_in_group(FOCUSABLE_GROUP)


## True when the gamepad could actually land on this control right now.
func _is_reachable(c: Control) -> bool:
	if c is BaseButton and (c as BaseButton).disabled:
		return false
	# A control that joined by group can say when it is not ready for the ring.
	if c.has_method(&"gamepad_can_focus") and not c.gamepad_can_focus():
		return false
	return true


## Walks the tree gathering reachable controls, each tagged with the innermost
## modal it sits inside, and the modals themselves tagged with how high up they
## are drawn. Also makes every ScrollContainer chase the focus ring, since a
## button scrolled out of sight is a button the gamepad cannot see.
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
		# Things faded out are still "visible"; a ring on one of those would sit
		# on nothing the player can see.
		alpha *= c.modulate.a
		if alpha <= 0.01:
			return
		if c is ScrollContainer:
			(c as ScrollContainer).follow_focus = true
		if _should_be_focusable(c):
			controls.append([c, modal])
		if c.is_in_group(OPAQUE_GROUP):
			# It runs its own insides, but may still name a few things in there
			# the ring should reach - the board does that for its line hints.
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


## Hands the focus ring to everything the gamepad should be able to reach right
## now, takes it away from everything else, and makes sure it rests on something.
func refresh_focus_scope() -> void:
	var controls: Array = []
	var modals: Array = []
	_collect(get_tree().root, 0, 1.0, null, controls, modals)

	# The dialog drawn highest wins; between two on the same layer, the one
	# further down the tree, which is the one that opened over the other.
	var winner: Node = null
	var winner_layer := 0
	for entry in modals:
		if winner == null or entry[0] >= winner_layer:
			winner_layer = entry[0]
			winner = entry[1]

	# Everything the dialog in charge allows gets the ring; everything else has
	# it taken away, including controls the scene made focusable itself, or the
	# d-pad could walk out of a dialog onto the screen behind it.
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
		# Either the ring is already resting here, or the scene put the focus here
		# itself - a text field being typed into - and it is not ours to move.
		return
	if focused != null:
		# It was somewhere the gamepad can no longer go.
		focused.release_focus()
	_focus_best(reachable)


## True when the control is somewhere the dialog in charge allows. With no
## dialog up, anywhere counts.
func _is_inside(c: Node, ancestor: Node) -> bool:
	if ancestor == null:
		return true
	var at := c
	while at != null:
		if at == ancestor:
			return true
		at = at.get_parent()
	return false


## Godot drives focus navigation from each control's focus_neighbor_* paths, so
## filling those in is how the ring is told where to go. It is done here instead
## of leaving Godot to search because the graph then spans the whole screen,
## CanvasLayers included; Godot's search stays inside one branch of the tree and
## makes an island of anything in its own layer, such as the pause button.
##
## Only redone when the set of reachable controls changes, since a screen's
## layout holds still between those moments and the search is quadratic.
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
	# A path the scene filled in by hand is the author saying where to go.
	if not (_wired[c][side] as NodePath).is_empty():
		return
	var target := _nearest_in_direction(c, side)
	# Left empty, Godot falls back to its own search, which is no worse.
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


## Where the ring goes from here in a direction. Godot's own search is not used
## for this: it only looks inside the focused control's own branch of the tree,
## which makes an island of anything living in its own CanvasLayer - the pause
## button, the pencil's tip - and an island is a thing the gamepad cannot reach.
## Picking from everything the gamepad may reach has no islands by construction.
func neighbor_in_direction(from: Control, side: int) -> Control:
	return _nearest_in_direction(from, side)


## Moves the ring one step in a direction. Returns whether it moved.
func focus_in_direction(from: Control, side: int) -> bool:
	var target := neighbor_in_direction(from, side)
	if target == null:
		return false
	target.grab_focus()
	_last_focused = target
	return true


## The closest thing the gamepad may reach that lies that way.
func _nearest_in_direction(from: Control, side: int) -> Control:
	var origin := from.get_global_rect().get_center()
	var best: Control = null
	var best_score := INF
	for c in _reachable:
		if c == from or not is_instance_valid(c):
			continue
		var delta := c.get_global_rect().get_center() - origin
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


## Changes a control's focus_mode, remembering what the scene asked for the
## first time it is touched so the mouse can have it back exactly.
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
		# The ring is the pointer now; a second one parked in the middle of the
		# screen is just something sitting on top of a cell.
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


## Puts the ring on the best control that can take it, and says which that was.
func focus_first_available() -> Control:
	refresh_focus_scope()
	return _focused_control()


## Called when a screen changes: the remembered control belongs to a scene that
## is going away, so forget it and let the new screen choose.
func reset_focus_memory() -> void:
	_last_focused = null
	if using_gamepad:
		refresh_focus_scope()
