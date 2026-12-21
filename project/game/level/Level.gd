class_name Level
extends Control

const COUNTER_DELAY_STARTUP = .3
const DESIRED_GRID_W = {
	"desktop": 1300,
	"mobile": 700,
}
const SIZES = {
	"desktop" = {
		"window_size": Vector2(3840, 2160),
	},
	"mobile" = {
		"window_size": Vector2(720, 1280),
	}
}
const AQUARIUM_BUTTON_ICONS = {
	"dark": {
		"normal" : preload("res://assets/images/ui/aquarium_button/aquarium_button_dark_normal.png"),
		"pressed" : preload("res://assets/images/ui/aquarium_button/aquarium_button_dark_pressed.png"),
	},
	"normal": {
		"normal" : preload("res://assets/images/ui/aquarium_button/aquarium_button_normal.png"),
		"pressed" : preload("res://assets/images/ui/aquarium_button/aquarium_button_pressed.png"),
	}
}
const THEMES = {
	"normal": {
		"tutorial_panel": preload("res://assets/ui/TutorialPanel.tres"),
	},
	"dark": {
		"tutorial_panel": preload("res://assets/ui/TutorialPanelDark.tres"),
	},
}
const DIFFICULTY_NAMES = [
	"EASY_BUTTON", "MEDIUM_BUTTON", "HARD_BUTTON",\
	"EXPERT_BUTTON", "INSANE_BUTTON"
]
const MAX_EXTRA_RICH_PRESENCE := 7

signal won(info: WinInfo)
signal had_first_win
signal share(mistakes: int, secs: int)

class WinInfo:
	var first_win: bool
	var mistakes: int
	var total_marathon_mistakes: int
	var time_secs: float
	func _init(first_win_: bool, mistakes_: int, total_marathon_mistakes_: int, time_secs_: float) -> void:
		first_win = first_win_
		mistakes = mistakes_
		total_marathon_mistakes = total_marathon_mistakes_
		time_secs = time_secs_

@onready var GridNode: GridView = %GridView
@onready var TimerContainer = %TimerContainer
@onready var TimerLabel = %TimerLabel
@onready var Counters = {
	"water": %WaterCounter,
	"boat": %BoatCounter,
	"mistake": %MistakeCounter,
}
@onready var BrushPicker = %BrushPicker
@onready var AquariumHints: AquariumHintContainer = %AquariumHintContainer
@onready var AnimPlayer: AnimationPlayer = $AnimationPlayer
@onready var WaveEffect = %WaveEffect
@onready var ResetButton: TextureButton = %ResetButton
@onready var BackButton = %BackButton
@onready var Settings = $SettingsScreen
@onready var ContinueAnim = %ContinueAnim
@onready var Description: Label = $Description/Scroll/Label
@onready var DescriptionScroll: ScrollContainer = $Description/Scroll
@onready var TitleBanner: PanelContainer = $Title/TitleBanner
@onready var TitleLabel: Label = $Title/TitleBanner/Label
@onready var TitleEdit: LineEdit = $Title/Edit

var update_expected_waters : bool
var update_expected_boats : bool
var process_game := false
var running_time : float = 0
var grid: GridModel = null
var initial_mistakes := 0
var level_name := ""
var level_number := -1
var section_number := -1
var full_name: String
var description: String
# Has completion data but outdated grid data
var dummy_save := UserLevelSaveData.new({}, true, 0, 0.0)
var workshop_id := -1
var game_won := false
var reset_text := &"CONFIRM_RESET_LEVEL"
var won_before := false
var reset_mistakes_on_empty := true
var reset_mistakes_on_reset := true
var solve_thread: Thread =  null
var last_saved: int
var last_saved_ago: int = -1
# Used only for rich presence
var difficulty := -1
var difficulty_name := ""
var flavor := -1
var marathon_left := -1
var marathon_total := -1
var seed_str := ""
var manually_seeded := false
var fully_setup := false
var _level_started := false
var extra_section := -1
var extra_level_number := -1
var recurring_marathon_left := -1
var _gamepad_hints_bar: PanelContainer = null
var _gamepad_hints_hbox: HBoxContainer = null


func _ready():
	if not Global.is_mobile:
		_build_gamepad_hints_bar()
		ControllerManager.device_changed.connect(_on_gamepad_device_changed)
		Profile.invert_mouse_changed.connect(_on_invert_mouse_changed)
	Global.dev_mode_toggled.connect(_on_dev_mode_toggled)
	Profile.show_timer_changed.connect(_on_show_timer_changed)
	Profile.dark_mode_toggled.connect(_on_dark_mode_changed)
	_on_dark_mode_changed(Profile.get_option("dark_mode"))
	Profile.allow_mistakes_changed.connect(_on_allow_mistakes_changed)
	Profile.progress_on_unkown_changed.connect(_on_progress_on_unkown_changed)
	TimerContainer.visible = not grid.editor_mode() and Profile.get_option("show_timer")
	Counters.mistake.visible = not grid.editor_mode() and not Profile.get_option("allow_mistakes")
	if not Global.is_mobile:
		%MistakesAreCounted.visible = not grid.editor_mode() and Profile.get_option("allow_mistakes") and has_node("LeaderboardDisplay")
	var seed_label := get_node_or_null("%Seed")
	if seed_label != null:
		if seed_str.is_empty():
			seed_label.hide()
		else:
			seed_label.text = "Seed: %s" % seed_str
	if not Global.is_mobile:
		# Doesn't auto translate
		$Description/Edit.placeholder_text = tr("LEVEL_DESCRIPTION_PLACEHOLDER")
		%DevContainer.visible = Global.is_dev_mode()
		%PlaytestButton.visible = false
		%UniquenessCheck.visible = false
	set_level_names_and_descriptions()
	update_timer_label()
	if not Global.is_mobile:
		reset_tutorial()
	else:
		update_aquarium_button_icon()
	%PlayAgainButton.hide()
	if (difficulty != -1 and marathon_left != 0) or level_name.begins_with("endless_") or is_weekly():
		%PlayAgainButton.show()
		update_play_again_button_label()
	if marathon_left == 0 or recurring_marathon_left == 0 and not is_daily():
		%ContinueButton.text = "FINISH_MARATHON"
	elif marathon_left > 0 or recurring_marathon_left > 0:
		%ContinueButton.text = tr("CONTINUE_MARATHON") % [marathon_left if marathon_left > 0 else recurring_marathon_left]
	if is_campaign_level():
		if not Global.is_mobile:
			$SteamRichPresence.set_group("campaign")
			$SteamRichPresence.set_display("#Campaign")
			$SteamRichPresence.set_key_value("section", str(section_number))
			$SteamRichPresence.set_key_value("level", str(level_number))
		var data = FileManager.load_campaign_level_data(section_number, level_number)
		if not data.tutorial.is_empty() and not Global.is_mobile:
			if add_tutorial(data.tutorial):
				%TutorialContainer.show()
		else:
			if not Global.is_mobile:
				%TutorialContainer.hide()
	else:
		if not Global.is_mobile:
			%TutorialContainer.hide()
			if grid.editor_mode():
				$SteamRichPresence.set_group("editor")
				$SteamRichPresence.set_display("#Editor")
			elif workshop_id != -1:
				$SteamRichPresence.set_group("workshop")
				$SteamRichPresence.set_display("#Workshop")
				$SteamRichPresence.set_key_value("level", full_name)
			elif is_daily():
				$SteamRichPresence.set_group("daily")
				$SteamRichPresence.set_display("#Daily")
			elif is_weekly():
				$SteamRichPresence.set_group("daily")
				$SteamRichPresence.set_display("#Weekly")
				$SteamRichPresence.set_key_value("level", str(RecurringMarathon.idx_from_level_name(level_name)))
			elif extra_section != -1 and extra_level_number == -1:
				$SteamRichPresence.set_group("extra_island")
				if extra_section > MAX_EXTRA_RICH_PRESENCE:
					$SteamRichPresence.set_display("#ExtraIsland")
					$SteamRichPresence.set_key_value("section", tr(ExtraLevelLister.section_name(extra_section)))
				else:
					$SteamRichPresence.set_display("#ExtraIslandLoc")
					$SteamRichPresence.set_key_value("section", str(extra_section))
				$SteamRichPresence.set_key_value("level", "∞")
			elif difficulty != -1: # If there is extra_section, prioritize that first
				$SteamRichPresence.set_group("random")
				$SteamRichPresence.set_display("#Random")
				$SteamRichPresence.set_key_value("difficulty", str(difficulty))
			elif extra_section != -1 and extra_level_number != -1:
				$SteamRichPresence.set_group("extra_island")
				if extra_section > MAX_EXTRA_RICH_PRESENCE:
					$SteamRichPresence.set_display("#ExtraIsland")
					$SteamRichPresence.set_key_value("section", tr(ExtraLevelLister.section_name(extra_section)))
				else:
					$SteamRichPresence.set_display("#ExtraIslandLoc")
					$SteamRichPresence.set_key_value("section", str(extra_section))
				$SteamRichPresence.set_key_value("level", str(extra_level_number))
				var tutorial := ExtraLevelLister.get_level_tutorial(extra_section, extra_level_number)
				if not tutorial.is_empty():
					if add_tutorial(tutorial):
						%TutorialContainer.show()
			else:
				# Assuming we're on playtesting
				$SteamRichPresence.set_group("editor")
				$SteamRichPresence.set_display("#Editor")
	GridNode.hide()
	await TransitionManager.transition_finished
	GridNode.show()
	await setup()
	if workshop_id != -1 and SteamManager.enabled:
		SteamManager.steam.startPlaytimeTracking([workshop_id])
	fully_setup = true

