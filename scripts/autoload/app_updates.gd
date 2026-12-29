extends Node
## Lets the hand-installed test APK tell the player about a newer test build and
## install it: checks the version file a few seconds after launch (and when the app
## comes back after an hour away), downloads the new APK on request, checks it and
## opens Android's installer. Only in the test APK ("sideload_updates" feature);
## the Play Store build updates through Google Play. See docs/TEST_APK_UPDATES.md.

signal changed

enum State { OFF, IDLE, CHECKING, AVAILABLE, DOWNLOADING, READY, FAILED }

const FEATURE := "sideload_updates"
const SETTING_URL := "rsludo/updates/manifest_url"
const SETTING_BUILD := "rsludo/updates/build"
const SETTING_SIGNER := "rsludo/updates/signer_sha256"
const DOWNLOAD_DIR := "user://updates"
const START_DELAY_S := 3.0
const RECHECK_MS := 60 * 60 * 1000
const CHECK_TIMEOUT_S := 20.0
const DOWNLOAD_TIMEOUT_S := 900.0

var state: int = State.OFF
## The newer build on offer: see UpdateCheck.parse. Empty when there is none.
var offer: Dictionary = {}
## Why the last check or download failed, in words for the player.
var error_text := ""
## "up_to_date", "available" or "failed" after a check finishes.
var last_result := ""
## The build the player said "Later" to; not offered again until the next launch.
var dismissed_build := 0
var current_build := 0
## Set once Android's installer was opened for the downloaded APK.
var installer_opened := false

var _manifest_url := ""
var _own_signer := ""
var _enabled_for_tests := false
var _check_request: HTTPRequest
var _download_request: HTTPRequest
var _last_check_ms := -RECHECK_MS
## The download that last passed its size and fingerprint check.
var _verified_key := ""


func _ready() -> void:
	current_build = int(ProjectSettings.get_setting(SETTING_BUILD, 0))
	_manifest_url = str(ProjectSettings.get_setting(SETTING_URL, ""))
	_own_signer = str(ProjectSettings.get_setting(SETTING_SIGNER, ""))
	if not supported():
		return
	state = State.IDLE
	remove_old_downloads()
	get_tree().create_timer(START_DELAY_S).timeout.connect(check)


## True in the test APK on Android, built by CI with a build number.
static func is_test_apk() -> bool:
	return OS.get_name() == "Android" and OS.has_feature(FEATURE)


func supported() -> bool:
	return (_enabled_for_tests or is_test_apk()) and current_build > 0 and _manifest_url.begins_with("https://")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and supported() and Time.get_ticks_msec() - _last_check_ms >= RECHECK_MS:
		check()


## Asks the version file whether a newer build is out. `asked` = the player pressed
## Check for updates, so a build they said Later to is offered again.
func check(asked: bool = false) -> void:
	if not supported() or state == State.CHECKING or state == State.DOWNLOADING:
		return
	if asked:
		dismissed_build = 0
	_last_check_ms = Time.get_ticks_msec()
	_set_state(State.CHECKING)
	_check_request = HTTPRequest.new()
	_check_request.timeout = CHECK_TIMEOUT_S
	add_child(_check_request)
	_check_request.request_completed.connect(_on_check_done)
	if _check_request.request(_manifest_url, PackedStringArray(["Cache-Control: no-cache"])) != OK:
		_on_check_done(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())


func _on_check_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_free_request(_check_request)
	_check_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		last_result = "failed"
		error_text = "Couldn't check for a new version. Check your internet and try again."
		_set_state(State.AVAILABLE if not offer.is_empty() else State.IDLE)
		return
	handle_manifest(body.get_string_from_utf8())


## Takes the version file's text and updates the state (public for tests).
func handle_manifest(text: String) -> void:
	var found := UpdateCheck.parse(text, _manifest_url)
	error_text = ""
	if not UpdateCheck.is_newer(found, current_build):
		offer = {}
		last_result = "up_to_date"
		_set_state(State.IDLE)
		return
	offer = found
	last_result = "available"
	_remove_other_downloads()
	_set_state(State.READY if downloaded_ok() else State.AVAILABLE)


## True when the popup should be up: a newer build the player hasn't put off.
func should_offer() -> bool:
	if offer.is_empty() or int(offer.build) == dismissed_build:
		return false
	return state in [State.AVAILABLE, State.DOWNLOADING, State.READY, State.FAILED]


## Android won't install an APK signed with another key over this one.
func needs_fresh_install() -> bool:
	return not offer.is_empty() and not UpdateCheck.signer_matches(offer, _own_signer)


## The player's "Later": stops a download and hides this build until the next launch.
func later() -> void:
	if state == State.DOWNLOADING:
		cancel_download()
	if not offer.is_empty():
		dismissed_build = int(offer.build)
	changed.emit()


func download() -> void:
	if offer.is_empty() or state == State.DOWNLOADING or needs_fresh_install():
		return
	if downloaded_ok():
		_set_state(State.READY)
		install()
		return
	DirAccess.make_dir_recursive_absolute(DOWNLOAD_DIR)
	installer_opened = false
	error_text = ""
	_download_request = HTTPRequest.new()
	_download_request.download_file = apk_path()
	_download_request.use_threads = true
	_download_request.timeout = DOWNLOAD_TIMEOUT_S
	add_child(_download_request)
	_download_request.request_completed.connect(_on_download_done)
	_set_state(State.DOWNLOADING)
	if _download_request.request(str(offer.apk_url)) != OK:
		_on_download_done(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())


