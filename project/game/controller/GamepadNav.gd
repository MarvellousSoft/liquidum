class_name GamepadNav
extends RefCounted

## Shared gamepad UI navigation, control filtering, repeat timing, and styling helpers.

const NAV_FIRST_DELAY := 0.34
const NAV_REPEAT_START := 0.22
const NAV_REPEAT_ACCEL := 0.82
const NAV_REPEAT_MIN := 0.085
const TOAST_FONT := preload("res://assets/fonts/Bold.otf")
const FLOATING_TEXT_COLOR := Color(0.851, 1.0, 0.886, 1.0)
const FLOATING_BG_DARK := Color(0.035, 0.212, 0.349, 1.0)
const FLOATING_BG_LIGHT := Color(0.016, 0.106, 0.220, 1.0)
const FLOATING_BORDER_BASE := Color(0.671, 1.0, 0.82, 1.0)


class DirectionRepeater extends RefCounted:
	var dir := Vector2i.ZERO
	var _countdown := 0.0
	var _interval := NAV_REPEAT_START

	func reset() -> void:
		dir = Vector2i.ZERO

	func engage(new_dir: Vector2i) -> void:
		dir = new_dir
		_countdown = NAV_FIRST_DELAY
		_interval = NAV_REPEAT_START

	func tick(dt: float) -> bool:
		if dir == Vector2i.ZERO:
			return false
		_countdown -= dt
		if _countdown > 0.0:
			return false
		_countdown = _interval
		_interval = maxf(_interval * NAV_REPEAT_ACCEL, NAV_REPEAT_MIN)
		return true


static func tr_fallback(key: String, fallback: String) -> String:
	var translated := TranslationServer.translate(key)
	return fallback if translated == key else translated


static func is_usable_control(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not (node is Control):
		return false
	var ctrl := node as Control
	if not ctrl.is_visible_in_tree():
		return false
	if ctrl is BaseButton and (ctrl as BaseButton).disabled:
		return false
	return true


static func append_usable(out: Array[Control], node: Node) -> void:
	if is_usable_control(node):
		out.append(node as Control)


static func collect_usable_buttons(container: Node, out: Array[Control], recursive := false) -> void:
	if container == null or not is_instance_valid(container):
		return
	if container is Control and not (container as Control).visible:
		return
	if container is BaseButton:
		append_usable(out, container)
		return
	for child in container.get_children():
		if child is BaseButton:
			append_usable(out, child)
		elif recursive:
			collect_usable_buttons(child, out, true)


static func collect_ordered_focusables(node: Node, out: Array[Control], focusable_group: StringName) -> void:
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
		if c is Slider or c is LineEdit or c is TextEdit or c.is_in_group(focusable_group):
			out.append(c)
			return
	for child in node.get_children():
		collect_ordered_focusables(child, out, focusable_group)


## Advances along an ordered focus list. Stops at the ends while held (is_repeat),
## wraps around on a fresh press.
static func step_list(list: Array[Control], idx: int, delta: int, is_repeat: bool) -> Control:
	if list.is_empty():
		return null
	var next_idx := idx + delta
	if next_idx >= 0 and next_idx < list.size():
		return list[next_idx]
	if is_repeat:
		return list[idx]
	return list[posmod(next_idx, list.size())]


static func control_viewport_center(c: Control) -> Vector2:
	return (c.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, c.size)).get_center()


static func pick_closest_y(list: Array[Control], ref: Control) -> Control:
	if list.is_empty():
		return null
	var target_y := control_viewport_center(ref).y
	var best := list[0]
	var best_dist := absf(control_viewport_center(best).y - target_y)
	for i in range(1, list.size()):
		var dist := absf(control_viewport_center(list[i]).y - target_y)
		if dist < best_dist:
			best_dist = dist
			best = list[i]
	return best


static func dir_to_side(dir: Vector2i) -> int:
	if dir.x < 0:
		return SIDE_LEFT
	if dir.x > 0:
		return SIDE_RIGHT
	if dir.y < 0:
		return SIDE_TOP
	return SIDE_BOTTOM


static func is_scrollable(sc: ScrollContainer) -> bool:
	if sc == null or not is_instance_valid(sc) or not sc.is_visible_in_tree():
		return false
	return sc.get_v_scroll_bar().max_value > sc.size.y + 1.0


static func scroll_vertical_by(sc: ScrollContainer, delta_px: int) -> bool:
	var bar := sc.get_v_scroll_bar()
	var max_scroll := maxi(0, int(bar.max_value - sc.size.y))
	if max_scroll <= 0:
		return false
	var target := clampi(sc.scroll_vertical + delta_px, 0, max_scroll)
	if target == sc.scroll_vertical:
		return false
	sc.scroll_vertical = target
	return true


static func create_floating_panel_style(
	corner_radius := 18,
	margin_x := 24.0,
	margin_y := 12.0,
	border_width := 3
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(corner_radius)
	style.content_margin_left = margin_x
	style.content_margin_right = margin_x
	style.content_margin_top = margin_y
	style.content_margin_bottom = margin_y
	style.set_border_width_all(border_width)
	return style


static func apply_floating_panel_colors(
	panel: PanelContainer,
	is_dark: bool,
	bg_alpha_dark: float,
	bg_alpha_light: float,
	border_alpha_dark: float,
	border_alpha_light: float
) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var style := panel.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null:
		return
	var bg := FLOATING_BG_DARK if is_dark else FLOATING_BG_LIGHT
	bg.a = bg_alpha_dark if is_dark else bg_alpha_light
	var border := FLOATING_BORDER_BASE
	border.a = border_alpha_dark if is_dark else border_alpha_light
	style.bg_color = bg
	style.border_color = border