func _enter_tree():
	if GridNode:
		scale_grid()
		if not Global.is_mobile:
			%PlaytestButton.visible = editor_mode()
			%UniquenessCheck.visible = editor_mode() and not Global.is_dev_mode()
			%LastSaved.visible = editor_mode()


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_on_gamepad_device_changed):
		ControllerManager.device_changed.disconnect(_on_gamepad_device_changed)
	if Profile.invert_mouse_changed.is_connected(_on_invert_mouse_changed):
		Profile.invert_mouse_changed.disconnect(_on_invert_mouse_changed)
	CursorManager.reset_cursor()
	if workshop_id != -1 and SteamManager.enabled:
		SteamManager.steam.stopPlaytimeTracking([workshop_id])
	# Cancel solve if it still exists
	if not Global.is_mobile and has_node("%CancelUniqCheck"):
		%CancelUniqCheck.button_pressed = true


func _process(dt):
	if grid.editor_mode():
		update_last_saved()
	if process_game and not grid.editor_mode():
		running_time += dt
		update_timer_label()
	Global.alpha_fade_node(dt, %TutorialDisplayBG, %TutorialDisplay.is_active(), 4.0, true)


func _input(event: InputEvent) -> void:
	if Global.is_dev_mode() and event.is_action_pressed(&"debug_1"):
		win()
	if Global.is_mobile and event is InputEventMouseMotion and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		# We don't have these in real mobiles so let's hide them in desktop
		accept_event()
	if %PaintManager.active and event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			%BrushPicker.switch_eraser_mode()

func _back_logic() -> void:
	if Settings.active:
		Settings.toggle_pause()
	elif %TutorialDisplay.active:
		%TutorialDisplay._on_close_button_pressed()
	else:
		_on_back_button_pressed()
	

func _notification(what: int) -> void:
	if what == MainLoop.NOTIFICATION_CRASH or what == Node.NOTIFICATION_EXIT_TREE:
		maybe_save()
	elif what == Node.NOTIFICATION_WM_GO_BACK_REQUEST:
		_back_logic()

func _unhandled_input(event):
	if event is InputEventJoypadButton and event.pressed:
		var btn := (event as InputEventJoypadButton).button_index
		if btn == JOY_BUTTON_START and not game_won and not Settings.is_disabled and not %TutorialDisplay.active and not ConfirmationScreen.active:
			Settings.toggle_pause()
			accept_event()
			return
		if btn == JOY_BUTTON_RIGHT_STICK and ControllerManager.using_gamepad and not game_won and not Settings.active and not %TutorialDisplay.active and not ConfirmationScreen.active and not %PaintManager.active:
			GridNode.toggle_gamepad_preview()
			accept_event()
			return
		if btn == JOY_BUTTON_LEFT_STICK and ControllerManager.using_gamepad and not game_won and not Settings.active and not %TutorialDisplay.active and not %PaintManager.active:
			if GridNode.has_focus():
				var target: Control = BrushPicker.get_focus_target()
				if target == null:
					target = BackButton
				if target != null and is_instance_valid(target):
					ControllerManager.refresh_focus_scope()
					target.grab_focus()
			elif not GridNode.disabled:
				ControllerManager.refresh_focus_scope()
				GridNode.grab_focus()
			accept_event()
			return
	if event.is_action_pressed("return"):
		if Settings.active or %TutorialDisplay.active:
			_back_logic()
		elif ControllerManager.using_gamepad and has_node("%PaintManager") and %PaintManager.active and %PaintManager.gamepad_cursor != null and not %PaintManager.gamepad_cursor.has_focus():
			ControllerManager.refresh_focus_scope()
			%PaintManager.gamepad_cursor.claim()
		elif ControllerManager.using_gamepad and not game_won and not GridNode.disabled and not GridNode.has_focus():
			ControllerManager.refresh_focus_scope()
			GridNode.grab_focus()
		else:
			_back_logic()


func gamepad_can_visit_child(child: Node) -> bool:
	if (not _level_started or scaling_grid) and not game_won:
		var n := child.name
		if n == &"SettingsScreen" and Settings != null and Settings.active:
			return true
		if n == &"TutorialDisplayContainer" and has_node("%TutorialDisplay") and %TutorialDisplay.active:
			return true
		return false
	return true


func get_active_gamepad_grid() -> Control:
	if game_won or GridNode.disabled or Settings.active or %TutorialDisplay.active or ConfirmationScreen.active:
		return null
	if has_node("%PaintManager") and bool(%PaintManager.active):
		return null
	return GridNode


func _is_level_nav_usable(c: Node) -> bool:
	if c == null or not is_instance_valid(c) or not (c is Control):
		return false
	var ctrl := c as Control
	if not ctrl.is_visible_in_tree():
		return false
	if ctrl is BaseButton and (ctrl as BaseButton).disabled:
		return false
	return true