func cancel_download() -> void:
	if _download_request != null:
		_download_request.cancel_request()
		_free_request(_download_request)
		_download_request = null
	DirAccess.remove_absolute(apk_path())
	_set_state(State.AVAILABLE if not offer.is_empty() else State.IDLE)


## Bytes downloaded so far and the APK's full size.
func progress() -> Vector2i:
	var total := int(offer.get("size", 0))
	if _download_request == null:
		return Vector2i(total if state == State.READY else 0, total)
	return Vector2i(_download_request.get_downloaded_bytes(), total)


func _on_download_done(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_free_request(_download_request)
	_download_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		DirAccess.remove_absolute(apk_path())
		error_text = "The download didn't finish. Check your internet and try again."
		_set_state(State.FAILED)
		return
	if not downloaded_ok():
		DirAccess.remove_absolute(apk_path())
		error_text = "The download was damaged, so it was deleted. Please try again."
		_set_state(State.FAILED)
		return
	_set_state(State.READY)
	install()


## True when the new APK is downloaded whole: right size and fingerprint.
func downloaded_ok() -> bool:
	if offer.is_empty():
		return false
	var path := apk_path()
	var key := "%s|%d|%s" % [path, int(offer.size), str(offer.sha256)]
	if _verified_key == key and FileAccess.file_exists(path):
		return true
	_verified_key = ""
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != int(offer.size):
		return false
	file.close()
	if FileAccess.get_sha256(path) != str(offer.sha256):
		return false
	_verified_key = key
	return true


func apk_path() -> String:
	return DOWNLOAD_DIR.path_join(UpdateCheck.apk_file_name(int(offer.get("build", 0))))


## Opens Android's installer for the downloaded APK. Godot hands Android a
## content:// address for files in the app's own storage.
func install() -> bool:
	if state != State.READY or not is_test_apk():
		return false
	var opened := OS.shell_open(ProjectSettings.globalize_path(apk_path())) == OK
	installer_opened = opened
	error_text = "" if opened else "Android's installer didn't open. Please try again."
	changed.emit()
	return opened


## Lets the browser download the newest test APK, so it is still there after RS Ludo is uninstalled.
func download_in_browser() -> void:
	var apk := str(offer.get("apk_url", ""))
	if not apk.is_empty():
		OS.shell_open(apk)


## 1 when Android already lets RS Ludo install updates, 0 when it will ask first,
## -1 when it can't be told (not Android, or the check failed).
func can_install_updates() -> int:
	if not Engine.has_singleton("AndroidRuntime"):
		return -1
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity == null:
		return -1
	var manager: Variant = activity.getPackageManager()
	if manager == null or JavaClassWrapper.get_exception() != null:
		return -1
	var allowed: Variant = manager.canRequestPackageInstalls()
	if JavaClassWrapper.get_exception() != null or typeof(allowed) != TYPE_BOOL:
		return -1
	return 1 if allowed else 0


## Deletes downloaded APKs for this build or older (already installed or replaced).
func remove_old_downloads() -> void:
	if not DirAccess.dir_exists_absolute(DOWNLOAD_DIR):
		return
	for file_name in DirAccess.get_files_at(DOWNLOAD_DIR):
		var build := UpdateCheck.build_from_file_name(file_name)
		if build > 0 and build <= current_build:
			DirAccess.remove_absolute(DOWNLOAD_DIR.path_join(file_name))


## Deletes downloads of builds other than the one on offer (replaced by a newer one).
func _remove_other_downloads() -> void:
	if not DirAccess.dir_exists_absolute(DOWNLOAD_DIR) or state == State.DOWNLOADING:
		return
	var keep := UpdateCheck.apk_file_name(int(offer.build))
	for file_name in DirAccess.get_files_at(DOWNLOAD_DIR):
		if file_name != keep and UpdateCheck.build_from_file_name(file_name) > 0:
			DirAccess.remove_absolute(DOWNLOAD_DIR.path_join(file_name))


func _set_state(value: int) -> void:
	state = value
	changed.emit()


func _free_request(request: HTTPRequest) -> void:
	if request != null and is_instance_valid(request):
		request.queue_free()


# --- Tests ------------------------------------------------------------------------

func configure_for_tests(build: int, manifest_url: String, own_signer: String = "") -> void:
	reset_for_tests()
	_enabled_for_tests = true
	current_build = build
	_manifest_url = manifest_url
	_own_signer = own_signer
	state = State.IDLE


func reset_for_tests() -> void:
	if _download_request != null:
		_download_request.cancel_request()
		_free_request(_download_request)
	if _check_request != null:
		_check_request.cancel_request()
		_free_request(_check_request)
	_download_request = null
	_check_request = null
	_enabled_for_tests = false
	current_build = int(ProjectSettings.get_setting(SETTING_BUILD, 0))
	_manifest_url = str(ProjectSettings.get_setting(SETTING_URL, ""))
	_own_signer = str(ProjectSettings.get_setting(SETTING_SIGNER, ""))
	offer = {}
	error_text = ""
	last_result = ""
	dismissed_build = 0
	installer_opened = false
	_verified_key = ""
	state = State.IDLE if supported() else State.OFF
