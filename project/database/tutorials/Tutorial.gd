extends Node

@export var tutorial_name : String

const MOUSE_TUTORIAL_SWAPS := {
	"TUT_MOUSE1": ["VBoxContainer/MainClick/Mouse", "a", 240.0],
	"TUT_MOUSE2": ["VBoxContainer/SecondClick/Mouse", "b", 240.0],
	"TUT_PREVIEW": ["ClickedEmptyAquarium/Mouse", "r3", 180.0],
}

var _mouse_node: Control = null
var _glyph_node: GamepadGlyph = null


func _ready() -> void:
	if Global.is_mobile or not MOUSE_TUTORIAL_SWAPS.has(tutorial_name):
		return
	var spec: Array = MOUSE_TUTORIAL_SWAPS[tutorial_name]
	if not has_node(spec[0]):
		return
	_mouse_node = get_node(spec[0]) as Control
	var glyph_name: String = spec[1]
	var glyph_size: float = spec[2]
	_glyph_node = GamepadGlyph.create_inline(glyph_name, glyph_size)
	_glyph_node.size = _glyph_node.custom_minimum_size
	_glyph_node.position = _mouse_node.position
	_glyph_node.visible = false
	_mouse_node.get_parent().add_child(_glyph_node)
	_mouse_node.get_parent().move_child(_glyph_node, _mouse_node.get_index() + 1)
	ControllerManager.device_changed.connect(_sync_icon)
	ControllerManager.glyphs_changed.connect(_sync_icon)
	_sync_icon()


func _exit_tree() -> void:
	if ControllerManager.device_changed.is_connected(_sync_icon):
		ControllerManager.device_changed.disconnect(_sync_icon)
	if ControllerManager.glyphs_changed.is_connected(_sync_icon):
		ControllerManager.glyphs_changed.disconnect(_sync_icon)


func _sync_icon(_unused: Variant = null) -> void:
	if _mouse_node == null or _glyph_node == null:
		return
	var show_glyph := ControllerManager.using_gamepad and ControllerManager.get_glyph_texture(_glyph_node.glyph) != null
	_mouse_node.visible = not show_glyph
	_glyph_node.visible = show_glyph