func gamepad_next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	var paint_cursor: Control = %PaintManager.gamepad_cursor if has_node("%PaintManager") else null
	if not editor_mode():
		var left_buttons: Array[Control] = []
		for c in [BackButton, get_node_or_null("%TutorialButton")]:
			if _is_level_nav_usable(c):
				left_buttons.append(c as Control)
		var right_buttons: Array[Control] = []
		for c in [ResetButton, Settings.PauseButton if Settings != null else null]:
			if _is_level_nav_usable(c):
				right_buttons.append(c as Control)
		var hud_buttons: Array[Control] = []
		hud_buttons.append_array(left_buttons)
		hud_buttons.append_array(right_buttons)
		if from == GridNode or (paint_cursor != null and from == paint_cursor):
			if hud_buttons.is_empty():
				return null
			if side == SIDE_TOP or side == SIDE_LEFT:
				return left_buttons[0] if not left_buttons.is_empty() else hud_buttons[0]
			if side == SIDE_BOTTOM or side == SIDE_RIGHT:
				return right_buttons[0] if not right_buttons.is_empty() else hud_buttons[hud_buttons.size() - 1]
			return null
		var h_idx := hud_buttons.find(from)
		if h_idx != -1:
			match side:
				SIDE_LEFT:
					if h_idx > 0:
						return hud_buttons[h_idx - 1]
					return from if is_repeat else hud_buttons[hud_buttons.size() - 1]
				SIDE_RIGHT:
					if h_idx + 1 < hud_buttons.size():
						return hud_buttons[h_idx + 1]
					return from if is_repeat else hud_buttons[0]
				SIDE_BOTTOM:
					if from == BackButton and left_buttons.size() > 1:
						return left_buttons[1]
					return from
				SIDE_TOP:
					if left_buttons.size() > 1 and from == left_buttons[1]:
						return left_buttons[0]
					return from
		return null

	var top_row: Array[Control] = []
	if _is_level_nav_usable(BackButton):
		top_row.append(BackButton as Control)
	if BrushPicker != null and BrushPicker.is_visible_in_tree():
		for b in BrushPicker.get_ordered_focusables():
			if _is_level_nav_usable(b):
				top_row.append(b)
	for c in [ResetButton, Settings.PauseButton if Settings != null else null]:
		if _is_level_nav_usable(c):
			top_row.append(c as Control)

	if from == GridNode or (paint_cursor != null and from == paint_cursor):
		if side == SIDE_TOP and not top_row.is_empty():
			var anchor: Control = BrushPicker.get_focus_target() if BrushPicker != null else null
			return anchor if (anchor != null and top_row.has(anchor)) else top_row[0]
		return null

	var idx := top_row.find(from)
	if idx != -1:
		match side:
			SIDE_LEFT:
				if idx > 0:
					return top_row[idx - 1]
				return from if is_repeat else top_row[top_row.size() - 1]
			SIDE_RIGHT:
				if idx + 1 < top_row.size():
					return top_row[idx + 1]
				return from if is_repeat else top_row[0]
			SIDE_TOP:
				return from
			SIDE_BOTTOM:
				return null
	return null


func _tr_pad(key: String, fallback: String) -> String:
	var t := tr(key)
	return fallback if t == key else t


func _build_gamepad_hints_bar() -> void:
	if _gamepad_hints_bar != null and is_instance_valid(_gamepad_hints_bar):
		return
	_gamepad_hints_bar = PanelContainer.new()
	_gamepad_hints_bar.name = "GamepadHintsBar"
	_gamepad_hints_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gamepad_hints_bar.focus_mode = Control.FOCUS_NONE
	_gamepad_hints_bar.anchor_left = 0.0
	_gamepad_hints_bar.anchor_right = 0.0
	_gamepad_hints_bar.anchor_top = 1.0
	_gamepad_hints_bar.anchor_bottom = 1.0
	_gamepad_hints_bar.offset_left = 40.0
	_gamepad_hints_bar.offset_bottom = -36.0
	_gamepad_hints_bar.grow_horizontal = Control.GROW_DIRECTION_END
	_gamepad_hints_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(18)
	style.content_margin_left = 24.0
	style.content_margin_right = 24.0
	style.content_margin_top = 12.0
	style.content_margin_bottom = 12.0
	style.set_border_width_all(3)
	_gamepad_hints_bar.add_theme_stylebox_override(&"panel", style)
	_gamepad_hints_hbox = HBoxContainer.new()
	_gamepad_hints_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gamepad_hints_hbox.add_theme_constant_override(&"separation", 24)
	_gamepad_hints_bar.add_child(_gamepad_hints_hbox)
	add_child(_gamepad_hints_bar)
	_apply_gamepad_hints_bar_colors(Profile.get_option("dark_mode"))
	_update_gamepad_hints_bar()


func _apply_gamepad_hints_bar_colors(is_dark: bool) -> void:
	if _gamepad_hints_bar == null or not is_instance_valid(_gamepad_hints_bar):
		return
	var style := _gamepad_hints_bar.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null:
		return
	if is_dark:
		style.bg_color = Color(0.035, 0.212, 0.349, 0.85)
		style.border_color = Color(0.671, 1.0, 0.82, 0.55)
	else:
		style.bg_color = Color(0.016, 0.106, 0.220, 0.82)
		style.border_color = Color(0.671, 1.0, 0.82, 0.45)


func _add_hint_entry(glyph_names: Array, label_text: String) -> void:
	var item := HBoxContainer.new()
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_theme_constant_override(&"separation", 8)
	for g_name in glyph_names:
		var g := GamepadGlyph.new()
		g.glyph = str(g_name)
		g.always_shown = true
		g.custom_minimum_size = GamepadGlyph.natural_size(str(g_name), 60.0)
		g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		item.add_child(g)
	var lbl := Label.new()
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.text = label_text
	lbl.add_theme_font_override(&"font", preload("res://assets/fonts/Bold.otf"))
	lbl.add_theme_font_size_override(&"font_size", 44)
	lbl.add_theme_color_override(&"font_color", Color(0.851, 1.0, 0.886, 1.0))
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	item.add_child(lbl)
	_gamepad_hints_hbox.add_child(item)


func _update_gamepad_hints_bar() -> void:
	if _gamepad_hints_bar == null or not is_instance_valid(_gamepad_hints_bar):
		return
	var show_bar := ControllerManager.using_gamepad and not game_won
	_gamepad_hints_bar.visible = show_bar
	if not show_bar:
		return
	for child in _gamepad_hints_hbox.get_children():
		_gamepad_hints_hbox.remove_child(child)
		child.queue_free()
	var in_paint := has_node("%PaintManager") and bool(%PaintManager.active)
	if in_paint:
		_add_hint_entry(["a"], _tr_pad("PAD_PAINT", "Paint"))
		_add_hint_entry(["b"], _tr_pad("PAD_ERASER", "Eraser"))
		_add_hint_entry(["x"], _tr_pad("PAD_VISIBILITY", "Visibility"))
		_add_hint_entry(["y"], _tr_pad("PAD_CLEAR", "Clear"))
		_add_hint_entry(["lb", "rb"], _tr_pad("PAD_COLOR", "Color"))
	elif editor_mode() and GridNode.brush_mode == E.BrushMode.Wall:
		var inverted: bool = not Global.is_mobile and Profile.get_option("invert_mouse")
		_add_hint_entry(["b" if inverted else "a"], _tr_pad("PAD_WALL_ADD", "Add wall"))
		_add_hint_entry(["a" if inverted else "b"], _tr_pad("PAD_WALL_REMOVE", "Remove wall"))
		_add_hint_entry(["lb"], _tr_pad("PAD_UNDO", "Undo"))
		_add_hint_entry(["rb"], _tr_pad("PAD_REDO", "Redo"))
	else:
		_add_hint_entry(["lb"], _tr_pad("PAD_UNDO", "Undo"))
		_add_hint_entry(["rb"], _tr_pad("PAD_REDO", "Redo"))
		if not editor_mode():
			_add_hint_entry(["r3"], _tr_pad("PAD_PREVIEW", "Preview"))
	_place_gamepad_hints_bar()


const GAMEPAD_HINTS_GAP := 16.0

