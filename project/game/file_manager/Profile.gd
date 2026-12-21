extends Node

signal dark_mode_toggled(status: bool)
signal line_info_changed()
signal palette_changed()
signal show_timer_changed(status: bool)
signal allow_mistakes_changed(status: bool)
signal progress_on_unkown_changed(status: bool)
signal show_bubbles_changed(on: bool)
signal bigger_hints_changed(on: bool)
signal daily_notification_changed(on: bool)
signal unlock_everything_changed(on: bool)
signal thick_walls_mode_toggled(on: bool)
signal cell_hint_info_changed()
signal hide_unknown_changed(on: bool)
signal show_grid_preview_changed(on: bool)
signal invert_mouse_changed(on: bool)

const LANGUAGES = [
	"",
	"en",
	"pt_BR",
]

enum LineInfo {
	None,
	ShowMissing,
	ShowCurrent,
}
enum CellHintInfo {
	ShowTotal,
	ShowRemaining,
}
const MOBILE_MASTER_VOLUME = 0.7

var VERSION: String = ProjectSettings.get_setting("application/config/version")
const SHOW_VERSION := true

enum DailyStatus {
	NotUnlocked,
	Disabled,
	Enabled,
}

var options = {
	"master_volume": 0.25,
	"bgm_volume": 1.0,
	"sfx_volume": 1.0,
	"fullscreen": true,
	"window_position": Vector2i(-1, -1),
	"window_size": Vector2i(-1, -1),
	"window_screen": 0,
	"highlight_grid": not ProjectSettings.get_setting("liquidum/is_mobile"),
	"highlight_cellhint": true,
	"show_grid_preview": true,
	"locale": 0,
	"dark_mode": false,
	"blue_filter": 0,
	"drag_content": true,
	"invert_mouse": false,
	"line_info": LineInfo.None,
	"cell_hint_info": CellHintInfo.ShowTotal,
	"vsync": int(DisplayServer.VSYNC_ENABLED) if not Global.is_mobile else int(DisplayServer.VSYNC_DISABLED),
	"show_timer": true,
	"allow_mistakes": false,
	"highlight_finished_row_col": true,
	"highlight_finished_cell_hint": false,
	"progress_on_unknown": false,
	"show_bubbles": true,
	"bigger_hints_font": false,
	"daily_notification": int(DailyStatus.NotUnlocked),
	"unlock_everything": false,
	"thicker_walls": false,
	"skip_animations": false,
	"palette": 0, #PaletteShader.Palette.None
	"leaderboard_visible": true,
	"hide_unknown": true,
	# Android only
	"deadline_for_next_review_request": Time.get_unix_time_from_system() + randf() * 14 * 24 * 60 * 60,
}
var dlc_info := {}
var _dlc_info_dirty := false

const STEAM_LANGUAGES := {
	brazilian = "pt_BR",
	english = "en",
}


func _ready():
	dark_mode_toggled.connect(_on_dark_mode_toggled)
	dark_mode_toggled.connect(CursorManager._dark_mode_toggled)


func update_translation() -> void:
	var l_idx: int = get_option("locale")
	var locale: String
	if l_idx == 0:
		if SteamManager.enabled:
			locale = STEAM_LANGUAGES.get(SteamManager.steam.getCurrentGameLanguage(), OS.get_locale())
		else:
			locale = OS.get_locale()
	else:
		locale = LANGUAGES[l_idx]
	TranslationServer.set_locale(locale)


func get_save_data() -> Dictionary:
	var data = {
		"time": Time.get_datetime_dict_from_system(),
		"version": VERSION,
		"options": options,
		"dlc_info": dlc_info,
	}
	return data


func get_vec2i(key: String) -> Vector2i:
	var val = get_option(key)
	if val is String:
		return str_to_var("Vector2i" + val)
	return val

func get_override() -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "window/size/mode", DisplayServer.WINDOW_MODE_FULLSCREEN if options.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	cfg.set_value("display", "window/size/initial_screen", int(options.window_screen))
	cfg.set_value("display", "window/size/initial_position_type", 2 if options.fullscreen else 0)
	if not options.fullscreen:
		var pos := get_vec2i("window_position")
		if pos != Vector2i(-1, -1):
			cfg.set_value("display", "window/size/initial_position", pos)
		var wsize := get_vec2i("window_size")
		if wsize != Vector2i(-1, -1):
			cfg.set_value("display", "window/size/window_width_override", wsize.x)
			cfg.set_value("display", "window/size/window_height_override", wsize.y)
	cfg.set_value("display", "window/vsync/vsync_mode", int(options.vsync))
	return cfg

func version_to_array(version: String) -> Array[int]:
	var arr: Array[int] = []
	for s in version.split(".", false, 3):
		arr.append(int(s))
	return arr

func version_less(v1: String, v2: String) -> bool:
	return version_to_array(v1) < version_to_array(v2)

