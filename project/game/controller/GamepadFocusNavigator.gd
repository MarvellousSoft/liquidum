class_name GamepadFocusNavigator
extends RefCounted

## Manages viewport-space focus discovery, modal focus trapping, directional
## menu navigation, scroll-container control, and borrowed focus modes.

const RSTICK_SCROLL_SPEED := 1600.0
const DPAD_SCROLL_STEP := 120
const MIN_ALONG_DISTANCE := 12.0

var _host: Node
var _backdrop: GamepadFocusBackdrop
var _text_input: GamepadTextInput
# Control -> the focus_mode the scene originally had, for restoring on exit.
var _borrowed_focus: Dictionary = {}
var reachable: Array[Control] = []
var last_focused: Control = null
var active_modal: Node = null


func _init(host: Node, backdrop: GamepadFocusBackdrop, text_input: GamepadTextInput = null) -> void:
	_host = host
	_backdrop = backdrop
	_text_input = text_input


func focused_control() -> Control:
	var vp := _host.get_viewport()
	return vp.gui_get_focus_owner() if vp != null else null


func has_active_modal() -> bool:
	return active_modal != null and is_instance_valid(active_modal)


func apply_dark_mode(is_dark: bool) -> void:
	_backdrop.apply_colors(is_dark)


func sync_backdrop(using_gamepad: bool) -> void:
	_backdrop.sync(focused_control(), using_gamepad)


func sync_if_needed(using_gamepad: bool) -> void:
	var focused := focused_control()
	var current_modal := find_active_modal()
	if current_modal != active_modal \
		or focused == null \
		or not is_instance_valid(focused) \
		or not focused.is_visible_in_tree() \
		or not _is_reachable(focused):
		refresh_scope(using_gamepad)
	sync_backdrop(using_gamepad)


func refresh_scope(using_gamepad: bool) -> void:
	var prev_modal := active_modal
	var controls: Array = []
	var modals: Array = []
	_walk_tree(_host.get_tree().root, 0, 1.0, null, controls, modals, false)

	var winner := _pick_top_modal(modals)
	active_modal = winner

	var next_reachable: Array[Control] = []
	var seen := {}
	for entry in controls:
		var c: Control = entry[0]
		if not is_instance_valid(c):
			continue
		seen[c] = true
		if entry[1] == winner and _is_reachable(c):
			if not next_reachable.has(c):
				next_reachable.append(c)
			_set_focus_mode(c, Control.FOCUS_ALL)
			_backdrop.apply_hover_style(c)
		else:
			_set_focus_mode(c, Control.FOCUS_NONE)

	for c in _borrowed_focus.keys():
		if not is_instance_valid(c) or not seen.has(c):
			_restore_focus_mode(c)
	_backdrop.prune_unseen(seen)
	reachable = next_reachable

	var focused := focused_control()
	if focused != null and reachable.has(focused):
		last_focused = focused
		sync_backdrop(using_gamepad)
		return
	if focused != null and winner == prev_modal and _is_active_text_edit(focused):
		sync_backdrop(using_gamepad)
		return
	if focused != null:
		focused.release_focus()
	_focus_best(reachable)
	sync_backdrop(using_gamepad)


func focus_control(target: Control, using_gamepad: bool) -> bool:
	refresh_scope(using_gamepad)
	if not reachable.has(target):
		return false
	target.grab_focus()
	last_focused = target
	sync_backdrop(using_gamepad)
	return true


func step_menu(dir: Vector2i, is_repeat: bool, using_gamepad: bool) -> void:
	var focused := focused_control()
	if focused == null:
		refresh_scope(using_gamepad)
		focused = focused_control()
	if focused == null:
		return
	if focused is Slider and dir.x != 0:
		var slider := focused as Slider
		var step := slider.step if slider.step > 0.0 else (slider.max_value - slider.min_value) * 0.05
		slider.value = clampf(slider.value + step * dir.x, slider.min_value, slider.max_value)
		return
	if focused is SpinBox and dir.y != 0:
		var sb := focused as SpinBox
		var next_val := clampf(sb.value - dir.y * sb.step, sb.min_value, sb.max_value)
		if next_val != sb.value:
			sb.value = next_val
			AudioManager.play_sfx("button_hover")
		return
	if focused is TabBar and dir.x != 0:
		_step_tab_bar(focused as TabBar, dir.x, is_repeat, using_gamepad)
		return
	if focused is ScrollContainer and dir.y != 0:
		if GamepadNav.scroll_vertical_by(focused as ScrollContainer, dir.y * DPAD_SCROLL_STEP):
			return
	move_focus_in_direction(focused, GamepadNav.dir_to_side(dir), is_repeat, using_gamepad)


