extends "res://tests/test_case.gd"
## Test APK self-update: reading the version file, the offer / later / download
## states, checking a downloaded file, the popup, and that only the test APK can
## install updates (never the Play Store build).

const MANIFEST_URL := "https://github.com/xtremrakib007/RsLUDO/releases/download/android-test/latest.json"
const SIGNER := "1111111111111111111111111111111111111111111111111111111111111111"
const OTHER_SIGNER := "2222222222222222222222222222222222222222222222222222222222222222"


func _manifest(build: int, extra: Dictionary = {}) -> String:
	var data := {
		"build": build,
		"version": "0.2.0",
		"apk_url": "https://github.com/xtremrakib007/RsLUDO/releases/download/android-test/RsLUDO-test-%d.apk" % build,
		"size": 1234,
		"sha256": "ab".repeat(32),
		"signer_sha256": SIGNER,
		"page_url": "https://github.com/xtremrakib007/RsLUDO/releases/tag/android-test",
	}
	data.merge(extra, true)
	return JSON.stringify(data)


func _after() -> void:
	AppUpdates.reset_for_tests()


func test_parse_reads_a_good_version_file() -> void:
	var offer := UpdateCheck.parse(_manifest(150), MANIFEST_URL)
	assert_eq(offer.get("build"), 150, "build")
	assert_eq(offer.get("size"), 1234, "size")
	assert_eq(offer.get("sha256"), "ab".repeat(32), "fingerprint")
	assert_eq(offer.get("signer_sha256"), SIGNER, "signer")
	assert_true(str(offer.get("page_url")).ends_with("/releases/tag/android-test"), "download page kept")
	# GitHub names are not case sensitive.
	var lower := UpdateCheck.parse(_manifest(150, {"apk_url": "https://github.com/xtremrakib007/rsludo/releases/download/android-test/RsLUDO-test-150.apk"}), MANIFEST_URL)
	assert_false(lower.is_empty(), "same repository in other letter case")


func test_parse_refuses_files_from_elsewhere_or_broken() -> void:
	var bad := [
		_manifest(150, {"apk_url": "https://example.com/RsLUDO-test-150.apk"}),
		_manifest(150, {"apk_url": "https://github.com/someone/else/releases/download/x/RsLUDO-test-150.apk"}),
		_manifest(150, {"apk_url": "http://github.com/xtremrakib007/RsLUDO/releases/download/android-test/a.apk"}),
		_manifest(150, {"apk_url": "https://github.com/xtremrakib007/RsLUDO/releases/download/android-test/../x.apk"}),
		_manifest(150, {"apk_url": "https://github.com/xtremrakib007/RsLUDO/releases/download/android-test/notes.txt"}),
		_manifest(150, {"sha256": "not-a-fingerprint"}),
		_manifest(150, {"size": 0}),
		_manifest(0),
		_manifest(150, {"build": 150.5}),
		"not json",
		"[1, 2]",
	]
	for text in bad:
		assert_true(UpdateCheck.parse(text, MANIFEST_URL).is_empty(), "refused: %s" % text.left(120))
	var bad_page := UpdateCheck.parse(_manifest(150, {"page_url": "https://example.com/get-it"}), MANIFEST_URL)
	assert_false(bad_page.is_empty(), "offer still fine")
	assert_eq(bad_page.get("page_url"), "", "a page elsewhere is dropped")


func test_newer_and_signing_key() -> void:
	var offer := UpdateCheck.parse(_manifest(150), MANIFEST_URL)
	assert_true(UpdateCheck.is_newer(offer, 149), "newer build")
	assert_false(UpdateCheck.is_newer(offer, 150), "same build")
	assert_false(UpdateCheck.is_newer({}, 1), "no offer")
	assert_true(UpdateCheck.signer_matches(offer, SIGNER), "same key")
	assert_true(UpdateCheck.signer_matches(offer, SIGNER.to_upper()), "key letter case")
	assert_true(UpdateCheck.signer_matches(offer, ""), "own key unknown")
	assert_false(UpdateCheck.signer_matches(offer, OTHER_SIGNER), "another key")
	assert_eq(UpdateCheck.build_from_file_name("RsLUDO-test-150.apk"), 150, "file name")
	assert_eq(UpdateCheck.build_from_file_name("other.apk"), 0, "other file")
	assert_eq(UpdateCheck.megabytes(69206016), "66 MB", "size in words")
	assert_eq(UpdateCheck.progress_text(34603008, 69206016), "Downloading... 33 MB of 66 MB", "progress words")


func test_off_outside_the_test_apk() -> void:
	AppUpdates.reset_for_tests()
	assert_false(AppUpdates.supported(), "no checks on desktop, web or unnumbered builds")
	assert_eq(AppUpdates.state, AppUpdates.State.OFF, "off")
	AppUpdates.check()
	assert_eq(AppUpdates.state, AppUpdates.State.OFF, "check does nothing")
	assert_false(AppUpdates.should_offer(), "nothing offered")


func test_offer_later_and_up_to_date() -> void:
	AppUpdates.configure_for_tests(120, MANIFEST_URL, SIGNER)
	AppUpdates.handle_manifest(_manifest(120))
	assert_eq(AppUpdates.last_result, "up_to_date", "same build is up to date")
	assert_false(AppUpdates.should_offer(), "nothing to offer")
	AppUpdates.handle_manifest(_manifest(130))
	assert_eq(AppUpdates.state, AppUpdates.State.AVAILABLE, "newer build offered")
	assert_true(AppUpdates.should_offer(), "popup wanted")
	assert_false(AppUpdates.needs_fresh_install(), "same key installs over")
	AppUpdates.later()
	assert_false(AppUpdates.should_offer(), "Later hides this build")
	AppUpdates.handle_manifest(_manifest(131))
	assert_true(AppUpdates.should_offer(), "an even newer build is offered again")
	AppUpdates.handle_manifest(_manifest(132, {"signer_sha256": OTHER_SIGNER}))
	assert_true(AppUpdates.needs_fresh_install(), "another key needs a fresh install")
	AppUpdates.download()
	assert_eq(AppUpdates.state, AppUpdates.State.AVAILABLE, "no download that Android would refuse")
	_after()