## The bar shares the bottom-left corner with the seed, the level description
## and the tutorial panel. It rises above the description when there is one, but
## a tutorial owns that corner outright, so there the bar stays underneath it.
func _place_gamepad_hints_bar() -> void:
	var floor_y := global_position.y + size.y
	var bottom := floor_y - 36.0
	if editor_mode():
		bottom = floor_y - 200.0
	else:
		var seed_label := get_node_or_null("%Seed") as Control
		if seed_label != null and seed_label.visible and not seed_str.is_empty():
			bottom = floor_y - 124.0
	var description_band := get_node_or_null("Description") as Control
	if description_band != null and description_band.visible and not description.is_empty():
		bottom = minf(bottom, description_band.global_position.y - GAMEPAD_HINTS_GAP)
	var tutorial := get_node_or_null("%TutorialContainer") as Control
	var tutorial_panel := get_node_or_null("%TutorialPanelContainer") as Control
	if tutorial != null and tutorial.visible and tutorial_panel != null:
		var bar_height := _gamepad_hints_bar.get_combined_minimum_size().y
		bottom = maxf(bottom, tutorial_panel.get_global_rect().end.y + GAMEPAD_HINTS_GAP + bar_height)
	_gamepad_hints_bar.offset_bottom = minf(bottom, floor_y - 36.0) - floor_y


func _on_gamepad_device_changed(_using_gamepad: bool) -> void:
	_update_gamepad_hints_bar()


func _on_invert_mouse_changed(_on: bool) -> void:
	_update_gamepad_hints_bar()

func _on_input_fallback_gui_input(event: InputEvent) -> void:
	if Global.is_mobile and event.is_pressed() and event is InputEventMouseButton:
		GridNode.remove_all_highlights()
		GridNode.remove_all_preview()

func _gui_input(event: InputEvent) -> void:
	if not Global.is_mobile and event is InputEventMouseButton and event.is_pressed():
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			pass
		elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			pass

func is_daily() -> bool:
	return level_name.begins_with("daily_")

func is_weekly() -> bool:
	return level_name.begins_with("weekly_")

func is_procedurally_generated() -> bool:
	return difficulty != -1 or (extra_section != -1 and extra_level_number == -1) or is_daily() or is_weekly()

func setup(try_load := true) -> void:
	if not grid.editor_mode():
		grid.prettify_hints(is_procedurally_generated())
	if not Global.is_mobile:
		%DevButtons.setup(grid)
	else:
		if section_number == 5 and level_number == 1:
			%AquariumButton/FingerAnim.show()
		else:
			%AquariumButton/FingerAnim.queue_free()
	BrushPicker.nowater_finger_anim(Global.is_mobile and section_number == 1 and level_number == 2)
	BrushPicker.set_paint_mode_visible(section_number != 1 or level_number >= 7)
	game_won = false
	last_saved = Time.get_ticks_msec()
	Counters.mistake.set_count(initial_mistakes)
	
	var visibility := HintVisibility.default(grid.rows(), grid.cols())
	
	if not level_name.is_empty() and try_load:
		if grid.editor_mode():
			var data := FileManager.load_editor_level(level_name)
			if data != null:
				$Description/Edit.text = data.description
				description = data.description
				TitleEdit.text = data.full_name
				full_name = data.full_name
				# Load with Testing to get hints then change to editor
				grid = GridExporter.new().load_data(grid, data.grid_data, GridModel.LoadMode.Testing)
				visibility = HintVisibility.from_grid(grid)
				grid.set_auto_update_hints(true)
		else:
			var save := FileManager.load_level(level_name)
			if save != null:
				grid = GridExporter.new().load_data(grid, save.grid_data, GridModel.LoadMode.ContentOnly)
				Counters.mistake.set_count(save.mistakes)
				running_time = save.timer_secs
				update_timer_label()
				dummy_save = save
	var skip_anims: bool = Profile.get_option("skip_animations")
	BrushPicker.setup(grid.editor_mode(), skip_anims)
	CursorManager.set_cursor(CursorManager.CursorMode.Water)
	GridNode.setup(grid, skip_anims)
	DescriptionScroll.visible = not editor_mode()
	if not Global.is_mobile:
		%PlaytestButton.visible = editor_mode()
		%UniquenessCheck.visible = editor_mode() and not Global.is_dev_mode()
		$Description/Edit.visible = editor_mode()
		%LastSaved.visible = editor_mode()
	TitleEdit.visible = editor_mode()
	TitleBanner.visible = not editor_mode() and full_name != ""
	if not editor_mode():
		var e_waters = GridNode.get_expected_waters()
		var e_boats = GridNode.get_expected_boats()
		update_expected_waters = e_waters > 0
		update_expected_boats = e_boats > 0
		Counters.water.visible = e_waters != -1
		Counters.boat.visible = e_boats > 0
		if not Global.is_mobile:
			%CountersPanel.visible = Counters.water.visible or Counters.boat.visible
		else:
			%AquariumButton.visible = not grid.grid_hints().expected_aquariums.is_empty()
			%HintsContainerSeparator1.visible = Counters.water.visible and Counters.boat.visible
			%HintsContainerSeparator2.visible = %AquariumButton.visible and (Counters.water.visible or Counters.boat.visible)
		var no_boat_hint := func(h: GridModel.LineHint) -> bool: return h.boat_count <= 0 and (h.boat_count_type == E.HintType.Hidden or h.boat_count_type == E.HintType.Zero)
		if e_boats <= 0 and grid.row_hints().all(no_boat_hint) and grid.col_hints().all(no_boat_hint):
			BrushPicker.disable_brush(E.BrushMode.Boat)
			BrushPicker.disable_brush(E.BrushMode.NoBoat)
			GridNode.set_brush_enabled(E.BrushMode.Boat, false)
			GridNode.set_brush_enabled(E.BrushMode.NoBoat, false)
		if is_campaign_level():
			if section_number == 1 and level_number == 1:
				BrushPicker.hide()
	else:
		Counters.water.visible = true
		Counters.boat.visible = true
		update_expected_waters = true
		update_expected_boats = true
		Counters.water.enable_editor()
		Counters.boat.enable_editor()
		Counters.mistake.hide()
		TimerContainer.hide()
	update_counters()
	
	%TutorialButton.visible = not grid.editor_mode()
	if not grid.editor_mode() and (is_campaign_level() or is_extra_level()):
		if is_extra_level():
			%TutorialDisplay.show_level_tutorial(extra_section, extra_level_number, true)
		else:
			%TutorialDisplay.show_level_tutorial(section_number, level_number, false)
	
	if not Global.is_mobile:
		%LevelLabel.visible = not grid.editor_mode()
	
	var delay = COUNTER_DELAY_STARTUP
	for counter in Counters.values():
		counter.startup(delay, skip_anims)
		delay += COUNTER_DELAY_STARTUP
	var expected_aqs := grid.grid_hints().expected_aquariums
	if editor_mode():
		expected_aqs = expected_aqs.duplicate()
		for aq in visibility.expected_aquariums:
			if not expected_aqs.has(aq):
				expected_aqs[aq] = 0
	AquariumHints.startup(delay, expected_aqs, grid.all_aquarium_counts(), GridNode.editor_mode, skip_anims)
	
	AnimPlayer.play("startup")
	if skip_anims:
		AnimPlayer.advance(AnimPlayer.current_animation_length)
	
	
	_apply_visibility(visibility)

	
	AudioManager.play_sfx("start_level")
	
	scale_grid()
	_update_gamepad_hints_bar()
	
	if not skip_anims:
		await get_tree().create_timer(GridNode.get_grid_delay(grid.rows(), grid.cols())).timeout
	
	process_game = true
	_level_started = true
	if ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")
	
	if Global.is_mobile and (is_campaign_level() or is_extra_level()):
		var data
		if is_campaign_level():
			data = FileManager.load_campaign_level_data(section_number, level_number)
		else:
			data = FileManager.load_extra_level_data(extra_section, extra_level_number)
		if not data.tutorial.is_empty() and Global.has_tutorial(data.tutorial):
			await get_tree().create_timer(.5).timeout
			_on_tutorial_button_pressed()


