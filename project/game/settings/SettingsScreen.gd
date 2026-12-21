class_name SettingsScreen
extends CanvasLayer

signal pause_toggled(active : bool)
signal quitting

@export var is_main_menu := false

@onready var AnimPlayer = $AnimationPlayer
@onready var SoundSettings = {
	"master": %MasterSoundContainer/HSlider,
	"bgm": %BGMSoundContainer/HSlider,
	"sfx": %SFXSoundContainer/HSlider,
}
@onready var Fullscreen = %FullscreenContainer/CheckBox
@onready var BG = $BG
@onready var PauseButton: TextureButton = $PauseButton
@onready var TitleContainer = %TitleContainer
@onready var LevelTitle = %LevelTitle
@onready var LevelID = %LevelID

## The gamepad half of the control list. In code, not in the scene, so the two
## columns cannot drift out of step.
const GAMEPAD_CONTROLS := [
	{"glyphs": ["lstick"], "what": "PAD_GRID_MOVE"},
	{"glyphs": ["dpad"], "what": "PAD_TOOLBAR_NAV"},
	{"glyphs": ["a"], "what": "PLACE_BRUSH"},
	{"glyphs": ["b"], "what": "PLACE_NOWATER"},
	{"glyphs": ["x"], "what": "PLACE_BOAT"},
	{"glyphs": ["y"], "what": "PLACE_NOBOAT"},
	{"glyphs": ["lb", "rb"], "what": "PAD_UNDO_REDO"},
	{"glyphs": ["r3"], "what": "SHOW_PREVIEW"},
	{"glyphs": ["l3"], "what": "PAD_TOOLBAR"},
	{"glyphs": ["start"], "what": "SETTINGS_CONTROL"},
	{"glyphs": ["back"], "what": "TOGGLE_MARKER_MODE"},
	{"glyphs": ["lstick"], "what": "PAD_PENCIL_TIP"},
	{"glyphs": ["a"], "what": "PAD_WALL"},
]

## Both columns give a glyph row this height, so the two stay side by side.
const GLYPH_ROW_HEIGHT := 110.0

const CONTROL_COLUMNS := "Settings/CenterContainer/VBoxContainer/TabContainer/CONTROLS/VBox/Controls/ScrollContainer/HBoxContainer"
const CONTROLS_SCROLL_PATH := "Settings/CenterContainer/VBoxContainer/TabContainer/CONTROLS/VBox/Controls/ScrollContainer"
const TAB_CONTAINER_PATH := "Settings/CenterContainer/VBoxContainer/TabContainer"

var active := false
var is_disabled := false
var _tab_prev: GamepadGlyph = null
var _tab_next: GamepadGlyph = null
var _keyboard_control_nodes: Array[Control] = []
var _gamepad_control_nodes: Array[Control] = []
var _invert_pad_box: HBoxContainer = null
var _invert_glyph_a: GamepadGlyph = null
var _invert_glyph_b: GamepadGlyph = null

func _ready():
	$Settings.add_to_group(ControllerManager.MODAL_GROUP)
	if not Global.is_mobile:
		GamepadGlyph.pin_below(PauseButton, "start", 240.0)
	_add_gamepad_controls()
	_setup_invert_controller_display()
	_sync_controls_mode()
	if not Global.is_mobile and has_node(TAB_CONTAINER_PATH):
		var tabs := get_node(TAB_CONTAINER_PATH) as TabContainer
		var settings_ctrl := $Settings as Control
		_tab_prev = GamepadGlyph.new()
		_tab_prev.glyph = "lb"
		_tab_prev.size = Vector2(96.0, 96.0)
		settings_ctrl.add_child(_tab_prev)
		_tab_next = GamepadGlyph.new()
		_tab_next.glyph = "rb"
		_tab_next.size = Vector2(96.0, 96.0)
		settings_ctrl.add_child(_tab_next)
		tabs.resized.connect(call_deferred.bind(&"_position_tab_glyphs"))
		tabs.tab_changed.connect(func(_t): call_deferred(&"_position_tab_glyphs"))
		tabs.visibility_changed.connect(call_deferred.bind(&"_position_tab_glyphs"))
		ControllerManager.device_changed.connect(_on_device_changed_tab_glyphs)
		ControllerManager.glyphs_changed.connect(_on_device_changed_tab_glyphs)
	if not Global.is_mobile and has_node(CONTROLS_SCROLL_PATH):
		get_node(CONTROLS_SCROLL_PATH).add_to_group(ControllerManager.FOCUSABLE_GROUP)
	Profile.dark_mode_toggled.connect(_on_dark_mode_changed)
	Profile.show_grid_preview_changed.connect(_on_show_grid_preview_changed)
	_on_dark_mode_changed(Profile.get_option("dark_mode"))
	TitleContainer.hide()
	BG.hide()
	if Global.is_mobile:
		Profile.daily_notification_changed.connect(_on_daily_notif_changed)
		update_remove_ads_button()
		AdManager.ads_disabled.connect(update_remove_ads_button)
		if not is_main_menu:
			%BottomButtonGrid.columns = 2
			%ProfileButton.hide()
			%CreditsButton.hide()
		else:
			%BottomButtonGrid.columns = 2
			%ProfileButton.show()
			%CreditsButton.show()


