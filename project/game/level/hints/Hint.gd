class_name Hint
extends Control

signal left_clicked
signal alt_text_changed(text: String)

const COLORS = {
	"normal": {
		"dark": Color("#000924ff"),
	},
	"dark": {
		"dark": Color(0.671, 1, 0.82),
	}
}
const ALPHA_SPEED = 4.0
const HIDE_ALPHA = 0.5
const HIGHLIGHT_SPEED = 5.0
const FADE_SPEED = 2.0

@export var is_cell_hint := false

@onready var Hints = {
	E.Walls.Top: $Hints/Top,
	E.Walls.Right: $Hints/Right,
	E.Walls.Bottom: $Hints/Bottom,
	E.Walls.Left:$Hints/Left,
}
@onready var ContentContainer = $VBoxContainer
@onready var EditorButtons = $VBoxContainer/EditorButtons
@onready var ToggleHintType: TextureButton = $VBoxContainer/EditorButtons/ToggleHintType
@onready var ToggleVisibility: TextureButton = $VBoxContainer/EditorButtons/ToggleVisibility
@onready var EditAltText: TextureButton = $VBoxContainer/EditorButtons/EditAltText
@onready var HintsContainer = $VBoxContainer/HintsContainer
@onready var Number: RichTextLabel = %Number
@onready var Boat = %Boat
@onready var DummyLabel = %DummyLabel
@onready var Highlight = %Highlight

var editor_mode := false
var hint_type : E.HintType = E.HintType.Hidden
var is_boat := false
var hint_value := 0.0
var hint_alpha := 1.0
var is_dummy := false
var highlight := false
var cur_status : E.HintStatus = E.HintStatus.Normal
var fade_out := false
var alt_text := ""
var grid

func _ready():
	# Clicking a hint fills its line with air, and right-clicking fades it out;
	# a gamepad reaches both by letting the focus ring land on the hint itself,
	# the way it lands on a button.
	add_to_group(ControllerManager.FOCUSABLE_GROUP)
	# Nothing draws a ring around a plain Control, so the hint lights itself up
	# the same way it does when the mouse is over it.
	focus_entered.connect(_on_gamepad_focus_changed)
	focus_exited.connect(_on_gamepad_focus_changed)
	Profile.dark_mode_toggled.connect(update_dark_mode)
	Profile.bigger_hints_changed.connect(update_bigger_hint)
	Profile.hide_unknown_changed.connect(hide_unknown_changed)
	Highlight.modulate.a = 0.0
	disable_editor()
	DummyLabel.hide()
	set_boat(false)
	set_status(E.HintStatus.Normal)
	%Completed.modulate.a = 0
	for side in Hints.keys():
		set_hint_visibility(side, true)
	
	hint_alpha = 1.0 if ToggleHintType.is_pressed() else 0.0
	update_label()
	
	update_dark_mode(Profile.get_option("dark_mode"))
	update_bigger_hint(Profile.get_option("bigger_hints_font"))

func hide_unknown_changed(_on: bool) -> void:
	update_label()

func _process(dt):
	Global.alpha_fade_node(dt, Highlight, highlight, HIGHLIGHT_SPEED)
	Global.alpha_fade_node(dt, self, not fade_out, FADE_SPEED, false, 1.0, .3)
	
	
	if is_dummy:
		return
	
	if ToggleHintType.is_pressed():
		if hint_alpha < 1.0:
			hint_alpha = min(hint_alpha + ALPHA_SPEED*dt, 1.0)
			update_label()
	else:
		if hint_alpha > 0.0:
			hint_alpha = max(hint_alpha - ALPHA_SPEED*dt, 0.0)
			update_label()
	
	var allow_unknown = true
	if not Profile.get_option("progress_on_unknown"):
		allow_unknown = hint_value != -1
	var opt_highlight: bool = Profile.get_option("highlight_finished_cell_hint" if is_cell_hint else "highlight_finished_row_col")
	if alt_text != "":
		opt_highlight = false
	Global.alpha_fade_node(dt, %Completed, not editor_mode and cur_status == E.HintStatus.Satisfied and allow_unknown and opt_highlight)
	Global.alpha_fade_node(dt, HintsContainer, ToggleVisibility.is_pressed() or alt_text != "", ALPHA_SPEED, false, 1.0, HIDE_ALPHA)


func update_dark_mode(is_dark : bool) -> void:
	var colors = COLORS.dark if is_dark else COLORS.normal
	%Hints.modulate = colors.dark
	%Boat.modulate = colors.dark
	%BigHintBoat.modulate = colors.dark


func update_bigger_hint(is_big: bool) -> void:
	if is_big and not editor_mode:
		Number.add_theme_font_size_override("normal_font_size", 190)
		DummyLabel.add_theme_font_size_override("font_size", 230)
	else:
		Number.add_theme_font_size_override("normal_font_size", 128)
		DummyLabel.add_theme_font_size_override("font_size", 160)
	if is_boat:
		if is_big and not editor_mode:
			%BigHintBoat.show()
			Boat.hide()
		else:
			Boat.show()
			%BigHintBoat.hide()


