class_name GamepadFocusBackdrop
extends RefCounted

## Manages temporary hover-as-focus theme overrides and the rounded selection
## backdrop drawn behind focused controls that lack a native focus style.

const BACKDROP_CORNER_RADIUS := 28
const BACKDROP_BORDER_WIDTH := 6
const BACKDROP_BG_DARK := Color(0.18, 0.62, 0.78, 0.36)
const BACKDROP_BORDER_DARK := Color(0.671, 1.0, 0.82, 0.85)
const BACKDROP_BG_LIGHT := Color(0.055, 0.31, 0.50, 0.42)
const BACKDROP_BORDER_LIGHT := Color(0.035, 0.212, 0.349, 0.85)

var _custom_focus_group: StringName
# Control -> Dictionary of borrowed hover-focus overrides.
var _borrowed_styles: Dictionary = {}
var _backdrop: Panel = null
var _backdrop_owner: Control = null


func _init(custom_focus_group: StringName) -> void:
	_custom_focus_group = custom_focus_group


func apply_colors(is_dark: bool) -> void:
	if _backdrop == null or not is_instance_valid(_backdrop):
		return
	var style := _backdrop.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null:
		return
	style.bg_color = BACKDROP_BG_DARK if is_dark else BACKDROP_BG_LIGHT
	style.border_color = BACKDROP_BORDER_DARK if is_dark else BACKDROP_BORDER_LIGHT


func apply_hover_style(c: Control) -> void:
	if _borrowed_styles.has(c):
		return
	var saved := {}
	if c is SpinBox:
		var le := (c as SpinBox).get_line_edit()
		if le != null and le.focus_mode != Control.FOCUS_NONE:
			saved["spinbox_le_focus"] = le.focus_mode
			le.focus_mode = Control.FOCUS_NONE
	elif c is TextureButton:
		var tb := c as TextureButton
		if not tb.toggle_mode and tb.texture_hover != null and tb.texture_focused == null:
			saved["texture_focused"] = null
			tb.texture_focused = tb.texture_hover
	elif c is Button:
		var b := c as Button
		if b.has_theme_stylebox_override(&"hover") and not b.has_theme_stylebox_override(&"focus"):
			saved["style_focus"] = true
			b.add_theme_stylebox_override(&"focus", b.get_theme_stylebox(&"hover"))
		elif b.flat and not b.has_theme_stylebox_override(&"focus"):
			saved["style_focus"] = true
			b.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
		if b.has_theme_color_override(&"icon_hover_color") and not b.has_theme_color_override(&"icon_focus_color"):
			saved["icon_focus_color"] = true
			b.add_theme_color_override(&"icon_focus_color", b.get_theme_color(&"icon_hover_color"))
	if not saved.is_empty():
		_borrowed_styles[c] = saved


func restore_hover_style(c: Variant) -> void:
	if not _borrowed_styles.has(c):
		return
	var saved: Dictionary = _borrowed_styles[c]
	if is_instance_valid(c):
		if saved.has("spinbox_le_focus") and c is SpinBox:
			var le := (c as SpinBox).get_line_edit()
			if le != null:
				le.focus_mode = saved["spinbox_le_focus"]
		if saved.has("texture_focused") and c is TextureButton:
			(c as TextureButton).texture_focused = saved["texture_focused"]
		if saved.has("style_focus") and c is Button:
			(c as Button).remove_theme_stylebox_override(&"focus")
		if saved.has("icon_focus_color") and c is Button:
			(c as Button).remove_theme_color_override(&"icon_focus_color")
	_borrowed_styles.erase(c)


func restore_all_styles() -> void:
	for c in _borrowed_styles.keys():
		restore_hover_style(c)


func prune_unseen(seen: Dictionary) -> void:
	for c in _borrowed_styles.keys():
		if not is_instance_valid(c) or not seen.has(c):
			restore_hover_style(c)


func detach() -> void:
	if _backdrop != null and is_instance_valid(_backdrop):
		_backdrop.hide()
		var p := _backdrop.get_parent()
		if p != null:
			p.remove_child(_backdrop)
	_backdrop_owner = null


func dispose() -> void:
	detach()
	if _backdrop != null and is_instance_valid(_backdrop):
		_backdrop.free()
	_backdrop = null


func sync(focused: Control, using_gamepad: bool) -> void:
	if not using_gamepad or focused == null or not is_instance_valid(focused) \
		or focused.is_in_group(_custom_focus_group) \
		or _has_native_focus_style(focused):
		detach()
		return
	var bd := _ensure_backdrop()
	if _backdrop_owner != focused or bd.get_parent() != focused:
		var prev_parent := bd.get_parent()
		if prev_parent != null:
			prev_parent.remove_child(bd)
		focused.add_child(bd)
		focused.move_child(bd, 0)
		_backdrop_owner = focused
	bd.visible = true
	if focused.clip_contents or focused is LineEdit or focused is TextEdit:
		bd.show_behind_parent = false
		bd.position = Vector2.ZERO
		bd.size = focused.size
		return
	var xform_scale := focused.get_global_transform_with_canvas().get_scale()
	var scale_abs := Vector2(maxf(absf(xform_scale.x), 0.1), maxf(absf(xform_scale.y), 0.1))
	var pad := Vector2(
		clampf(20.0 / scale_abs.x, 8.0, 48.0),
		clampf(14.0 / scale_abs.y, 8.0, 48.0)
	)
	bd.show_behind_parent = true
	bd.position = -pad
	bd.size = focused.size + pad * 2.0


func _ensure_backdrop() -> Panel:
	if _backdrop != null and is_instance_valid(_backdrop):
		return _backdrop
	_backdrop = Panel.new()
	_backdrop.name = "ControllerSelectionBackdrop"
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.focus_mode = Control.FOCUS_NONE
	_backdrop.show_behind_parent = true
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(BACKDROP_CORNER_RADIUS)
	style.corner_detail = 16
	style.anti_aliasing = true
	style.set_border_width_all(BACKDROP_BORDER_WIDTH)
	_backdrop.add_theme_stylebox_override(&"panel", style)
	apply_colors(Profile.get_option("dark_mode"))
	return _backdrop


static func _has_native_focus_style(c: Control) -> bool:
	if c is Button:
		return not (c as Button).flat
	if c is TabBar:
		return true
	if c is TextureButton:
		return not (c as TextureButton).toggle_mode and (c as TextureButton).texture_focused != null
	return false