func update_last_saved() -> void:
	var new_last_saved_ago := (Time.get_ticks_msec() - last_saved) / 1000
	if last_saved_ago != new_last_saved_ago:
		last_saved_ago = new_last_saved_ago
		%LastSaved/Time.text = " %ds " % [last_saved_ago]

func set_level_names_and_descriptions():
	Description.text = description
	if not Global.is_mobile:
		$Description/Edit.text = description
	TitleLabel.text = full_name
	Settings.set_level_name(full_name, section_number, level_number)
	TitleEdit.text = full_name
	if not Global.is_mobile:
		%LevelLabel.text = tr(full_name)
		if section_number != -1 and level_number != -1:
			%SectionNumber.text = "%d - %d" % [section_number, level_number]
		else:
			%SectionNumber.text = ""


func is_campaign_level():
	return level_number != -1 and section_number != -1


func is_extra_level():
	return extra_level_number != -1 and extra_section != -1


func editor_mode() -> bool:
	return GridNode.editor_mode

func _on_theme_changed() -> void:
	if fully_setup:
		# I'm not super sure why this is necessary, but changing the theme seems to reset
		# the scale field of the GridNode, so let's calculate it again.
		scale_grid()

var scaling_grid := false

func scale_grid() -> void:
	if scaling_grid:
		return
	else:
		scaling_grid = true
	var prev_a := GridNode.modulate.a
	GridNode.modulate.a = 0.0
	
	await get_tree().process_frame
	await get_tree().process_frame
	
	var g_size = GridNode.get_grid_size()
	var w = DESIRED_GRID_W.desktop if not Global.is_mobile else DESIRED_GRID_W.mobile
	var s = min( w / g_size.x, w / g_size.y )
	GridNode.scale = Vector2(s, s)
	GridNode.modulate.a = prev_a
	GridNode.setup_cell_corners()
	scaling_grid = false
	if _level_started and ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")


func reset_tutorial():
	for child in %TutorialCenterContainer.get_children():
		%TutorialCenterContainer.remove_child(child)


func add_tutorial(tutorial_name):
	var tut = Global.get_tutorial(tutorial_name)
	if not tut:
		return false
	else:
		%TutorialCenterContainer.add_child(tut)
		return true


func update_counters() -> void:
	if update_expected_waters:
		Counters.water.set_count(GridNode.get_expected_waters() if GridNode.editor_mode else GridNode.get_missing_waters())
	if update_expected_boats:
		Counters.boat.set_count(GridNode.get_expected_boats() if GridNode.editor_mode else GridNode.get_missing_boats())
	AquariumHints.update_values(GridNode.grid_logic.grid_hints().expected_aquariums, GridNode.grid_logic.all_aquarium_counts(), GridNode.editor_mode)

static func time_str(secs: int) -> String:
	var hours = secs / 3600
	var minutes = secs % 3600 / 60
	var seconds = secs % 60
	if hours > 0:
		return "%01d:%02d:%02d" % [hours, minutes, seconds]
	else:
		return "%02d:%02d" % [minutes, seconds]

func _timer_str() -> String:
	return Level.time_str(int(running_time))

func update_timer_label() -> void:
	TimerLabel.text = _timer_str()


func maybe_save(delete_solution := false) -> void:
	if game_won and not delete_solution:
		# Already saved
		return
	if not level_name.is_empty():
		if editor_mode():
			# Let's put the visibility info in the grid
			var grid_logic := GridNode.grid_logic
			grid_logic.set_auto_update_hints(false)
			_update_visibilities(grid_logic)
			FileManager.save_editor_level(level_name, null, LevelData.new(full_name, description, grid_logic.export_data(), ""))
			last_saved = Time.get_ticks_msec()
			grid_logic.set_auto_update_hints(true)
		else:
			if delete_solution:
				if level_name in [RandomHub.RANDOM, "pandora"] or level_name.begins_with("endless_"):
					FileManager.clear_level(level_name)
					return
				grid.clear_content()
			var is_empty := grid.is_empty()
			dummy_save.is_empty = is_empty
			if is_empty and reset_mistakes_on_empty:
				dummy_save.mistakes = 0
				dummy_save.timer_secs = 0.0
			else:
				dummy_save.mistakes = Counters.mistake.count
				dummy_save.timer_secs = running_time
			dummy_save.grid_data = GridNode.grid_logic.export_data()
			FileManager.save_level(level_name, dummy_save)
			last_saved = Time.get_ticks_msec()


func add_playtime_tracking(stats: Array[String]) -> void:
	stats.append("total")
	$SteamPlaytimeTracker.stats = stats


func update_play_again_button_label() -> void:
	if is_weekly():
		%PlayAgainButton.text = "PAUSE_MARATHON"
		if recurring_marathon_left == 0:
			%PlayAgainButton.hide()
	elif marathon_left == -1:
		var new_name: String
		if not difficulty_name.is_empty():
			new_name = difficulty_name
		elif difficulty != -1 and difficulty < DIFFICULTY_NAMES.size():
			new_name = DIFFICULTY_NAMES[difficulty]
		else:
			new_name = "ENDLESS"
		%PlayAgainButton.text = tr("PLAY_AGAIN_NEW_LEVEL") % tr(new_name).to_lower()
	else:
		%PlayAgainButton.text = "ABANDON_MARATHON"


func reset_level() -> void:
	game_won = false
	if ConfirmationScreen.start_confirmation(reset_text):
		AudioManager.play_sfx("button_pressed")
		if not await ConfirmationScreen.pressed:
			return
	GridNode.grid_logic.clear_all()
	GridNode.setup(GridNode.grid_logic, Profile.get_option("skip_animations"))
	if reset_mistakes_on_reset:
		running_time = 0
		Counters.mistake.set_count(0)
	process_game = true
	GridNode.enable()
	if ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")
	Settings.enable_button()
	BackButton.disabled = false
	%TutorialButton.disabled = false
	%ContinueAnim.play(&"RESET")
	_update_gamepad_hints_bar()
	maybe_save()


func win() -> void:
	if game_won:
		return
	
	game_won = true
	process_game = false
	_update_gamepad_hints_bar()
	

	GridNode.remove_all_highlights()
	GridNode.remove_all_preview()
	GridNode.disable()
	BackButton.disabled = true
	%TutorialButton.disabled = true
	Settings.disable_button()
	
	AudioManager.play_sfx("win_level")
	WaveEffect.play()
	MobileRequestReview.maybe_request_review()
	
	won_before = dummy_save.is_completed()
	dummy_save.save_completion(Counters.mistake.count, running_time)
	maybe_save(true)
	won.emit(WinInfo.new(not won_before, int(Counters.mistake.count) - initial_mistakes, int(Counters.mistake.count), running_time))

	if _show_level_completed_ad():
		AdManager.preload_big_ad()
	await get_tree().create_timer(1.5).timeout
	
	ContinueAnim.play("show")
	if ControllerManager.using_gamepad:
		# Waiting for the animation to fade the button in: there is nothing to
		# put a ring around until it has.
		await get_tree().create_timer(0.4).timeout
		if is_inside_tree() and ControllerManager.using_gamepad:
			ControllerManager.refresh_focus_scope()
			%ContinueButton.grab_focus()

func _set_brush_cursor() -> void:
	if %PaintManager.active:
		CursorManager.set_cursor(CursorManager.CursorMode.Brush)
	else:
		var brush_name = E.BrushMode.find_key(GridNode.brush_mode)
		var new_cursor = CursorManager.CursorMode.get(brush_name, CursorManager.CursorMode.Normal)
		CursorManager.set_cursor(new_cursor)

