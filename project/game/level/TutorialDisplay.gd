extends MarginContainer

const FADE_SPEED = 4.0
const THEMES = {
	"normal": {
		"panel": preload("res://assets/ui/TutorialPanel.tres"),
	},
	"dark": {
		"panel": preload("res://assets/ui/TutorialPanelDark.tres"),
	},
}

signal tutorial_closed

@onready var TutContainer = %TutorialCenterContainer

var active = false
var tutorials = []
var idx = 0
var _dpad_left: GamepadGlyph = null
var _dpad_right: GamepadGlyph = null

func _ready():
	add_to_group(ControllerManager.MODAL_GROUP)
	if not Global.is_mobile and has_node("VBox/HBoxContainer"):
		var hbox := $VBox/HBoxContainer as HBoxContainer
		_dpad_left = GamepadGlyph.new()
		_dpad_left.glyph = "dpad_left"
		_dpad_left.custom_minimum_size = Vector2(110.0, 110.0)
		_dpad_left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hbox.add_child(_dpad_left)
		hbox.move_child(_dpad_left, %Back.get_index() + 1)

		_dpad_right = GamepadGlyph.new()
		_dpad_right.glyph = "dpad_right"
		_dpad_right.custom_minimum_size = Vector2(110.0, 110.0)
		_dpad_right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hbox.add_child(_dpad_right)
		hbox.move_child(_dpad_right, %Forward.get_index())
		ControllerManager.device_changed.connect(_on_device_changed)
	Profile.dark_mode_toggled.connect(_on_dark_mode_changed)
	_on_dark_mode_changed(Profile.get_option("dark_mode"))
	modulate.a = 0.0
	hide()
	setup()


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_on_device_changed):
		ControllerManager.device_changed.disconnect(_on_device_changed)


func _on_device_changed(_using_gamepad: bool) -> void:
	_sync_nav_controls()


func _sync_nav_controls() -> void:
	var has_multi: bool = tutorials.size() > 1
	var pad := ControllerManager.using_gamepad
	%Back.visible = has_multi and not pad
	%Forward.visible = has_multi and not pad
	if _dpad_left != null:
		_dpad_left.active = has_multi
	if _dpad_right != null:
		_dpad_right.active = has_multi


func gamepad_next_focus(from: Control, side: int, _is_repeat: bool) -> Control:
	if tutorials.size() > 1:
		if side == SIDE_LEFT:
			_on_back_pressed()
			AudioManager.play_sfx("button_hover")
			return from
		if side == SIDE_RIGHT:
			_on_forward_pressed()
			AudioManager.play_sfx("button_hover")
			return from
	return from


func _process(dt):
	Global.alpha_fade_node(dt, self, active, FADE_SPEED, true)


func _input(event: InputEvent) -> void:
	if not active:
		return
	if event.is_action_pressed(&"return"):
		_on_close_button_pressed()
		get_viewport().set_input_as_handled()
	elif tutorials.size() > 1 and event is InputEventJoypadButton and event.pressed:
		var btn := (event as InputEventJoypadButton).button_index
		if btn == JOY_BUTTON_LEFT_SHOULDER:
			_on_back_pressed()
			get_viewport().set_input_as_handled()
		elif btn == JOY_BUTTON_RIGHT_SHOULDER:
			_on_forward_pressed()
			get_viewport().set_input_as_handled()


func setup():
	tutorials = []
	for section_number in range(1, 50):
		if not CampaignLevelLister.has_section(section_number) or (section_number > 1 and not CampaignLevelLister.section_complete(section_number - 1)):
			break
		for level_number in range(1, CampaignLevelLister.get_max_unlocked_level(section_number) + 1, 1):
			var data := FileManager.load_campaign_level_data(section_number, level_number)
			if not data.tutorial.is_empty() and Global.has_tutorial(data.tutorial):
					tutorials.append(data.tutorial)
	for section_number in range(1, ExtraLevelLister.count_all_game_sections(false) + 1):
		# A paid pack's rules must not be listed to someone who doesn't own it
		if ExtraLevelLister.section_disabled(section_number):
			continue
		for level_number in range(1, ExtraLevelLister.get_max_unlocked_level(section_number) + 1):
			var data = ExtraLevelLister.get_level_data(section_number, level_number)
			if not data.tutorial.is_empty() and Global.has_tutorial(data.tutorial):
				tutorials.append(data.tutorial)
				
	idx = tutorials.size() - 1
	update_tutorial()
	_sync_nav_controls()

func show_level_tutorial(section: int, level: int, is_extra := false) -> void:
	var tutorial: String = ExtraLevelLister.get_level_tutorial(section, level) if is_extra else FileManager.load_campaign_level_data(section, level).tutorial
	if not tutorial.is_empty() and Global.has_tutorial(tutorial):
		var at := tutorials.find(tutorial)
		if at == -1:
			# A trial level of a pack that isn't owned: its own rule stays
			# reachable from inside it, it just isn't listed with the rest
			tutorials.append(tutorial)
			at = tutorials.size() - 1
			_sync_nav_controls()
		idx = at
		update_tutorial()

func enable():
	if tutorials.is_empty():
		return
	active = true
	_sync_nav_controls()


func disable():
	active = false


func is_active() -> bool:
	return active


func update_tutorial():
	if not tutorials.is_empty():
		for child in TutContainer.get_children():
			TutContainer.remove_child(child)
		var tut = Global.get_tutorial(tutorials[idx])
		if tut:
			%Title.text = tut.tutorial_name
			TutContainer.add_child(tut)


func _on_back_pressed():
	idx = posmod(idx - 1, tutorials.size())
	update_tutorial()

func _on_forward_pressed():
	idx = (idx + 1)%tutorials.size()
	update_tutorial()


func _on_close_button_pressed():
	disable()
	tutorial_closed.emit()


func _on_dark_mode_changed(is_dark : bool):
	var themes = THEMES.dark if is_dark else THEMES.normal
	theme = Global.get_theme(is_dark)
	%PanelContainer.add_theme_stylebox_override("panel", themes.panel)