func _exit_tree() -> void:
	if Profile.show_grid_preview_changed.is_connected(_on_show_grid_preview_changed):
		Profile.show_grid_preview_changed.disconnect(_on_show_grid_preview_changed)
	if ControllerManager.device_changed.is_connected(_on_device_changed_tab_glyphs):
		ControllerManager.device_changed.disconnect(_on_device_changed_tab_glyphs)
	if ControllerManager.glyphs_changed.is_connected(_on_device_changed_tab_glyphs):
		ControllerManager.glyphs_changed.disconnect(_on_device_changed_tab_glyphs)


func _on_device_changed_tab_glyphs(_unused: Variant = null) -> void:
	_sync_controls_mode()
	call_deferred(&"_position_tab_glyphs")


func _position_tab_glyphs() -> void:
	if _tab_prev == null or _tab_next == null or not has_node(TAB_CONTAINER_PATH):
		return
	var tabs := get_node(TAB_CONTAINER_PATH) as TabContainer
	var bar := tabs.get_tab_bar()
	if bar == null or bar.tab_count <= 0:
		return
	var settings_ctrl := $Settings as Control
	var to_local := settings_ctrl.get_global_transform_with_canvas().affine_inverse() * bar.get_global_transform_with_canvas()
	var first_rect := to_local * bar.get_tab_rect(0)
	var last_rect := to_local * bar.get_tab_rect(bar.tab_count - 1)
	_tab_prev.position = Vector2(first_rect.position.x - _tab_prev.size.x - 20.0, first_rect.get_center().y - _tab_prev.size.y * 0.5)
	_tab_next.position = Vector2(last_rect.end.x + 20.0, last_rect.get_center().y - _tab_next.size.y * 0.5)


func _collect_ordered_focusables(node: Node, out: Array[Control]) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is Control:
		var c := node as Control
		if not c.visible:
			return
		if c is BaseButton:
			if not (c as BaseButton).disabled:
				out.append(c)
			return
		if c is Slider or c is LineEdit or c is TextEdit or c.is_in_group(ControllerManager.FOCUSABLE_GROUP):
			out.append(c)
			return
	for child in node.get_children():
		_collect_ordered_focusables(child, out)


func gamepad_next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	if not active or Global.is_mobile or not has_node(TAB_CONTAINER_PATH):
		return null
	var tabs := get_node(TAB_CONTAINER_PATH) as TabContainer
	var items: Array[Control] = []
	var bar := tabs.get_tab_bar()
	if bar != null and is_instance_valid(bar) and bar.visible:
		items.append(bar)
	var page := tabs.get_current_tab_control()
	if page != null:
		_collect_ordered_focusables(page, items)
	for btn in [%BackButton, %QuitButton]:
		if btn is BaseButton and btn.is_visible_in_tree() and not (btn as BaseButton).disabled:
			items.append(btn as Control)
	var idx := items.find(from)
	if idx == -1:
		return null
	match side:
		SIDE_BOTTOM:
			if idx + 1 < items.size():
				return items[idx + 1]
			return from if is_repeat else items[0]
		SIDE_TOP:
			if idx > 0:
				return items[idx - 1]
			return from if is_repeat else items[items.size() - 1]
		SIDE_LEFT, SIDE_RIGHT:
			return from
	return null