func _on_brush_picker_brushed_picked(mode : E.BrushMode) -> void:
	GridNode.set_brush_mode(mode)
	GridNode.remove_all_preview()
	_set_brush_cursor()
	_update_gamepad_hints_bar()
	if ControllerManager.using_gamepad and not GridNode.disabled:
		ControllerManager.refresh_focus_scope()
		GridNode.grab_focus()


func _on_grid_updated() -> void:
	if not Global.is_mobile and %DevButtons.god_mode_enabled():
		GridNode.apply_strategies(%DevButtons.selected_strategies(), false, false)
	update_counters()
	if not editor_mode() and GridNode.is_level_finished():
		win()

# In hindsight, this was a mistake. We should always store hint visibility in the grid, and load
# it in the UI from there. This way, undos would Just Work™ and things would be stored in the
# model as they should.
class HintVisibility:
	var total_water: bool = false
	var total_boats: bool = true
	var expected_aquariums: Array[float] = []
	var row: Array[int]
	var col: Array[int]
	var cells: Dictionary = {} # Vector2i -> flags
	var default_cell_flag: int = HintBar.WATER_COUNT_VISIBLE
	static func default(n: int, m: int, start := HintBar.WATER_COUNT_VISIBLE) -> HintVisibility:
		var h := HintVisibility.new()
		h.default_cell_flag = start
		for i in n:
			h.row.append(start)
		for j in m:
			h.col.append(start)
		return h
	static func all_hidden(n: int, m: int) -> HintVisibility:
		return HintVisibility.default(n, m, 0)
	static func from_grid(grid: GridModel) -> HintVisibility:
		var h := HintVisibility.new()
		h.total_water = (grid.grid_hints().total_water != -1.)
		h.total_boats = (grid.grid_hints().total_boats != -1)
		h.expected_aquariums.assign(grid.grid_hints().expected_aquariums.keys())
		h.row.assign(grid.row_hints().map(HintVisibility._hint_to_flag))
		h.col.assign(grid.col_hints().map(HintVisibility._hint_to_flag))
		for i in grid.rows():
			for j in grid.cols():
				var c := grid.get_cell(i, j).hints()
				if c != null:
					h.cells[Vector2i(i, j)] = _cell_hint_to_flag(c)
		return h
	static func _cell_hint_to_flag(hint: GridModel.CellHints) -> int:
		var val := 0
		if hint.adj_water_count != -1.:
			val |= HintBar.WATER_COUNT_VISIBLE
		if hint.adj_water_count_type != E.HintType.Hidden:
			val |= HintBar.WATER_TYPE_VISIBLE
		return val
	static func _hint_to_flag(hint: GridModel.LineHint) -> int:
		var val := 0
		if hint.water_count != -1.:
			val |= HintBar.WATER_COUNT_VISIBLE
		if hint.water_count_type != E.HintType.Hidden:
			val |= HintBar.WATER_TYPE_VISIBLE
		if hint.boat_count != -1:
			val |= HintBar.BOAT_COUNT_VISIBLE
		if hint.boat_count_type != E.HintType.Hidden:
			val |= HintBar.BOAT_TYPE_VISIBLE
		return val
	func _update_line_hint(line_hint: GridModel.LineHint, flags: int) -> void:
		if not (flags & HintBar.BOAT_COUNT_VISIBLE):
			line_hint.boat_count = -1
		if not (flags & HintBar.BOAT_TYPE_VISIBLE) or line_hint.boat_count_type == E.HintType.Zero:
			line_hint.boat_count_type = E.HintType.Hidden
		if not (flags & HintBar.WATER_COUNT_VISIBLE):
			line_hint.water_count = -1.0
		if not (flags & HintBar.WATER_TYPE_VISIBLE) or line_hint.water_count_type == E.HintType.Zero:
			line_hint.water_count_type = E.HintType.Hidden
	func _update_cell_hint(hint: GridModel.CellHints, flags: int) -> void:
		if not (flags & HintBar.WATER_COUNT_VISIBLE):
			hint.adj_water_count = -1.0
		if not (flags & HintBar.WATER_TYPE_VISIBLE) or hint.adj_water_count_type == E.HintType.Zero:
			hint.adj_water_count_type = E.HintType.Hidden
	func apply_to_grid(grid: GridModel) -> void:
		var ghints := grid.grid_hints()
		var prev_boats := ghints.total_boats
		if not total_water:
			ghints.total_water = -1
		if not total_boats:
			ghints.total_boats = -1
		var all_aqs := grid.all_aquarium_counts()
		ghints.expected_aquariums.clear()
		for aq in expected_aquariums:
			ghints.expected_aquariums[aq] = all_aqs.get(aq, 0)
		for i in grid.rows():
			_update_line_hint(grid.row_hints()[i], row[i])
		for j in grid.cols():
			_update_line_hint(grid.col_hints()[j], col[j])
		for i in grid.rows():
			for j in grid.cols():
				var h := grid.get_cell(i, j).hints()
				if h != null:
					_update_cell_hint(h, cells.get(Vector2i(i, j), default_cell_flag))
		# Let's force boat amount if it would create schrodinger boats
		if grid.any_schrodinger_boats():
			ghints.total_boats = prev_boats
		grid.validate()


func _apply_visibility(h: HintVisibility) -> void:
	if not editor_mode():
		return
	Counters.water.set_should_be_visible(h.total_water)
	Counters.boat.set_should_be_visible(h.total_boats)
	var aqs := {}
	for aq in h.expected_aquariums:
		aqs[aq] = true
	AquariumHints.set_should_be_visible(aqs)
	GridNode.set_counters_visibility(h.row, h.col)
	var g := GridNode.grid_logic
	for i in g.rows():
		for j in g.cols():
			if g.get_cell(i, j).hints() == null:
				continue
			var flags: int = h.cells.get(Vector2i(i, j), h.default_cell_flag)
			var hint: Hint = GridNode.get_cell(i, j).CellHints.get_node("Hint")
			hint.set_visibility(bool(flags & HintBar.WATER_COUNT_VISIBLE), bool(flags & HintBar.WATER_TYPE_VISIBLE))
		

func _hint_visibility() -> HintVisibility:
	var h := HintVisibility.new()
	h.total_water = Counters.water.should_be_visible()
	h.total_boats = Counters.boat.should_be_visible()
	h.expected_aquariums = AquariumHints.visible_sizes()
	h.row = GridNode.row_hints_should_be_visible()
	h.col = GridNode.col_hints_should_be_visible()
	var g := GridNode.grid_logic
	for i in g.rows():
		for j in g.cols():
			if g.get_cell(i, j).hints() == null:
				continue
			var hint: Hint = GridNode.get_cell(i, j).CellHints.get_node("Hint")
			var flags := 0
			if hint.should_be_visible():
				flags |= HintBar.WATER_COUNT_VISIBLE
			if hint.should_have_type():
				flags |= HintBar.WATER_TYPE_VISIBLE
			h.cells[Vector2i(i, j)] = flags
	return h


func _update_visibilities(new_grid: GridModel) -> void:
	_hint_visibility().apply_to_grid(new_grid)


func _get_solution_grid(mode := GridModel.LoadMode.SolutionNoClear) -> GridModel:
	assert(editor_mode())
	var new_grid := GridImpl.import_data(GridNode.grid_logic.export_data(), mode)
	_update_visibilities(new_grid)
	new_grid.clear_content()
	return new_grid


func _on_playtest_button_pressed() -> void:
	var new_level = Global.create_level(_get_solution_grid(), "", full_name, description, ["playtest"])
	TransitionManager.push_scene(new_level)


func _on_back_button_pressed() -> void:
	maybe_save()
	TransitionManager.pop_scene()


