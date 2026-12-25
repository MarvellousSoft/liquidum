class_name MainMenuGamepadNav
extends RefCounted

## Handles MainMenu's gamepad start shortcut, per-screen focus visibility
## filtering (Main Menu / Level Hub / Extra Level Hub), and 4-column focus navigation.

const CENTER_BUTTON_PATHS := [
	"MainButtonsContainer/VBoxContainer/Play",
	"MainButtonsContainer/VBoxContainer/ExtraLevelsButton",
	"MainButtonsContainer/VBoxContainer/RandomButton",
	"MainButtonsContainer/VBoxContainer/EditorButton",
	"MainButtonsContainer/VBoxContainer/Workshop",
	"MainButtonsContainer/VBoxContainer/ExitButton",
]

var _menu: Control


func _init(menu: Control) -> void:
	_menu = menu


func handle_unhandled_input(event: InputEvent) -> bool:
	if event is InputEventJoypadButton and event.pressed:
		if (event as InputEventJoypadButton).button_index == JOY_BUTTON_START \
				and not ConfirmationScreen.active and not _menu.Settings.is_disabled:
			_menu.Settings.toggle_pause()
			_menu.accept_event()
			return true
	return false


func can_visit_child(child: Node) -> bool:
	var n := child.name
	if n == &"Camera2D":
		return true
	var states = _menu.STATES
	if n == &"SettingsScreen":
		if _menu.Settings.active:
			return true
		if _menu.cur_state == states.LEVEL_HUB and _is_hub_transitioning(_menu.LevelHub):
			return false
		if _menu.cur_state == states.EXTRA_LEVEL_HUB and _menu.has_node("%ExtraLevelHub") \
				and _is_hub_transitioning(_menu.get_node("%ExtraLevelHub")):
			return false
		return true
	match _menu.cur_state:
		states.MAIN_MENU:
			return n in [&"MainButtonsContainer", &"InfoVBox", &"ProfileButton", &"PlayerDisplayButton", &"RecurringEvents"]
		states.LEVEL_HUB:
			if _menu.LevelHub.level_focused:
				return n == &"LevelHub"
			return n in [&"LevelHub", &"BackButton"]
		states.EXTRA_LEVEL_HUB:
			if _menu.has_node("%ExtraLevelHub") and _menu.get_node("%ExtraLevelHub").level_focused:
				return n == &"ExtraLevelHub"
			return n in [&"ExtraLevelHub", &"BackExtra"]
	return true


func next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	if _menu.cur_state != _menu.STATES.MAIN_MENU:
		return null

	var center: Array[Control] = []
	for path in CENTER_BUTTON_PATHS:
		GamepadNav.append_usable(center, _menu.get_node_or_null(path))

	var profile_btn := _menu.get_node_or_null("%ProfileButton") as Control
	var player_btn := _menu.get_node_or_null("%PlayerDisplayButton/Button") as Control
	var pause_btn: Control = _menu.Settings.PauseButton if _menu.Settings != null else null
	var top: Array[Control] = []
	GamepadNav.append_usable(top, profile_btn)
	GamepadNav.append_usable(top, player_btn)
	GamepadNav.append_usable(top, pause_btn)

	var left: Array[Control] = []
	GamepadNav.collect_usable_buttons(_menu.get_node_or_null("%WeeklyButton"), left, true)
	GamepadNav.collect_usable_buttons(_menu.get_node_or_null("%DailyButton"), left, true)

	var right: Array[Control] = []
	GamepadNav.collect_usable_buttons(_menu.get_node_or_null("InfoVBox"), right, true)

	var idx := center.find(from)
	if idx != -1:
		var center_top: Control = player_btn if (player_btn != null and top.has(player_btn)) \
			else (top[0] if not top.is_empty() else null)
		return _step_column(center, idx, from, side, is_repeat, center_top, left, right)

	idx = top.find(from)
	if idx != -1:
		match side:
			SIDE_LEFT:
				return GamepadNav.step_list(top, idx, -1, is_repeat)
			SIDE_RIGHT:
				return GamepadNav.step_list(top, idx, 1, is_repeat)
			SIDE_BOTTOM:
				if from == pause_btn and not right.is_empty():
					return right[0]
				return center[0] if not center.is_empty() else from
			SIDE_TOP:
				return from

	idx = left.find(from)
	if idx != -1:
		var left_top: Control = profile_btn if (profile_btn != null and top.has(profile_btn)) else null
		return _step_column(left, idx, from, side, is_repeat, left_top, [], center)

	idx = right.find(from)
	if idx != -1:
		var right_top: Control = pause_btn if (pause_btn != null and top.has(pause_btn)) else null
		return _step_column(right, idx, from, side, is_repeat, right_top, center, [])

	return null


static func _step_column(
	col: Array[Control],
	idx: int,
	from: Control,
	side: int,
	is_repeat: bool,
	top_target: Control,
	left_col: Array[Control],
	right_col: Array[Control]
) -> Control:
	match side:
		SIDE_TOP:
			if idx > 0:
				return col[idx - 1]
			return top_target if top_target != null else from
		SIDE_BOTTOM:
			return GamepadNav.step_list(col, idx, 1, is_repeat)
		SIDE_LEFT:
			var target := GamepadNav.pick_closest_y(left_col, from)
			return target if target != null else from
		SIDE_RIGHT:
			var target := GamepadNav.pick_closest_y(right_col, from)
			return target if target != null else from
	return from


static func _is_hub_transitioning(hub: Node) -> bool:
	if hub == null or not hub.level_focused:
		return false
	var sec = hub.get_focused_section()
	if sec == null or not sec.focused:
		return true
	return sec.Levels.modulate.a <= 0.01