func move_focus_in_direction(from: Control, side: int, is_repeat: bool, using_gamepad: bool) -> bool:
	refresh_scope(using_gamepad)
	var target := _resolve_custom_next_focus(from, side, is_repeat)
	if target == from:
		return false
	if target == null:
		target = _nearest_in_direction(from, side)
	if target == null:
		return false
	target.grab_focus()
	last_focused = target
	_ensure_visible_in_scroll(target)
	if not target.is_in_group(ControllerManager.CUSTOM_FOCUS_GROUP):
		AudioManager.play_sfx("button_hover")
	sync_backdrop(using_gamepad)
	return true


func scroll_with_right_stick(dt: float, ry: float) -> void:
	var scroller := _find_active_scroll_container()
	if scroller == null:
		return
	GamepadNav.scroll_vertical_by(scroller, int(ry * RSTICK_SCROLL_SPEED * dt))


func enter_gamepad_mode() -> void:
	refresh_scope(true)


func leave_gamepad_mode() -> void:
	_backdrop.detach()
	reachable = []
	active_modal = null
	var focused := focused_control()
	if focused != null:
		last_focused = focused
		focused.release_focus()
	_backdrop.restore_all_styles()
	for c in _borrowed_focus.keys():
		if is_instance_valid(c):
			c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.clear()


func reset_memory(using_gamepad: bool) -> void:
	last_focused = null
	active_modal = null
	_backdrop.detach()
	if using_gamepad:
		refresh_scope(true)


func dispose() -> void:
	_backdrop.dispose()


func _step_tab_bar(bar: TabBar, delta: int, is_repeat: bool, using_gamepad: bool) -> void:
	var visible_tabs: Array[int] = []
	for i in bar.tab_count:
		if not bar.is_tab_hidden(i) and not bar.is_tab_disabled(i):
			visible_tabs.append(i)
	var side := SIDE_LEFT if delta < 0 else SIDE_RIGHT
	if visible_tabs.is_empty():
		move_focus_in_direction(bar, side, is_repeat, using_gamepad)
		return
	var pos := visible_tabs.find(bar.current_tab)
	var next_pos := pos + delta if pos != -1 else (0 if delta > 0 else visible_tabs.size() - 1)
	if next_pos < 0 or next_pos >= visible_tabs.size():
		if move_focus_in_direction(bar, side, is_repeat, using_gamepad):
			return
		if is_repeat or visible_tabs.size() <= 1:
			return
		next_pos = posmod(next_pos, visible_tabs.size())
	var next_tab := visible_tabs[next_pos]
	if next_tab == bar.current_tab:
		return
	bar.current_tab = next_tab
	if not bar.is_in_group(ControllerManager.OWN_TAB_SFX_GROUP):
		AudioManager.play_sfx("tab_changed")


func _is_active_text_edit(c: Control) -> bool:
	return _text_input != null and _text_input.editing_field() == c and c.is_visible_in_tree()


func _resolve_custom_next_focus(from: Control, side: int, is_repeat: bool) -> Control:
	var scope: Node = active_modal if has_active_modal() else _host.get_tree().current_scene
	var nav_owner: Node = scope
	if nav_owner != null and not nav_owner.has_method(&"gamepad_next_focus"):
		var parent := nav_owner.get_parent()
		if parent != null and parent.has_method(&"gamepad_next_focus"):
			nav_owner = parent
	if nav_owner != null and nav_owner.has_method(&"gamepad_next_focus"):
		var custom = nav_owner.gamepad_next_focus(from, side, is_repeat)
		if custom == from:
			return from
		if custom is Control and is_instance_valid(custom) and reachable.has(custom):
			return custom as Control
	return null


func find_active_modal() -> Node:
	var modals: Array = []
	_walk_tree(_host.get_tree().root, 0, 1.0, null, [], modals, true)
	return _pick_top_modal(modals)


func _walk_tree(
	node: Node,
	layer: int,
	alpha: float,
	modal: Node,
	controls: Array,
	modals: Array,
	modals_only: bool
) -> void:
	if node.is_in_group(ControllerManager.SKIP_GROUP):
		return
	if node is CanvasLayer:
		var canvas := node as CanvasLayer
		if not canvas.visible:
			return
		layer = canvas.layer
	elif node is Control:
		var c := node as Control
		if not c.visible:
			return
		alpha *= c.modulate.a
		if alpha <= 0.01:
			return
		if not modals_only and not _collect_control(c, modal, controls):
			return
	if node.is_in_group(ControllerManager.MODAL_GROUP):
		if not _is_modal_active(node):
			return
		modals.append([layer, node])
		if modals_only:
			return
		modal = node
	var filter_children := node.has_method(&"gamepad_can_visit_child")
	for child in node.get_children():
		if filter_children and not node.gamepad_can_visit_child(child):
			continue
		_walk_tree(child, layer, alpha, modal, controls, modals, modals_only)