func test_downloaded_file_is_checked() -> void:
	AppUpdates.configure_for_tests(120, MANIFEST_URL, SIGNER)
	var bytes := "RS Ludo test APK stand-in".to_utf8_buffer()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var sha := ctx.finish().hex_encode()
	AppUpdates.handle_manifest(_manifest(140, {"size": bytes.size(), "sha256": sha}))
	assert_false(AppUpdates.downloaded_ok(), "nothing downloaded yet")
	DirAccess.make_dir_recursive_absolute(AppUpdates.DOWNLOAD_DIR)
	var file := FileAccess.open(AppUpdates.apk_path(), FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	assert_true(AppUpdates.downloaded_ok(), "whole file accepted")
	# Found already downloaded on the next check: straight to Install.
	AppUpdates.handle_manifest(_manifest(140, {"size": bytes.size(), "sha256": sha}))
	assert_eq(AppUpdates.state, AppUpdates.State.READY, "ready to install")
	assert_eq(AppUpdates.progress(), Vector2i(bytes.size(), bytes.size()), "progress full")
	assert_false(AppUpdates.install(), "the installer only opens on Android")
	AppUpdates.handle_manifest(_manifest(140, {"size": bytes.size(), "sha256": "cd".repeat(32)}))
	assert_false(AppUpdates.downloaded_ok(), "damaged file refused")
	# Once build 140 is installed, its download is cleared away.
	AppUpdates.configure_for_tests(140, MANIFEST_URL, SIGNER)
	AppUpdates.remove_old_downloads()
	assert_false(FileAccess.file_exists(AppUpdates.DOWNLOAD_DIR.path_join("RsLUDO-test-140.apk")), "old download removed")
	_after()


func test_popup_follows_the_steps() -> void:
	AppUpdates.configure_for_tests(120, MANIFEST_URL, SIGNER)
	AppUpdates.handle_manifest(_manifest(125))
	var host := Control.new()
	host.size = Vector2(720, 1280)
	tree.root.add_child(host)
	var popup := UpdatePopup.new()
	host.add_child(popup)
	await tree.process_frame
	assert_not_null(popup.find_child("Update", true, false), "Update button")
	assert_not_null(popup.find_child("Later", true, false), "Later button")
	var words := _all_text(popup)
	assert_true(words.contains("build 125") and words.contains("build 120"), "says both builds")
	assert_true(words.contains("Install"), "explains Android's Install step")
	AppUpdates.state = AppUpdates.State.FAILED
	AppUpdates.error_text = "The download didn't finish. Check your internet and try again."
	AppUpdates.changed.emit()
	await tree.process_frame
	assert_true(_all_text(popup).contains("didn't finish"), "shows the failure")
	AppUpdates.handle_manifest(_manifest(126, {"signer_sha256": OTHER_SIGNER}))
	await tree.process_frame
	assert_not_null(popup.find_child("OpenPage", true, false), "fresh install sends to the download page")
	assert_null_node(popup.find_child("Update", true, false), "no Update that would fail")
	var closed := [false]
	popup.closed.connect(func() -> void: closed[0] = true)
	popup.dismiss()
	await tree.process_frame
	assert_true(closed[0], "Later closes it")
	assert_false(AppUpdates.should_offer(), "and puts that build off")
	host.queue_free()
	_after()


func test_only_the_test_apk_can_install_updates() -> void:
	var presets := ConfigFile.new()
	assert_eq(presets.load("res://export_presets.cfg"), OK, "presets load")
	var names := {}
	for i in range(3):
		names[str(presets.get_value("preset.%d" % i, "name", ""))] = i
	var test_apk := int(names.get("Android", -1))
	var play := int(names.get("Android Release", -1))
	assert_true(test_apk >= 0 and play >= 0, "both Android presets found")
	assert_true(str(presets.get_value("preset.%d" % test_apk, "custom_features", "")).contains(AppUpdates.FEATURE), "test APK has the update feature")
	assert_true(_has_install_permission(presets, test_apk), "test APK may open the installer")
	assert_false(str(presets.get_value("preset.%d" % play, "custom_features", "")).contains(AppUpdates.FEATURE), "Play build never checks for APKs")
	assert_false(_has_install_permission(presets, play), "Play build has no install permission")


func _has_install_permission(presets: ConfigFile, index: int) -> bool:
	var section := "preset.%d.options" % index
	var custom: Variant = presets.get_value(section, "permissions/custom_permissions", PackedStringArray())
	var listed := typeof(custom) == TYPE_PACKED_STRING_ARRAY and (custom as PackedStringArray).has("android.permission.REQUEST_INSTALL_PACKAGES")
	return listed or bool(presets.get_value(section, "permissions/request_install_packages", false))


func assert_null_node(value: Variant, message: String) -> void:
	assert_true(value == null, message)


func _all_text(node: Node) -> String:
	var parts := PackedStringArray()
	for child in node.find_children("*", "Label", true, false):
		if not child.is_queued_for_deletion():
			parts.append((child as Label).text)
	for child in node.find_children("*", "Button", true, false):
		if not child.is_queued_for_deletion():
			parts.append((child as Button).text)
	return " ".join(parts)
