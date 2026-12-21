extends Node

signal overlay_toggled(on: bool)
signal input_devices_changed()

var enabled := true
var input_enabled := false
const APP_ID := 2716690
var steam := Steam
# This is used to globally wipe stats if necessary. Use with care.
const STATS_VERSION := 1
var cached_lds := {}

var ld_mutex := DumbMutex.new()

func _init() -> void:
	if Engine.has_singleton("Steam"):
		steam = Engine.get_singleton("Steam")
	else:
		enabled = false
		print("Steam is not available.")

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if enabled:
		OS.set_environment("SteamAppId", str(APP_ID))
		OS.set_environment("SteamGameId", str(APP_ID))
		var res = SteamManager.steam.steamInit()
		print("Steam init: %s" % res)
		if not res:
			print("Steam running: %s" % SteamManager.steam.isSteamRunning())
			enabled = false
	if not enabled:
		set_process(false)
		set_process_input(false)
		return
	Global.is_demo = not steam.isSubscribedApp(2716690) or ProjectSettings.get_setting("liquidum/force_demo")
	SteamManager.steam.dlc_installed.connect(_on_dlc_installed)
	SteamManager.steam.overlay_toggled.connect(_on_overlay_toggled)
	# False mobile on computer
	if Global.is_mobile:
		enabled = false
	else:
		input_enabled = steam.inputInit(false)
		if input_enabled:
			steam.enableDeviceCallbacks()
			steam.input_device_connected.connect(_on_input_device_event)
			steam.input_device_disconnected.connect(_on_input_device_event)
			steam.input_configuration_loaded.connect(_on_input_config_loaded)
			steam.input_gamepad_slot_change.connect(_on_input_gamepad_slot_change)
		if STATS_VERSION != SteamManager.steam.getStatInt("version"):
			print("Resetting all stats!")
			SteamManager.steam.resetAllStats(false)
			SteamManager.steam.setStatInt("version", STATS_VERSION)
			SteamManager.steam.storeStats()
			await SteamManager.steam.user_stats_stored
		await StatsTracker.instance().update_campaign_stats()
		await UserData.current().save_stats()

func store_stats() -> void:
	if not SteamManager.enabled:
		return
	print("Storing steam stats")
	SteamManager.steam.storeStats()

func _notification(what: int) -> void:
	if not enabled:
		return
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		store_stats()
		if input_enabled:
			SteamManager.steam.inputShutdown()
			input_enabled = false
		SteamManager.steam.steamShutdown()


func _process(_dt: float) -> void:
	SteamManager.steam.run_callbacks()

class UploadResult:
	var id: int
	var success: bool
	func _init(id_: int, success_: bool) -> void:
		id = id_
		success = success_

var uploading := false

func upload_ugc_item(id: int, title: String, description: String, dir: String, preview_file: String, tags: Array[String]) -> UploadResult:
	if uploading:
		return UploadResult.new(id, false)
	UploadingToWorkshop.start()
	dir = ProjectSettings.globalize_path(dir)
	preview_file = ProjectSettings.globalize_path(preview_file)
	uploading = true
	if id == -1:
		id = await _create_item_id()
	var success := false
	if id != -1:
		success = await _upload_item(id, title, description, dir, preview_file, tags)
	uploading = false
	UploadingToWorkshop.stop()
	return UploadResult.new(id, success)

func _create_item_id() -> int:
	SteamManager.steam.createItem(SteamManager.APP_ID, SteamManager.steam.WORKSHOP_FILE_TYPE_COMMUNITY)
	var ret: Array = await SteamManager.steam.item_created
	var res: int = ret[0]
	var id: int = ret[1]
	var needs_tos: bool = ret[2]
	if res != SteamManager.steam.RESULT_OK:
		push_error("Failed to create item: %s" % res)
		return -1
	print("Successfully created item %d" % id)
	if needs_tos:
		SteamManager.steam.activateGameOverlayToWebPage("steam://url/CommunityFilePage/%d" % id)
	return id