## Mobile lays the same list out as one grid, so it is left alone.
func _input(event: InputEvent) -> void:
	if not active or Global.is_mobile:
		return
	if event is InputEventJoypadButton and event.pressed:
		var btn := (event as InputEventJoypadButton).button_index
		if (btn == JOY_BUTTON_LEFT_SHOULDER or btn == JOY_BUTTON_RIGHT_SHOULDER) and has_node(TAB_CONTAINER_PATH):
			var tabs := get_node(TAB_CONTAINER_PATH) as TabContainer
			var count := tabs.get_tab_count()
			if count > 0:
				var delta := -1 if btn == JOY_BUTTON_LEFT_SHOULDER else 1
				tabs.current_tab = posmod(tabs.current_tab + delta, count)
				ControllerManager.call_deferred(&"refresh_focus_scope")
			get_viewport().set_input_as_handled()


func _add_gamepad_controls() -> void:
	if Global.is_mobile or not has_node(CONTROL_COLUMNS):
		return
	var columns := get_node(CONTROL_COLUMNS)
	if columns.get_child_count() < 2:
		return
	var keys: Node = columns.get_child(0)
	var what: Node = columns.get_child(1)
	for child in keys.get_children():
		if child is Control:
			_keyboard_control_nodes.append(child as Control)
	for child in what.get_children():
		if child is Control:
			_keyboard_control_nodes.append(child as Control)
	for row in GAMEPAD_CONTROLS:
		var cell: Control = _new_key_label(row.get("text", ""))
		var height := 0.0
		if row.has("glyphs"):
			cell = _new_glyph_cell(row.glyphs)
			height = GLYPH_ROW_HEIGHT
		var what_label := _add_control_row(keys, what, cell, row.what, height)
		_gamepad_control_nodes.append(cell)
		_gamepad_control_nodes.append(what_label)


func _setup_invert_controller_display() -> void:
	if Global.is_mobile or not has_node("%InvertMouseContainer"):
		return
	var container := %InvertMouseContainer
	var orig_label := container.get_node_or_null("Label") as Label
	_invert_pad_box = HBoxContainer.new()
	_invert_pad_box.add_theme_constant_override("separation", 16)
	_invert_pad_box.alignment = BoxContainer.ALIGNMENT_CENTER
	var prefix := Label.new()
	prefix.text = "INVERT_CONTROLLER"
	prefix.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if orig_label != null:
		prefix.add_theme_font_size_override(&"font_size", orig_label.get_theme_font_size(&"font_size"))
	_invert_pad_box.add_child(prefix)
	_invert_glyph_a = GamepadGlyph.new()
	_invert_glyph_a.glyph = "a"
	_invert_glyph_a.always_shown = true
	_invert_glyph_a.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_invert_pad_box.add_child(_invert_glyph_a)
	var slash := Label.new()
	slash.text = "/"
	slash.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if orig_label != null:
		slash.add_theme_font_size_override(&"font_size", orig_label.get_theme_font_size(&"font_size"))
	_invert_pad_box.add_child(slash)
	_invert_glyph_b = GamepadGlyph.new()
	_invert_glyph_b.glyph = "b"
	_invert_glyph_b.always_shown = true
	_invert_glyph_b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_invert_pad_box.add_child(_invert_glyph_b)
	_invert_pad_box.hide()
	container.add_child(_invert_pad_box)


func _sync_controls_mode() -> void:
	if Global.is_mobile:
		return
	var is_pad := ControllerManager.using_gamepad
	for n in _keyboard_control_nodes:
		if is_instance_valid(n):
			n.visible = not is_pad
	for n in _gamepad_control_nodes:
		if is_instance_valid(n):
			n.visible = is_pad
	if has_node(CONTROLS_SCROLL_PATH):
		(get_node(CONTROLS_SCROLL_PATH) as ScrollContainer).scroll_vertical = 0
	if has_node("%InvertMouseContainer"):
		var lbl := %InvertMouseContainer.get_node_or_null("Label") as Label
		if lbl != null:
			if not is_pad:
				lbl.text = "INVERT_MOUSE"
				lbl.show()
				if _invert_pad_box != null:
					_invert_pad_box.hide()
			else:
				var has_glyphs := ControllerManager.get_glyph_texture("a") != null and ControllerManager.get_glyph_texture("b") != null
				if has_glyphs and _invert_pad_box != null:
					lbl.hide()
					_invert_glyph_a.custom_minimum_size = GamepadGlyph.natural_size("a", 96.0)
					_invert_glyph_b.custom_minimum_size = GamepadGlyph.natural_size("b", 96.0)
					_invert_pad_box.show()
				else:
					if _invert_pad_box != null:
						_invert_pad_box.hide()
					var pair := ControllerManager.get_primary_secondary_labels()
					var fmt := tr("INVERT_CONTROLLER_TEXT")
					if fmt == "INVERT_CONTROLLER_TEXT":
						fmt = "Invert %s/%s"
					lbl.text = fmt % [pair[0], pair[1]]
					lbl.show()