## Returns false when traversal should stop descending into c's children.
func _collect_control(c: Control, modal: Node, controls: Array) -> bool:
	if c is ScrollContainer:
		(c as ScrollContainer).follow_focus = true
	if c is TabContainer and (c as TabContainer).tabs_visible:
		var tab_bar := (c as TabContainer).get_tab_bar()
		if tab_bar != null and is_instance_valid(tab_bar) and tab_bar.visible:
			controls.append([tab_bar, modal])
	if _should_be_focusable(c):
		controls.append([c, modal])
	if c is SpinBox:
		return false
	if c.is_in_group(ControllerManager.OPAQUE_GROUP):
		if c.has_method(&"gamepad_extra_focusables"):
			for extra in c.gamepad_extra_focusables():
				if is_instance_valid(extra) and extra.is_visible_in_tree() and _is_reachable(extra):
					controls.append([extra, modal])
		return false
	return true


func _nearest_in_direction(from: Control, side: int) -> Control:
	var origin := _focus_point(from)
	var best: Control = null
	var best_score := INF
	for c in reachable:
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
		if along <= MIN_ALONG_DISTANCE or along < across * 0.5:
			continue
		var score := along + across * 2.0
		if score < best_score:
			best_score = score
			best = c
	return best


func _focus_best(candidates: Array[Control]) -> void:
	if last_focused != null and is_instance_valid(last_focused) and candidates.has(last_focused):
		last_focused.grab_focus()
		return
	for c in candidates:
		if c.is_in_group(ControllerManager.FIRST_FOCUS_GROUP):
			c.grab_focus()
			last_focused = c
			return
	if not candidates.is_empty():
		candidates[0].grab_focus()
		last_focused = candidates[0]


func _find_active_scroll_container() -> ScrollContainer:
	var at: Node = focused_control()
	while at != null:
		if at is ScrollContainer and GamepadNav.is_scrollable(at as ScrollContainer):
			return at as ScrollContainer
		at = at.get_parent()
	var scope: Node = active_modal if has_active_modal() else _host.get_tree().current_scene
	if scope == null:
		return null
	return _find_first_scrollable(scope)


func _find_first_scrollable(node: Node) -> ScrollContainer:
	if node is Control and not (node as Control).visible:
		return null
	if node is ScrollContainer and GamepadNav.is_scrollable(node as ScrollContainer):
		return node as ScrollContainer
	for child in node.get_children():
		var found := _find_first_scrollable(child)
		if found != null:
			return found
	return null


func _set_focus_mode(c: Control, mode: Control.FocusMode) -> void:
	if c.focus_mode == mode:
		return
	if not _borrowed_focus.has(c):
		_borrowed_focus[c] = c.focus_mode
	if mode == Control.FOCUS_NONE and c.has_focus():
		c.release_focus()
	c.focus_mode = mode


func _restore_focus_mode(c: Variant) -> void:
	_backdrop.restore_hover_style(c)
	if is_instance_valid(c):
		if c.has_focus():
			c.release_focus()
		c.focus_mode = _borrowed_focus[c]
	_borrowed_focus.erase(c)


static func _pick_top_modal(modals: Array) -> Node:
	var winner: Node = null
	var winner_layer := 0
	for entry in modals:
		if winner == null or entry[0] >= winner_layer:
			winner_layer = entry[0]
			winner = entry[1]
	return winner


static func _should_be_focusable(c: Control) -> bool:
	if c is BaseButton or c is TabBar or c is Slider or c is SpinBox or c is LineEdit or c is TextEdit:
		return true
	return c.is_in_group(ControllerManager.FOCUSABLE_GROUP)


static func _is_reachable(c: Control) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if c is BaseButton and (c as BaseButton).disabled:
		return false
	if c.has_method(&"gamepad_can_focus") and not c.gamepad_can_focus():
		return false
	return true


static func _is_modal_active(node: Node) -> bool:
	if "active" in node:
		return bool(node.get("active"))
	var parent := node.get_parent()
	if parent != null and "active" in parent:
		return bool(parent.get("active"))
	return true


static func _ensure_visible_in_scroll(target: Control) -> void:
	var at := target.get_parent()
	while at != null:
		if at is ScrollContainer:
			(at as ScrollContainer).ensure_control_visible(target)
		at = at.get_parent()


## Viewport-space center so CanvasLayer controls (PauseButton) and world-space
## controls (LevelHub / MainMenu) compare in the same coordinate space.
static func _focus_point(c: Control) -> Vector2:
	if c.has_method(&"gamepad_focus_point"):
		return c.gamepad_focus_point()
	if c is TabBar:
		var bar := c as TabBar
		if bar.tab_count > 0:
			var tab_rect := bar.get_tab_rect(clampi(bar.current_tab, 0, bar.tab_count - 1))
			return (bar.get_global_transform_with_canvas() * tab_rect).get_center()
	return GamepadNav.control_viewport_center(c)