func _upload_item(id: int, title: String, description: String, dir: String, preview_file: String, tags: Array[String]) -> bool:
	var update_id: int = SteamManager.steam.startItemUpdate(SteamManager.APP_ID, id)
	SteamManager.steam.setItemContent(update_id, dir)
	SteamManager.steam.setItemTitle(update_id, title)
	SteamManager.steam.setItemDescription(update_id, description)
	SteamManager.steam.setItemPreview(update_id, preview_file)
	SteamManager.steam.setItemTags(update_id, tags)
	SteamManager.steam.setItemVisibility(update_id, SteamManager.steam.REMOTE_STORAGE_PUBLISHED_VISIBILITY_PUBLIC)
	SteamManager.steam.submitItemUpdate(update_id, Time.get_datetime_string_from_system(true, true))
	UploadingToWorkshop.update_handle = update_id
	var ret: Array = await SteamManager.steam.item_updated
	var res: int = ret[0]
	var needs_tos: bool = ret[1]
	if res != SteamManager.steam.RESULT_OK:
		push_error("Failed to upload item: %s" % res)
		return false
	if needs_tos:
		SteamManager.steam.activateGameOverlayToWebPage("steam://url/CommunityFilePage/%d" % id)
	print("Successfuly updated item %d" % id)
	return true

func _on_dlc_installed(app_id: int) -> void:
	print("Installed DLC %d" % [app_id])

func _on_overlay_toggled(on: bool, _user_initiated: bool, _app_id: int) -> void:
	overlay_toggled.emit(on)

func _on_input_device_event(_input_handle: int) -> void:
	input_devices_changed.emit()

func _on_input_config_loaded(_app_id: int, _device_handle: int, _config_data: Variant) -> void:
	input_devices_changed.emit()

func _on_input_gamepad_slot_change(_app_id: int, _device_handle: int, _device_type: int, _old_slot: int, _new_slot: int) -> void:
	input_devices_changed.emit()

# Safe to call even if Steam is disabled
func overlay_or_browser(url: String) -> void:
	if not enabled or not steam.isOverlayEnabled():
		OS.shell_open(url)
	else:
		steam.activateGameOverlayToWebPage(url)

func get_or_create_leaderboard(l_name: String, sort_method: int, display_method: int) -> int:
	if not enabled or l_name.is_empty():
		return -1
	if not cached_lds.has(l_name):
		await ld_mutex.lock()
		print("find or create: %s asc %s" % [l_name, sort_method == steam.LEADERBOARD_SORT_METHOD_ASCENDING])
		steam.findOrCreateLeaderboard(l_name, sort_method, display_method)
		var ret: Array = await steam.leaderboard_find_result
		ld_mutex.unlock()
		if not ret[1]:
			push_warning("Leaderboard not found: %s" % [l_name])
			return -1
		print("Found: %d" % [ret[0]])
		cached_lds[l_name] = ret[0]
	return cached_lds[l_name]

func upload_leaderboard_score(l_id: int, score: int, keep_best: bool, details: LeaderboardDetails) -> void:
	# ALWAYS need to specify ld
	if l_id <= 0 or not enabled:
		return
	await ld_mutex.lock()
	steam.uploadLeaderboardScore(score, keep_best, LeaderboardDetails.to_arr(details), l_id)
	var ret: Array = await steam.leaderboard_score_uploaded
	ld_mutex.unlock()
	if not ret[0]:
		push_warning("Failed to upload leaderboard entry for %d" % [l_id])
	else:
		print("Did upload to leaderboard %d" % [l_id])

func is_steam_deck() -> bool:
	return enabled and steam.isRunningOnSteamHardware() and steam.getSteamHardwareDefaultConfig() == steam.SteamHardwareDefaultConfig.STEAM_HARDWARE_DEFAULT_CONFIG_STEAM_DECK