func _new_key_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return label


func _new_glyph_cell(which: Array) -> Control:
	var box := HBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 12)
	for button in which:
		var glyph := GamepadGlyph.new()
		glyph.glyph = button
		glyph.always_shown = true
		glyph.custom_minimum_size = GamepadGlyph.natural_size(button, GLYPH_ROW_HEIGHT)
		box.add_child(glyph)
	return box


func _add_control_row(keys: Node, what: Node, cell: Control, what_text: String,
		height: float) -> Label:
	cell.custom_minimum_size.y = maxf(cell.custom_minimum_size.y, height)
	keys.add_child(cell)
	var what_label := Label.new()
	what_label.text = what_text
	what_label.custom_minimum_size.y = height
	what_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	what.add_child(what_label)
	return what_label


func update_remove_ads_button() -> void:
	if Global.is_mobile:
		%RemoveAdsButton.visible = not AdManager.disabled
		%RemoveAdsButton.disabled = (AdManager.payment == null)
		%RestorePurchasesButton.visible = OS.get_name() == "iOS"


func disable_button():
	is_disabled = true
	create_tween().tween_property(PauseButton, "modulate:a", 0.5, .5)
	PauseButton.disabled = true


func enable_button():
	is_disabled = false
	create_tween().tween_property(PauseButton, "modulate:a", 1.0, .5)
	PauseButton.disabled = false


func hide_button():
	PauseButton.hide()


func show_button():
	PauseButton.show()


func toggle_pause() -> void:
	if is_disabled:
		return
	active = not active
	if active:
		AudioManager.play_sfx("enable_settings")
		setup_values()
		AnimPlayer.play("enable")
	else:
		AudioManager.play_sfx("disable_settings")
		save_values()
		AnimPlayer.play("disable")
	pause_toggled.emit(active)


func save_values(do_save := true) -> void:
	Profile.set_option("master_volume", SoundSettings.master.get_value()/100.0)
	Profile.set_option("bgm_volume", SoundSettings.bgm.get_value()/100.0)
	Profile.set_option("sfx_volume", SoundSettings.sfx.get_value()/100.0)
	Profile.set_option("fullscreen", Fullscreen.button_pressed)
	if do_save:
		FileManager.save_profile()