func set_boat(value):
	is_boat = value
	if Profile.get_option("bigger_hints_font") and not editor_mode:
		%BigHintBoat.visible = value
		Boat.hide()
	else:
		Boat.visible = value
		%BigHintBoat.hide()


func set_value(new_value : float) -> void:
	hint_value = new_value
	update_label()

func set_alt_text(new_text : String) -> void:
	alt_text = new_text
	if alt_text != "":
		ToggleVisibility.set_pressed(true)
		ToggleVisibility.hide()
	else:
		ToggleVisibility.show()
	update_label()


func _on_gamepad_focus_changed() -> void:
	set_highlight(has_focus())


func set_highlight(value: bool) -> void:
	highlight = value


func set_hint_type(new_type : E.HintType) -> void:
	hint_type = new_type
	update_label()

func should_be_visible() -> bool:
	return ToggleVisibility.is_pressed()

func should_have_type() -> bool:
	return ToggleHintType.is_pressed()

func set_visibility(vis: bool, type: bool) -> void:
	ToggleVisibility.set_pressed(vis)
	ToggleHintType.set_pressed(type)


func alpha_t(text : String, alpha : float) -> String:
	var color = Global.COLORS.normal
	color.a = alpha
	return "[color=%s]%s[/color]" % ["#"+color.to_html(true),text]

func can_be_hidden() -> bool:
	var hidden_or_zero := hint_type == E.HintType.Hidden or hint_type == E.HintType.Zero
	return not editor_mode and not is_boat and not is_cell_hint and hint_value == -1 and hidden_or_zero

func update_label() -> void:
	Number.text = ""
	
	var value = Global.hint_to_str(hint_value) if hint_value != -1 else "?"
	if alt_text != "":
		value = alt_text
	else:
		var hidden_or_zero := hint_type == E.HintType.Hidden or hint_type == E.HintType.Zero
		if can_be_hidden() and Profile.get_option("hide_unknown"):
			value = " "
		if editor_mode and (value == "0" or value == "?"):
			value = "  "+value+"  " 
		if is_boat:
			set_visible(hint_value != -1 or not hidden_or_zero)
	match hint_type:
		E.HintType.Zero, E.HintType.Hidden:
			Number.text += value
			DummyLabel.text = "?"
		E.HintType.Together:
			if editor_mode:
				Number.text += alpha_t("{ ", hint_alpha) + value + alpha_t(" }", hint_alpha)
			else:
				Number.text += "{ " + value + " }"
				DummyLabel.text = "{ ? }"
		E.HintType.Separated:
			if editor_mode:
				Number.text += alpha_t("- ", hint_alpha) + value + alpha_t(" -", hint_alpha)
			else:
				Number.text += "- " + value + " -"
				DummyLabel.text = "- ? -"
	Number.text = "[center]"+Number.text+"[/center]"


func no_hint() -> void:
	Number.text = ""
	hide()


func dummy_hint() -> void:
	is_dummy = true
	show()
	DummyLabel.show()
	ContentContainer.hide()


func set_hint_visibility(which : E.Walls, value : bool) -> void:
	Hints[which].visible = value


func set_status(status: E.HintStatus) -> void:
	cur_status = status
	if hint_value == -1 and not Profile.get_option("progress_on_unknown"):
		Number.add_theme_color_override("default_color", Global.COLORS.normal)
	else:
		match status:
			E.HintStatus.Normal:
				Number.add_theme_color_override("default_color", Global.COLORS.normal)
			E.HintStatus.Satisfied:
				Number.add_theme_color_override("default_color", Global.COLORS.satisfied)
			E.HintStatus.Wrong:
				Number.add_theme_color_override("default_color", Global.COLORS.error)


func enable_editor() -> void:
	editor_mode = true
	EditorButtons.show()
	if is_boat:
		ToggleVisibility.set_pressed(false)
	ToggleHintType.set_pressed(false)
	update_bigger_hint(Profile.get_option("bigger_hints_font"))


func disable_editor() -> void:
	editor_mode = false
	EditorButtons.hide()


func toggle_fade():
	if not grid or grid.disabled:
		return
	fade_out = not fade_out


func _on_gui_input(event):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			toggle_fade()
		elif can_fill_line():
			left_clicked.emit()
		return
	if event is InputEventJoypadButton and event.pressed:
		_on_gamepad_button(event.button_index)


## The same two actions the gamepad has on a cell: A does the main thing, X does
## what the right mouse button would.
func _on_gamepad_button(button: int) -> void:
	if button == GamepadGridCursor.SECONDARY_BUTTON:
		toggle_fade()
		accept_event()
	elif button == GamepadGridCursor.PRIMARY_BUTTON and can_fill_line():
		left_clicked.emit()
		accept_event()


## True when clicking this hint would fill its line with air. A hidden hint has
## nothing to count to, and a custom one is not a number at all.
func can_fill_line() -> bool:
	return hint_value != -1 and alt_text == ""


func _on_alt_text_edit():
	grid.remove_all_preview(true)
	grid.disabled = true
	var res = await HintAltTextScreen.open(alt_text)
	grid.disabled = false
	if res == null:
		return
	alt_text_changed.emit(res)
	set_alt_text(res)