func _on_settings_screen_pause_toggled(paused: bool) -> void:
	if paused:
		CursorManager.reset_cursor()
	else:
		_set_brush_cursor()
		GridNode.refresh_gamepad_preview()
	process_game = not paused
	$SteamPlaytimeTracker.set_tracking(not paused)


func _on_autosaver_timeout():
	maybe_save()


func _on_grid_view_updated_size():
	scale_grid()


func _on_dev_buttons_full_solve():
	if editor_mode():
		var g2 := _get_solution_grid(GridModel.LoadMode.Testing)
		%DevButtons.start_solve(g2)
	else:
		var r: SolverModel.SolveResult = GridNode.full_solve(%DevButtons.selected_strategies(), true, false)
		%DevButtons.set_solve_type(r)


func _on_dev_buttons_use_strategies(once: bool):
	GridNode.apply_strategies(%DevButtons.selected_strategies(), true, false, once)


func _on_dev_buttons_generate() -> void:
	if not editor_mode():
		return
	if %DevButtons.should_reset_visible_aquariums():
		AquariumHints.set_should_be_visible({})
	var new_grid: GridModel = await %DevButtons.gen_level(GridNode.grid_logic, _hint_visibility())
	if new_grid != null:
		assert(new_grid.editor_mode())
		var vis := HintVisibility.from_grid(new_grid)
		grid = new_grid
		GridNode.grid_logic = grid
		grid.set_auto_update_hints(true)
		GridNode.update(true, true)
		_apply_visibility(vis)


func _on_dev_buttons_load_grid(g: GridModel) -> void:
	grid = g
	var visibility := HintVisibility.from_grid(g)
	grid.maybe_update_hints()
	GridNode.grid_logic = g
	GridNode.update()
	_apply_visibility(visibility)
	scale_grid()

func _on_dev_buttons_set_variant(variant: GridModel.RuleVariant, val: bool) -> void:
	if val:
		if not GridNode.grid_logic.rule_variants().has(variant):
			GridNode.grid_logic.rule_variants().append(variant)
	else:
		GridNode.grid_logic.rule_variants().erase(variant)
	print("Changed variants to: ", GridNode.grid_logic.rule_variants().map(func(x): return GridModel.RuleVariant.find_key(x)))
	print("Solvable: %s" % [E.HintStatus.find_key(GridNode.grid_logic.all_hints_status())])


func _on_button_mouse_entered() -> void:
	AudioManager.play_sfx("button_hover")


func _on_center_container_mouse_entered() -> void:
	GridNode.remove_all_highlights()
	GridNode.remove_all_preview()


static func _hint(w_co: float, w_ty: float, b_co: float, b_ty: float, col: bool) -> int:
	var val := 0
	if randf() < w_co:
		val |= HintBar.WATER_COUNT_VISIBLE
	if randf() < w_ty:
		val |= HintBar.WATER_TYPE_VISIBLE
	if randf() < b_co:
		val |= HintBar.BOAT_COUNT_VISIBLE
	if (not col or (val & HintBar.BOAT_COUNT_VISIBLE) == 0) and randf() < b_ty:
		val |= HintBar.BOAT_TYPE_VISIBLE
	return val

static func random_visibility(on_grid: GridModel, boats: bool) -> HintVisibility:
	var visibility := HintVisibility.default(on_grid.rows(), on_grid.cols())
	visibility.total_boats = randf() < .5
	visibility.total_water = randf() < .5
	var w_co := sqrt(randf())
	var w_ty := randf()
	var b_co := sqrt(randf())
	var b_ty := randf()
	if not boats:
		b_co = 0
		b_ty = 0
	for i in on_grid.rows():
		visibility.row[i] = Level._hint(w_co, w_ty, b_co, b_ty, false)
	for j in on_grid.cols():
		visibility.col[j] = Level._hint(w_co, w_ty, b_co, b_ty, true)
	# Aquarium randomization is done elsewhere
	return visibility


func _on_dev_buttons_save():
	var g := GridNode.grid_logic
	if editor_mode():
		g.set_auto_update_hints(false)
		_hint_visibility().apply_to_grid(g)
	elif not g.are_hints_satisfied():
		push_warning("Saving, but the current water is not the solution")
	FileManager._save_json_data("res://", "%s.json" % level_name, LevelData.new(full_name, description, g.export_data(), "").get_data())
	if editor_mode():
		g.set_auto_update_hints(true)

func _show_level_completed_ad() -> bool:
	if Global.is_mobile and not AdManager.disabled:
		if level_number == -1 or level_number > 3 or section_number > 1:
			if ["Android", "iOS"].has(OS.get_name()):
				return Time.get_ticks_msec() - AdManager.last_big_ad > 60000
	return false

func _on_continue_button_pressed() -> void:
	if not won_before:
		had_first_win.emit()
		# First time winning all levels
		if is_campaign_level() and CampaignLevelLister.all_campaign_levels_completed():
			TransitionManager.change_scene(Global.load_mobile_compat("res://game/credits/AllLevelsCompleted").instantiate())
			return

	if _show_level_completed_ad():
		var show_big_ad: ShowBigAd = load("res://game/ads/ShowBigAd.tscn").instantiate()
		show_big_ad.marathon_dif = difficulty
		show_big_ad.marathon_left = marathon_left
		show_big_ad.marathon_total = marathon_total
		show_big_ad.seed_str = seed_str
		show_big_ad.manually_seeded = manually_seeded
		show_big_ad.marathon_time = running_time
		show_big_ad.marathon_mistakes = int(Counters.mistake.count)
		show_big_ad.jump_to_next_weekly = is_weekly() and recurring_marathon_left > 0
		TransitionManager.change_scene(show_big_ad)
	elif is_weekly() and recurring_marathon_left > 0:
		var main_menu: Node = TransitionManager.stack.back()
		await main_menu.get_node("%WeeklyButton").gen_and_play(false)
	elif marathon_left == -1:
		TransitionManager.pop_scene()
	else:
		var random_hub: RandomHub = TransitionManager.stack.back()
		await random_hub.continue_marathon(difficulty, marathon_left, marathon_total, seed_str, manually_seeded, true, running_time, int(Counters.mistake.count))


func _on_description_edit_text_changed() -> void:
	if not editor_mode():
		return
	description = $Description/Edit.text


func _on_edit_text_changed(new_text: String) -> void:
	if not editor_mode():
		return
	if new_text.length() <= 0:
		full_name = "AAA"
		return
	full_name = new_text

func _on_dev_mode_toggled(status):
	if not Global.is_mobile:
		%DevContainer.visible = status
		%UniquenessCheck.visible = not status and editor_mode()
		if has_node("LeaderboardDisplay"):
			$LeaderboardDisplay.visible = not status


func _on_dev_buttons_copy_to_editor():
	%DevButtons.do_copy_to_editor(GridNode.grid_logic, _hint_visibility())


func _on_tutorial_button_pressed():
	%PaintManager.visible = false
	CursorManager.reset_cursor()
	AudioManager.play_sfx("button_pressed")
	process_game = false
	%TutorialDisplay.enable()
	%SettingsScreen.hide_button()


static func solve_result_to_uniqueness(r: SolverModel.SolveResult) -> String:
	match r:
		SolverModel.SolveResult.SolvedUniqueNoGuess, SolverModel.SolveResult.SolvedUnique:
			return "YES"
		SolverModel.SolveResult.SolvedMultiple:
			return "NO"
		_:
			if r != SolverModel.SolveResult.GaveUp:
				push_error("It shouldn't be unsolvable")
			return "UNIQUE_TOO_HARD"