func setup_values() -> void:
	SoundSettings.master.set_value(Profile.get_option("master_volume")*100)
	SoundSettings.bgm.set_value(Profile.get_option("bgm_volume")*100)
	SoundSettings.sfx.set_value(Profile.get_option("sfx_volume")*100)
	Fullscreen.button_pressed = Global.is_fullscreen()
	%HighlightLinesContainer/CheckBox.set_pressed_no_signal(Profile.get_option("highlight_grid"))
	%BiggerHintsContainer/CheckBox.set_pressed_no_signal(Profile.get_option("bigger_hints_font"))
	%BlueFilterContainer/HSlider.value = Profile.get_option("blue_filter")
	%HighlightHintsContainer/CheckBox.set_pressed_no_signal(Profile.get_option("highlight_finished_row_col"))
	%HighlightCellHintContainer/CheckBox.set_pressed_no_signal(Profile.get_option("highlight_finished_cell_hint"))
	%ShowPreviewContainer/CheckBox.set_pressed_no_signal(Profile.get_option("show_grid_preview"))
	%LanguageSelectContainer/OptionButton.selected = Profile.get_option("locale")
	%DarkModeContainer/CheckBox.set_pressed_no_signal(Profile.get_option("dark_mode"))
	%DragContainer/CheckBox.set_pressed_no_signal(Profile.get_option("drag_content"))
	%InvertMouseContainer/CheckBox.set_pressed_no_signal(Profile.get_option("invert_mouse"))
	%IncompleteInfoContainer/OptionButton.selected = Profile.get_option("line_info")
	%CellHintsInfoContainer/OptionButton.selected = Profile.get_option("cell_hint_info")
	populate_palette()
	%PaletteContainer/OptionButton.selected = Profile.get_option("palette")
	%VsyncContainer/OptionButton.selected = Profile.get_option("vsync")
	%ShowTimerContainer/CheckBox.set_pressed_no_signal(Profile.get_option("show_timer"))
	%AllowMistakesContainer/CheckBox.set_pressed_no_signal(Profile.get_option("allow_mistakes"))
	%HideUnknownContainer/CheckBox.set_pressed_no_signal(Profile.get_option("hide_unknown"))
	%ProgressOnUnknownContainer/CheckBox.set_pressed_no_signal(Profile.get_option("progress_on_unknown"))
	%ShowBubblesContainer/CheckBox.set_pressed_no_signal(Profile.get_option("show_bubbles"))
	%ThickerWallsContainer/CheckBox.set_pressed_no_signal(Profile.get_option("thicker_walls"))
	%UnlockContainer/CheckBox.set_pressed_no_signal(Profile.get_option("unlock_everything"))
	%SkipAnimsContainer/CheckBox.set_pressed_no_signal(Profile.get_option("skip_animations"))
	if Global.is_mobile:
		var daily_notif = Profile.get_option("daily_notification")
		if daily_notif == Profile.DailyStatus.NotUnlocked:
			%DailyNotifContainer.hide()
		else:
			%DailyNotifContainer.show()
			%DailyNotifContainer/CheckBox.set_pressed_no_signal(daily_notif == Profile.DailyStatus.Enabled)
	if Global.is_demo:
		%UnlockVBox.hide()
		%MiscellaneousLabel.hide()
	_sync_controls_mode()
	call_deferred(&"_position_tab_glyphs")


func set_level_name(level_name: String, section := -1, level := -1) ->  void:
	if level_name != "":
		TitleContainer.show()
		LevelTitle.text = level_name
		if level != -1 and section != -1:
			LevelID.show()
			LevelID.text = "%d - %d" % [section, level]
		else:
			LevelID.hide()
	else:
		TitleContainer.hide()


func populate_palette():
	var option = %PaletteContainer.get_node("OptionButton")
	var idx = 0
	option.clear()
	for palette in PaletteShader.get_palettes():
		option.add_item("PALETTE_"+palette[0], idx)
		idx += 1


func _on_volume_slider_value_changed(value, bus : int):
	AudioManager.set_bus_volume(bus, float(value)/100.0)


func _on_pause_button_pressed():
	toggle_pause()

func checkbox_sound(on: bool) -> void:
	if on:
		AudioManager.play_sfx("checkbox_pressed")
	else:
		AudioManager.play_sfx("checkbox_unpressed")
	

func _on_fullscreen_toggled(button_pressed: bool) -> void:
	if Global.is_fullscreen() != button_pressed:
		Global.toggle_fullscreen()
	checkbox_sound(button_pressed)


func _on_save_n_quit_button_pressed():
	AudioManager.play_sfx("button_back")
	if ConfirmationScreen.start_confirmation(&"EXIT_CONFIRMATION"):
		if await ConfirmationScreen.pressed:
			save_values(false)
			if active:
				toggle_pause()
			quitting.emit()
			Global.exit_game()


func _on_button_mouse_entered():
	AudioManager.play_sfx("button_hover")


func _on_dark_mode_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("dark_mode", on)
	Profile.dark_mode_toggled.emit(on)


func _on_highlight_lines_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("highlight_grid", on)


func _on_show_grid_preview_changed(on: bool) -> void:
	%ShowPreviewContainer/CheckBox.set_pressed_no_signal(on)


func _on_show_preview_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("show_grid_preview", on)
	Profile.show_grid_preview_changed.emit(on)


func _on_drag_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("drag_content", on)


func _on_invert_mouse_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("invert_mouse", on)
	Profile.invert_mouse_changed.emit(on)


