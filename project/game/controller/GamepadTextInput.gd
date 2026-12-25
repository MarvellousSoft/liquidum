class_name GamepadTextInput
extends RefCounted

## Handles controller text-field activation (LineEdit, TextEdit, SpinBox) and
## Steam Deck / Big Picture virtual keyboard lifecycle.

var _host: Node
var _editing_field: Control = null
var _steam_kb_open := false
var _steam_kb_target: Control = null


func _init(host: Node) -> void:
	_host = host


func connect_steam_signals() -> void:
	if not SteamManager.enabled:
		return
	SteamManager.steam.floating_gamepad_text_input_dismissed.connect(_on_floating_kb_dismissed)
	SteamManager.steam.gamepad_text_input_dismissed.connect(_on_gamepad_kb_dismissed)


func editing_field() -> Control:
	if _editing_field != null and not is_instance_valid(_editing_field):
		_editing_field = null
	return _editing_field


func is_editing() -> bool:
	return editing_field() != null


func is_keyboard_open() -> bool:
	return _steam_kb_open


func should_auto_open_steam_kb() -> bool:
	if not SteamManager.enabled:
		return false
	return SteamManager.is_steam_deck() or SteamManager.steam.isSteamInBigPictureMode()


func sync_focus() -> void:
	if _editing_field == null:
		return
	if not is_instance_valid(_editing_field):
		_editing_field = null
		return
	if not _editing_field.has_focus():
		var prev := _editing_field
		_editing_field = null
		_disconnect_line_edit(prev)
		_restore_spinbox_focus(prev, false)


func reset() -> void:
	var prev := _editing_field
	_editing_field = null
	if prev != null and is_instance_valid(prev):
		_disconnect_line_edit(prev)
		if prev is LineEdit:
			(prev as LineEdit).unedit()
		_restore_spinbox_focus(prev, false)


func maybe_open_kb_for_focused(focused: Control) -> void:
	if _is_editable_text_field(focused):
		open_steam_keyboard(focused)


func handle_button(event: InputEventJoypadButton, focused: Control) -> bool:
	if focused is SpinBox and event.button_index == JOY_BUTTON_A and _editing_field == null:
		var le := (focused as SpinBox).get_line_edit()
		if le != null and le.editable:
			le.focus_mode = Control.FOCUS_ALL
			le.grab_focus()
			begin_edit(le)
			_host.get_viewport().set_input_as_handled()
			return true
		return false
	if not _is_editable_text_field(focused):
		return false
	if _editing_field == focused:
		if event.button_index == JOY_BUTTON_B:
			_end_edit()
			_host.get_viewport().set_input_as_handled()
			return true
		return false
	if event.button_index == JOY_BUTTON_A:
		begin_edit(focused)
		_host.get_viewport().set_input_as_handled()
		return true
	return false


func begin_edit(field: Control) -> void:
	if not _is_editable_text_field(field):
		return
	if _host.using_gamepad:
		_editing_field = field
		if field is LineEdit:
			var le := field as LineEdit
			le.edit()
			if not le.text_submitted.is_connected(_on_line_edit_submitted):
				le.text_submitted.connect(_on_line_edit_submitted, CONNECT_ONE_SHOT)
	open_steam_keyboard(field)


func open_steam_keyboard(field: Control) -> void:
	if not SteamManager.enabled or not _is_editable_text_field(field):
		return
	if not _host.using_gamepad and not should_auto_open_steam_kb():
		return
	var steam = SteamManager.steam
	var is_multiline := field is TextEdit
	var vp_rect := field.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, field.size)
	var vp_size := _host.get_viewport().get_visible_rect().size
	var win_size := Vector2(_host.get_window().size)
	var sx := win_size.x / maxf(vp_size.x, 1.0)
	var sy := win_size.y / maxf(vp_size.y, 1.0)
	var fmode: int = steam.FLOATING_GAMEPAD_TEXT_INPUT_MODE_MULTIPLE_LINES if is_multiline else steam.FLOATING_GAMEPAD_TEXT_INPUT_MODE_SINGLE_LINE
	if steam.showFloatingGamepadTextInput(
		fmode,
		int(vp_rect.position.x * sx),
		int(vp_rect.position.y * sy),
		int(vp_rect.size.x * sx),
		int(vp_rect.size.y * sy)
	):
		_steam_kb_open = true
		_steam_kb_target = null
		return
	if should_auto_open_steam_kb():
		var lmode: int = steam.GAMEPAD_TEXT_INPUT_LINE_MODE_MULTIPLE_LINES if is_multiline else steam.GAMEPAD_TEXT_INPUT_LINE_MODE_SINGLE_LINE
		var max_len := (field as LineEdit).max_length if field is LineEdit else 0
		if max_len <= 0:
			max_len = 256 if is_multiline else 64
		var desc := (field as LineEdit).placeholder_text if field is LineEdit else (field as TextEdit).placeholder_text
		if steam.showGamepadTextInput(steam.GAMEPAD_TEXT_INPUT_MODE_NORMAL, lmode, desc, max_len, field.text):
			_steam_kb_open = true
			_steam_kb_target = field


func _is_editable_text_field(c: Control) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if c is LineEdit:
		return (c as LineEdit).editable
	if c is TextEdit:
		return (c as TextEdit).editable
	return false


func _disconnect_line_edit(field: Control) -> void:
	if field is LineEdit:
		var le := field as LineEdit
		if le.text_submitted.is_connected(_on_line_edit_submitted):
			le.text_submitted.disconnect(_on_line_edit_submitted)


func _restore_spinbox_focus(field: Control, grab_spinbox := true) -> void:
	if field == null or not is_instance_valid(field):
		return
	var parent := field.get_parent()
	if parent is SpinBox and is_instance_valid(parent):
		var sb := parent as SpinBox
		sb.apply()
		field.focus_mode = Control.FOCUS_NONE
		if grab_spinbox and _host.using_gamepad:
			sb.grab_focus()


func _end_edit() -> void:
	var prev := _editing_field
	_editing_field = null
	if prev != null and is_instance_valid(prev):
		_disconnect_line_edit(prev)
		if prev is LineEdit:
			(prev as LineEdit).unedit()
	_restore_spinbox_focus(prev)
	if _steam_kb_open and SteamManager.enabled:
		SteamManager.steam.dismissFloatingGamepadTextInput()
		_steam_kb_open = false


func _on_line_edit_submitted(_text: String) -> void:
	var prev := _editing_field
	_editing_field = null
	_restore_spinbox_focus(prev)


func _on_floating_kb_dismissed() -> void:
	_steam_kb_open = false
	var prev := _editing_field
	_editing_field = null
	if prev != null and is_instance_valid(prev):
		_disconnect_line_edit(prev)
		if prev is LineEdit:
			(prev as LineEdit).unedit()
	_restore_spinbox_focus(prev)


func _on_gamepad_kb_dismissed(submitted: bool, entered_text: String, _app_id: int) -> void:
	_steam_kb_open = false
	var target := _steam_kb_target
	_steam_kb_target = null
	var prev := _editing_field
	_editing_field = null
	if prev != null and is_instance_valid(prev):
		_disconnect_line_edit(prev)
		if prev is LineEdit:
			(prev as LineEdit).unedit()
	if submitted and target != null and is_instance_valid(target):
		if target is LineEdit:
			var le := target as LineEdit
			le.text = entered_text
			le.text_changed.emit(entered_text)
		elif target is TextEdit:
			var te := target as TextEdit
			te.text = entered_text
			te.text_changed.emit()
	_restore_spinbox_focus(target if target != null else prev)