func check_uniqueness() -> void:
	%CheckUniqueness.disabled = true
	%CancelUniqCheck.disabled = false
	%CancelUniqCheck.button_pressed = false
	%UniqResult.visible = false
	%UniqResult.tooltip_text = ""
	%UniqOngoing.visible = true
	var copied_grid := _get_solution_grid(GridModel.LoadMode.Testing)
	# Need to store in a variable because threads
	var cancel_but: Button = %CancelUniqCheck
	var solver := SolverModel.new()
	var strategies := SolverModel.STRATEGY_LIST.keys()
	var cancel_func := func(): return cancel_but.button_pressed
	var callable := func(): return solver.full_solve(copied_grid, strategies, cancel_func)
	var err := solve_thread.start(callable)
	var r := SolverModel.SolveResult.GaveUp
	if err:
		push_error("Couldn't initialize thread: %s" % err)
	else:
		r = await Global.wait_for_thread(solve_thread)
	%UniqResult.text = Level.solve_result_to_uniqueness(r)

	%UniqOngoing.visible = false
	%UniqResult.visible = true
	%CancelUniqCheck.disabled = true
	%CheckUniqueness.disabled = false


func update_aquarium_button_icon():
	var aquarium_button = AQUARIUM_BUTTON_ICONS.dark if Profile.get_option("dark_mode") else AQUARIUM_BUTTON_ICONS.normal
	if %AquariumButton.button_pressed:
		%AquariumButton.icon = aquarium_button.pressed
	else:
		%AquariumButton.icon = aquarium_button.normal


func _on_check_uniqueness_pressed() -> void:
	AudioManager.play_sfx("button_pressed")
	if solve_thread == null:
		solve_thread = Thread.new()
	if solve_thread.is_started():
		return
	await check_uniqueness()


func _on_share_button_pressed() -> void:
	AudioManager.play_sfx("button_pressed")
	share.emit(int(Counters.mistake.count), int(running_time))

	if OS.get_name() != "Android" or not Engine.has_singleton("GodotAndroidShare"):
		%ShareButton.text = "COPIED_TO_CLIPBOARD"


func _on_tutorial_display_tutorial_closed():
	%PaintManager.visible = true
	process_game = true
	%SettingsScreen.show_button()
	_set_brush_cursor()


func _on_show_timer_changed(status: bool) -> void:
	TimerContainer.visible = status and not editor_mode()


func _on_allow_mistakes_changed(on: bool) -> void:
	Counters.mistake.visible = not on and not editor_mode()
	if not Global.is_mobile:
		%MistakesAreCounted.visible = on and not editor_mode() and has_node("LeaderboardDisplay")

func add_leaderboard_display(ld: LeaderboardDisplay) -> void:
	add_child(ld)
	_on_allow_mistakes_changed(Profile.get_option("allow_mistakes"))


func _on_progress_on_unkown_changed(_status: bool) -> void:
	GridNode.update_hints()


func _on_aquarium_buttons_toggled(toggled_on):
	if toggled_on:
		if %AquariumButton.has_node("FingerAnim"):
			var player: AnimationPlayer = %AquariumButton/FingerAnim/AnimationPlayer
			if player.assigned_animation != "disappear":
				player.play(&"disappear")
		%AquariumAnim.play("enable")
	else:
		%AquariumAnim.play("disable")
	update_aquarium_button_icon()


func _on_dark_mode_changed(is_dark: bool) -> void:
	var themes = THEMES.dark if is_dark else THEMES.normal
	theme = Global.get_theme(is_dark)
	if not Global.is_mobile:
		%TutorialPanelContainer.add_theme_stylebox_override("panel", themes.tutorial_panel)
		$UniquenessCheck.theme = Global.get_font_theme(is_dark)
		_apply_gamepad_hints_bar_colors(is_dark)
	else:
		if has_node("%FingerAnim"):
			%FingerAnim.modulate = Global.get_color(is_dark).dark
		update_aquarium_button_icon()



func _on_cancel_uniq_check_pressed():
	AudioManager.play_sfx("button_back")


func _on_share_button_mouse_entered():
	if not %ShareButton.disabled:
		AudioManager.play_sfx("button_hover")


func _on_cancel_uniq_check_mouse_entered():
	if not %CancelUniqCheck.disabled:
		AudioManager.play_sfx("button_hover")


func _on_play_again_button_pressed() -> void:
	if marathon_left == -1 and not is_weekly():
		if difficulty != -1:
			Global.play_new_dif_again = difficulty
		else:
			Global.play_new_dif_again = 1
	if _show_level_completed_ad():
		TransitionManager.change_scene(preload("res://game/ads/ShowBigAd.tscn").instantiate())
	elif marathon_left == -1 and not is_weekly():
		var last_scene = TransitionManager.stack.back()
		if last_scene is RandomHub:
			last_scene._play_new_level_again()
		else:
			last_scene.get_node("%ExtraLevelHub")._play_new_endless()
	else:
		TransitionManager.pop_scene()

func set_author(author: String) -> void:
	if author.is_empty() or not has_node("%AuthorLabel"):
		return
	%AuthorLabel.text = tr("BY_AUTHOR") % [author]
	%AuthorLabel.show()


func _on_last_saved_gui_input(event: InputEvent) -> void:
	if event.is_pressed() and event is InputEventMouseButton:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			maybe_save()
			accept_event()


func _on_dev_buttons_rotate_clock() -> void:
	assert(editor_mode())
	GridNode.grid_logic.set_auto_update_hints(false)
	GridNode.grid_logic.rotate_clockwise()
	GridNode.grid_logic.set_auto_update_hints(true)
	GridNode.update(true, true)
	scale_grid()


func _on_dev_buttons_mirror_horizontal():
	assert(editor_mode())
	GridNode.grid_logic.set_auto_update_hints(false)
	GridNode.grid_logic.mirror_horizontal()
	GridNode.grid_logic.set_auto_update_hints(true)
	GridNode.update(true, true)
	GridNode.setup_cell_corners()


func _on_dev_buttons_mirror_vertical():
	assert(editor_mode())
	GridNode.grid_logic.set_auto_update_hints(false)
	GridNode.grid_logic.mirror_vertical()
	GridNode.grid_logic.set_auto_update_hints(true)
	GridNode.update(true, true)
	GridNode.setup_cell_corners()


func _on_brush_picker_marker_button_toggled(on):
	if on:
		GridNode.disable()
	else:
		GridNode.enable()
	if ControllerManager.using_gamepad:
		ControllerManager.call_deferred(&"reset_focus_memory")
	%PaintManager.active = on
	_set_brush_cursor()
	%PaintManager.apply_cooldown()
	_update_gamepad_hints_bar()
	if not on and ControllerManager.using_gamepad and not GridNode.disabled:
		ControllerManager.refresh_focus_scope()
		GridNode.grab_focus()


func _on_brush_picker_clear_markers():
	%PaintManager.clear()
	%PaintManager.apply_cooldown()


func _on_brush_picker_toggle_marker_visibility(off : bool):
	%PaintManager.set_visibility(not off)
	%PaintManager.apply_cooldown()


func _on_brush_picker_toggle_marker_eraser(on : bool):
	%PaintManager.set_eraser_mode(on)
	%PaintManager.apply_cooldown()
	if on:
		CursorManager.set_cursor(CursorManager.CursorMode.Eraser)
	else:
		CursorManager.set_cursor(CursorManager.CursorMode.Brush)


func _on_brush_picker_change_marker_color(color):
	%PaintManager.set_default_color(color)
	%PaintManager.apply_cooldown()


func _on_brush_picker_change_marker_width(width):
	%PaintManager.set_default_width(width)
	%PaintManager.apply_cooldown()


func _on_settings_screen_quitting():
	%PaintManager.visible = false