func _on_language_item_selected(index: int) -> void:
	checkbox_sound(true)
	Profile.set_option("locale", index)
	Profile.update_translation()


func _on_line_info_item_selected(index: int) -> void:
	checkbox_sound(true)
	Profile.set_option("line_info", index)
	Profile.line_info_changed.emit()

func _on_cell_hint_item_selected(index: int) -> void:
	checkbox_sound(true)
	Profile.set_option("cell_hint_info", index)
	Profile.cell_hint_info_changed.emit()


func _on_back_button_pressed():
	save_values()
	FileManager.save_game()
	toggle_pause()


func _on_vsync_mode_selected(vsync_mode: int) -> void:
	checkbox_sound(true)
	Profile.set_option("vsync", vsync_mode)
	DisplayServer.window_set_vsync_mode(vsync_mode)


func _on_remove_ads_button_pressed() -> void:
	checkbox_sound(true)
	AdManager.buy_ad_removal()


func _on_show_timer_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("show_timer", on)
	Profile.show_timer_changed.emit(on)


func _on_hide_unknown_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("hide_unknown", on)
	Profile.hide_unknown_changed.emit(on)

func _on_allow_mistakes_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("allow_mistakes", on)
	Profile.allow_mistakes_changed.emit(on)


func _on_progress_on_unknown_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("progress_on_unknown", on)
	Profile.progress_on_unkown_changed.emit(on)


func _on_dark_mode_changed(is_dark : bool):
	%Settings.theme = Global.get_settings_theme(is_dark)
	if Global.is_mobile:
		for node in [%RemoveAdsButton, %BackButton, %QuitButton, %CreditsButton, %ProfileButton]:
			node.theme = Global.get_theme(is_dark)
	else:
		for node in [%BackButton, %QuitButton]:
			node.theme = Global.get_theme(is_dark)


func _on_tab_container_tab_changed(_tab):
	AudioManager.play_sfx("tab_changed")


func _on_tab_container_tab_hovered(_tab):
	AudioManager.play_sfx("tab_hover")


func _on_show_bubbles_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("show_bubbles", on)
	Profile.show_bubbles_changed.emit(on)


func _on_highlight_hints_toggled(on : bool) -> void:
	checkbox_sound(on)
	Profile.set_option("highlight_finished_row_col", on)

func _on_highlight_cell_hint_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("highlight_finished_cell_hint", on)


func _on_blue_filter_slider_value_changed(value):
	Profile.set_option("blue_filter", value)
	BlueFilter.set_value(float(value)/100.0)


func _on_bigger_hints_toggled(on : bool) -> void:
	checkbox_sound(on)
	Profile.set_option("bigger_hints_font", on)
	Profile.bigger_hints_changed.emit(on)

func _on_daily_notif_changed(on: bool) -> void:
	%DailyNotifContainer/CheckBox.set_pressed_no_signal(on)

func _on_daily_notif_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("daily_notification", Profile.DailyStatus.Enabled if on else Profile.DailyStatus.Disabled)
	Profile.daily_notification_changed.emit(on)


func _on_unlock_everything_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("unlock_everything", on)
	Profile.unlock_everything_changed.emit(on)


func _on_thicker_walls_box_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("thicker_walls", on)
	Profile.thick_walls_mode_toggled.emit(on)


func _on_skip_anims_toggled(on: bool) -> void:
	checkbox_sound(on)
	Profile.set_option("skip_animations", on)


func _on_palette_item_selected(index):
	checkbox_sound(true)
	Profile.set_option("palette", index, true)
	Profile.palette_changed.emit()


func _on_change_profile_pressed() -> void:
	AudioManager.play_sfx("button_pressed")
	var profile := Global.load_mobile_compat("res://game/profile_menu/ProfileScreen").instantiate()
	TransitionManager.push_scene(profile)


func _on_credits_pressed() -> void:
	AudioManager.play_sfx("button_pressed")
	TransitionManager.push_scene(Global.load_mobile_compat("res://game/credits/CreditsScreen").instantiate())


func _on_restore_purchases_button_pressed() -> void:
	if AdManager.payment != null and OS.get_name() == "iOS":
		(AdManager.payment as IosPayment).restore_purchases()
	%RestorePurchasesButton.text = "PURCHASES_RESTORED"
	%RestorePurchasesButton.disabled = true
