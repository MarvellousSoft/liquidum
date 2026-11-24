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
## The control that had focus is remembered while the mouse is in charge, so
## picking the gamepad back up continues from where it was instead of jumping to
## the top of the screen.

signal device_changed(using_gamepad: bool)

## Sticks report tiny values at rest; below this a motion event is not the
## player reaching for the gamepad.
const STICK_DEADZONE := 0.5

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

# Controls whose focus_mode this manager changed, and what it was before, so
# going back to the mouse restores exactly what the scene asked for.
var _borrowed_focus: Dictionary = {}
# Where the gamepad was last pointing, to come back to it.
var _last_focused: Control = null


## Gamepad buttons for actions that only had keys. These are registered here
## rather than in project.godot because the built-in ui_* actions are not
## persisted by ProjectSettings.save(), and hand-writing their serialised event
## objects into the file is a good way to corrupt it.
const GAMEPAD_BINDINGS := {
	"ui_accept": JOY_BUTTON_A,
	"ui_cancel": JOY_BUTTON_B,
	"return": JOY_BUTTON_B,
}


func _bind_gamepad_buttons() -> void:
	for action in GAMEPAD_BINDINGS:
		if not InputMap.has_action(action):
			push_warning("ControllerManager: no action named %s" % action)
			continue
		var button: int = GAMEPAD_BINDINGS[action]
		var already := false
		for e in InputMap.action_get_events(action):
			if e is InputEventJoypadButton and e.button_index == button:
				already = true
				break
		if already:
			continue
		var event := InputEventJoypadButton.new()
		event.button_index = button
		InputMap.action_add_event(action, event)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bind_gamepad_buttons()
	# Buttons appear and disappear all the time (menus, dialogs, the level
	# hub rebuilding its sections), so new ones have to be caught as they
	# arrive or they would be unreachable until the next device switch.
	get_tree().node_added.connect(_on_node_added)


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if event.pressed:
			using_gamepad = true
	elif event is InputEventJoypadMotion:
		if absf(event.axis_value) >= STICK_DEADZONE:
			using_gamepad = true
	elif event is InputEventMouseMotion or event is InputEventMouseButton:
		using_gamepad = false
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		using_gamepad = false


func _on_node_added(node: Node) -> void:
	if not using_gamepad:
		return
	if node is Control:
		_lend_focus(node)


## True when this control should be reachable with a gamepad. Only buttons:
## sliders and text fields keep whatever the scene gave them, since a focus
## ring on a label would be noise and a LineEdit already takes focus to type.
func _should_be_focusable(c: Control) -> bool:
	if not (c is BaseButton):
		return false
	if c.focus_mode != Control.FOCUS_NONE:
		return false
	return true


func _lend_focus(c: Control) -> void:
	if not _should_be_focusable(c):
		return
	_borrowed_focus[c] = c.focus_mode
	c.focus_mode = Control.FOCUS_ALL


func _walk(node: Node) -> void:
	if node is Control:
		_lend_focus(node)
	for child in node.get_children():
		_walk(child)


func _enter_gamepad_mode() -> void:
	_walk(get_tree().root)
	# Give the ring somewhere to be: where it was, or the first thing on screen.
	if _last_focused != null and is_instance_valid(_last_focused) \
			and _last_focused.is_inside_tree() and _last_focused.is_visible_in_tree():
		_last_focused.grab_focus()
	else:
		focus_first_available()


func _leave_gamepad_mode() -> void:
	var focused := _focused_control()
	if focused != null:
		_last_focused = focused
		focused.release_focus()
	for c in _borrowed_focus:
		if is_instance_valid(c):
			c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.clear()


func _focused_control() -> Control:
	var vp := get_viewport()
	return vp.gui_get_focus_owner() if vp != null else null


## Puts the ring on the first button that can take it. Used when the remembered
## one is gone, which is what happens after changing screens.
func focus_first_available() -> Control:
	var found := _first_focusable(get_tree().root)
	if found != null:
		found.grab_focus()
	return found


func _first_focusable(node: Node) -> Control:
	if node is Control:
		var c: Control = node
		if c is BaseButton and c.focus_mode != Control.FOCUS_NONE \
				and c.is_visible_in_tree() and not c.disabled:
			return c
	for child in node.get_children():
		var found := _first_focusable(child)
		if found != null:
			return found
	return null


## Called when a screen changes: the remembered control belongs to a scene that
## is going away, so forget it and let the new screen choose.
func reset_focus_memory() -> void:
	_last_focused = null
	if using_gamepad:
		focus_first_available()