func set_save_data(data):
	var migrated: bool = data.version != VERSION
	if migrated:
		#Handle version diff here.
		push_warning("Updating profile save from version %s to %s" % [data.version, VERSION])
		if version_less(data.version, "1.0.9"):
			if Global.is_mobile:
				data.options.vsync = int(DisplayServer.VSYNC_DISABLED)
		#(●◡●)
	
	set_data(data, "options", options)
	_load_dlc_info(data)
	
	if Global.is_mobile:
		AudioManager.set_bus_volume(AudioManager.MASTER_BUS, MOBILE_MASTER_VOLUME)
	else:
		AudioManager.set_bus_volume(AudioManager.MASTER_BUS, options.master_volume)
	AudioManager.set_bus_volume(AudioManager.BGM_BUS, options.bgm_volume)
	AudioManager.set_bus_volume(AudioManager.SFX_BUS, options.sfx_volume)
	
	# Every one of these is checked first because the engine has already applied
	# them at boot from custom_settings.cfg, and setting the vsync mode again
	# rebuilds the Vulkan swap chain for nothing.
	if DisplayServer.window_get_vsync_mode() != int(options.vsync):
		DisplayServer.window_set_vsync_mode(int(options.vsync))
	var window := get_window()
	if not SteamManager.is_steam_deck():
		var screen := int(options.window_screen)
		var screen_exists := screen >= 0 and screen < DisplayServer.get_screen_count()
		if screen_exists and window.current_screen != screen:
			window.current_screen = screen
		if Global.is_fullscreen() != options.fullscreen:
			Global.toggle_fullscreen()
		if not options.fullscreen:
			var wpos := get_vec2i("window_position")
			if wpos != Vector2i(-1, -1) and window.position != wpos:
				window.position = wpos
			var wsize := get_vec2i("window_size")
			if wsize != Vector2i(-1, -1) and window.size != wsize:
				window.size = wsize
	else:
		window.mode = Window.MODE_WINDOWED
		window.current_screen = 0
		window.size = Vector2i(1280, 800)
		window.position = Vector2i(0, 0)

	update_translation()
	dark_mode_toggled.emit(options.dark_mode)
	show_bubbles_changed.emit(options.show_bubbles)
	palette_changed.emit()
	BlueFilter.set_value(float(options.blue_filter)/100.0)

	# Only get_save_data writes the version, so without this the migration above
	# runs again, and warns again, on every launch.
	if migrated:
		FileManager.save_profile()

func set_data(data, idx, default_values, ignore_deprecated := false):
	if not data.has(idx):
		return
	
	#Update received data with missing default values
	for key in default_values.keys():
		if not data[idx].has(key):
			data[idx][key] = default_values[key]
			push_warning("Adding new profile entry '" + str(key) + str("' for " + str(idx)))
		elif typeof(default_values[key]) == TYPE_DICTIONARY:
			set_data(data[idx], key, default_values[key])
			
	for key in data[idx].keys():
		#Ignore deprecated values
		if default_values.has(key):
			default_values[key] = data[idx][key]
		elif not ignore_deprecated:
			data[idx].erase(key)
			push_warning("Removing deprecated value '" + str(key) + str("' for " + str(idx)))


func get_option(opt_name):
	assert(options.has(opt_name), "Not a valid option: " + str(opt_name))
	return options[opt_name]


func set_option(opt_name: String, value, should_save := false):
	assert(options.has(opt_name),"Not a valid option: " + str(opt_name))
	options[opt_name] = value
	if should_save:
		FileManager.save_profile()


func section_is_new(section: int) -> bool:
	var key := str(section)
	if not dlc_info.has(key):
		dlc_info[key] = {"new": true}
		_dlc_info_dirty = true
	if dlc_info[key].new and ExtraLevelLister.count_completed_section_levels(section) > 0:
		dlc_info[key] = {"new": false}
		_dlc_info_dirty = true
	return dlc_info[key].new


func mark_section_seen(section: int) -> void:
	var key := str(section)
	if dlc_info.has(key) and not dlc_info[key].new:
		return
	dlc_info[key] = {"new": false}
	_dlc_info_dirty = true
	save_dlc_info()


func save_dlc_info() -> void:
	if _dlc_info_dirty:
		_dlc_info_dirty = false
		FileManager.save_profile()


# Loaded manually because section keys are dynamic (set_data() strips unknown keys).
func _load_dlc_info(data) -> void:
	dlc_info = {}
	if not data.has("dlc_info") or typeof(data.dlc_info) != TYPE_DICTIONARY:
		return
	for key in data.dlc_info:
		var entry = data.dlc_info[key]
		if typeof(entry) == TYPE_DICTIONARY and entry.has("new"):
			dlc_info[str(key)] = {"new": bool(entry.new)}

func _on_dark_mode_toggled(is_dark):
	ProjectSettings.set_setting("gui/theme/custom", Global.get_theme(is_dark))
