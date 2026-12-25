class_name GamepadHintsBar
extends PanelContainer

## Bottom-left floating control-hint pill shown during gameplay in controller mode.
## Updates automatically on device change, dark mode toggle, and invert-button change.

const GAP := 16.0
const FONT_SIZE := 44
const GLYPH_HEIGHT := 60.0
const DEFAULT_BOTTOM_MARGIN := 36.0
const SEED_BOTTOM_MARGIN := 124.0
const EDITOR_BOTTOM_MARGIN := 200.0

var _level: Control
var _hbox: HBoxContainer


func _init(level: Control) -> void:
	_level = level
	name = "GamepadHintsBar"


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	anchor_left = 0.0
	anchor_right = 0.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 40.0
	offset_bottom = -DEFAULT_BOTTOM_MARGIN
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_theme_stylebox_override(&"panel", GamepadNav.create_floating_panel_style(18, 24.0, 12.0, 3))

	_hbox = HBoxContainer.new()
	_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hbox.add_theme_constant_override(&"separation", 24)
	add_child(_hbox)

	ControllerManager.device_changed.connect(_on_refresh)
	Profile.invert_mouse_changed.connect(_on_refresh)
	Profile.dark_mode_toggled.connect(_apply_colors)
	if is_instance_valid(_level):
		_level.resized.connect(_place)
	_apply_colors(Profile.get_option("dark_mode"))
	refresh()


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_on_refresh):
		ControllerManager.device_changed.disconnect(_on_refresh)
	if Profile.invert_mouse_changed.is_connected(_on_refresh):
		Profile.invert_mouse_changed.disconnect(_on_refresh)
	if Profile.dark_mode_toggled.is_connected(_apply_colors):
		Profile.dark_mode_toggled.disconnect(_apply_colors)
	if is_instance_valid(_level) and _level.resized.is_connected(_place):
		_level.resized.disconnect(_place)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		refresh()


func refresh() -> void:
	if _hbox == null or not is_instance_valid(_level):
		return
	var show_bar: bool = ControllerManager.using_gamepad and not _level.game_won
	visible = show_bar
	if not show_bar:
		return
	for child in _hbox.get_children():
		_hbox.remove_child(child)
		child.queue_free()

	var in_paint: bool = _level.has_node("%PaintManager") and bool(_level.get_node("%PaintManager").active)
	if in_paint:
		_add_entry(["a"], GamepadNav.tr_fallback("PAD_PAINT", "Paint"))
		_add_entry(["b"], GamepadNav.tr_fallback("PAD_ERASER", "Eraser"))
		_add_entry(["x"], GamepadNav.tr_fallback("PAD_VISIBILITY", "Visibility"))
		_add_entry(["y"], GamepadNav.tr_fallback("PAD_CLEAR", "Clear"))
		_add_entry(["lb", "rb"], GamepadNav.tr_fallback("PAD_COLOR", "Color"))
	elif _level.editor_mode() and _level.GridNode.brush_mode == E.BrushMode.Wall:
		_add_entry([ControllerManager.primary_glyph()], GamepadNav.tr_fallback("PAD_WALL_ADD", "Add wall"))
		_add_entry([ControllerManager.secondary_glyph()], GamepadNav.tr_fallback("PAD_WALL_REMOVE", "Remove wall"))
		_add_entry(["lb"], GamepadNav.tr_fallback("PAD_UNDO", "Undo"))
		_add_entry(["rb"], GamepadNav.tr_fallback("PAD_REDO", "Redo"))
	else:
		_add_entry(["lb"], GamepadNav.tr_fallback("PAD_UNDO", "Undo"))
		_add_entry(["rb"], GamepadNav.tr_fallback("PAD_REDO", "Redo"))
		if not _level.editor_mode():
			_add_entry(["r3"], GamepadNav.tr_fallback("PAD_PREVIEW", "Preview"))
	_place()


func _on_refresh(_unused: Variant = null) -> void:
	refresh()


func _apply_colors(is_dark: bool) -> void:
	GamepadNav.apply_floating_panel_colors(self, is_dark, 0.85, 0.82, 0.55, 0.45)


func _add_entry(glyph_names: Array, label_text: String) -> void:
	var item := HBoxContainer.new()
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_theme_constant_override(&"separation", 8)
	for g_name in glyph_names:
		item.add_child(GamepadGlyph.create_inline(str(g_name), GLYPH_HEIGHT, true))
	var lbl := Label.new()
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.text = label_text
	lbl.add_theme_font_override(&"font", GamepadNav.TOAST_FONT)
	lbl.add_theme_font_size_override(&"font_size", FONT_SIZE)
	lbl.add_theme_color_override(&"font_color", GamepadNav.FLOATING_TEXT_COLOR)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	item.add_child(lbl)
	_hbox.add_child(item)


## The bar shares the bottom-left corner with the seed, the level description
## and the tutorial panel. It rises above the description when there is one, but
## a tutorial owns that corner outright, so there the bar stays underneath it.
func _place() -> void:
	var floor_y := _level.global_position.y + _level.size.y
	var bottom := floor_y - DEFAULT_BOTTOM_MARGIN
	if _level.editor_mode():
		bottom = floor_y - EDITOR_BOTTOM_MARGIN
	else:
		var seed_label := _level.get_node_or_null("%Seed") as Control
		if seed_label != null and seed_label.visible and not _level.seed_str.is_empty():
			bottom = floor_y - SEED_BOTTOM_MARGIN
	var description_band := _level.get_node_or_null("Description") as Control
	if description_band != null and description_band.visible and not _level.description.is_empty():
		bottom = minf(bottom, description_band.global_position.y - GAP)
	var tutorial := _level.get_node_or_null("%TutorialContainer") as Control
	var tutorial_panel := _level.get_node_or_null("%TutorialPanelContainer") as Control
	if tutorial != null and tutorial.visible and tutorial_panel != null:
		var bar_height := get_combined_minimum_size().y
		bottom = maxf(bottom, tutorial_panel.get_global_rect().end.y + GAP + bar_height)
	offset_bottom = minf(bottom, floor_y - DEFAULT_BOTTOM_MARGIN) - floor_y
