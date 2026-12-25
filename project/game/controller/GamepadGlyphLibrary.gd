class_name GamepadGlyphLibrary
extends RefCounted

## Loads and caches Steam Input button glyph textures and provides fallback
## text labels per controller family when Steam Input glyphs are unavailable.

## Maps our glyph names to [Steam XBOX_ORIGIN_* (or ""), default INPUT_ACTION_ORIGIN_XBOXONE_*].
const GLYPH_ORIGINS := {
	"a": ["XBOX_ORIGIN_A", "INPUT_ACTION_ORIGIN_XBOXONE_A"],
	"b": ["XBOX_ORIGIN_B", "INPUT_ACTION_ORIGIN_XBOXONE_B"],
	"x": ["XBOX_ORIGIN_X", "INPUT_ACTION_ORIGIN_XBOXONE_X"],
	"y": ["XBOX_ORIGIN_Y", "INPUT_ACTION_ORIGIN_XBOXONE_Y"],
	"lb": ["XBOX_ORIGIN_LEFT_BUMPER", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_BUMPER"],
	"rb": ["XBOX_ORIGIN_RIGHT_BUMPER", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_BUMPER"],
	"lt": ["XBOX_ORIGIN_LEFT_TRIGGER_PULL", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_TRIGGER_PULL"],
	"rt": ["XBOX_ORIGIN_RIGHT_TRIGGER_PULL", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_TRIGGER_PULL"],
	"start": ["XBOX_ORIGIN_MENU", "INPUT_ACTION_ORIGIN_XBOXONE_MENU"],
	"back": ["XBOX_ORIGIN_VIEW", "INPUT_ACTION_ORIGIN_XBOXONE_VIEW"],
	"l3": ["XBOX_ORIGIN_LEFT_STICK_CLICK", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_STICK_CLICK"],
	"r3": ["XBOX_ORIGIN_RIGHT_STICK_CLICK", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_STICK_CLICK"],
	"lstick": ["XBOX_ORIGIN_LEFT_STICK_MOVE", "INPUT_ACTION_ORIGIN_XBOXONE_LEFT_STICK_MOVE"],
	"rstick": ["XBOX_ORIGIN_RIGHT_STICK_MOVE", "INPUT_ACTION_ORIGIN_XBOXONE_RIGHT_STICK_MOVE"],
	"dpad": ["", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_MOVE"],
	"dpad_left": ["XBOX_ORIGIN_DPAD_WEST", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_WEST"],
	"dpad_right": ["XBOX_ORIGIN_DPAD_EAST", "INPUT_ACTION_ORIGIN_XBOXONE_DPAD_EAST"],
}

const PLAYSTATION_KEYWORDS := ["ps4", "ps5", "playstation", "dualshock", "dualsense", "sony"]
const NINTENDO_KEYWORDS := ["switch", "nintendo", "joy-con", "pro controller"]

var _cache: Dictionary = {}


func invalidate() -> void:
	_cache.clear()


func get_texture(which: String, active_device: int) -> Texture2D:
	if not SteamManager.enabled or not SteamManager.input_enabled:
		return null
	if _cache.has(which):
		return _cache[which]
	if not GLYPH_ORIGINS.has(which):
		return null
	var origin := _resolve_origin(which, active_device)
	var tex := _load_origin_texture(origin)
	_cache[which] = tex
	return tex


func get_primary_secondary_labels(active_device: int) -> PackedStringArray:
	var dev := active_device
	if dev < 0:
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			dev = pads[0]
	var name_lc := Input.get_joy_name(dev).to_lower() if dev >= 0 else ""
	if _contains_any(name_lc, PLAYSTATION_KEYWORDS):
		return PackedStringArray(["X", "O"])
	if _contains_any(name_lc, NINTENDO_KEYWORDS):
		return PackedStringArray(["B", "A"])
	return PackedStringArray(["A", "B"])


func _resolve_origin(which: String, active_device: int) -> int:
	var steam = SteamManager.steam
	var spec: Array = GLYPH_ORIGINS[which]
	var xbox_key: String = spec[0]
	var default_key: String = spec[1]
	var default_val = steam.get(default_key)
	var origin: int = int(default_val) if default_val != null else 0

	var handle := 0
	if active_device >= 0:
		handle = steam.getControllerForGamepadIndex(active_device)
	if handle == 0:
		var connected: Array = steam.getConnectedControllers()
		if not connected.is_empty():
			handle = int(connected[0])
	if handle != 0 and not xbox_key.is_empty():
		var xbox_val = steam.get(xbox_key)
		if xbox_val != null:
			var resolved: int = steam.getActionOriginFromXboxOrigin(handle, int(xbox_val))
			if resolved != 0:
				origin = resolved
	return origin


func _load_origin_texture(origin: int) -> Texture2D:
	if origin == 0:
		return null
	var steam = SteamManager.steam
	var is_dark: bool = Profile.get_option("dark_mode")
	var style: int = steam.INPUT_GLYPH_STYLE_LIGHT if is_dark else steam.INPUT_GLYPH_STYLE_DARK
	var svg_path: String = steam.getGlyphSVGForActionOrigin(origin, style)
	if svg_path.is_empty() or not FileAccess.file_exists(svg_path):
		svg_path = steam.getGlyphSVGForActionOrigin(origin, steam.INPUT_GLYPH_STYLE_KNOCKOUT)
	if not svg_path.is_empty() and FileAccess.file_exists(svg_path):
		var svg_data := FileAccess.get_file_as_string(svg_path)
		if not svg_data.is_empty():
			var img := Image.new()
			if img.load_svg_from_string(svg_data, 4.0) == OK:
				return _crop_to_texture(img)
	var png_path: String = steam.getGlyphPNGForActionOrigin(origin, steam.INPUT_GLYPH_SIZE_LARGE, 0)
	if not png_path.is_empty() and FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			return _crop_to_texture(img)
	return null


static func _crop_to_texture(img: Image) -> ImageTexture:
	var used := img.get_used_rect()
	if used.has_area():
		img = img.get_region(used)
	return ImageTexture.create_from_image(img)


static func _contains_any(text: String, keywords: Array) -> bool:
	for keyword in keywords:
		if text.contains(keyword):
			return true
	return false
