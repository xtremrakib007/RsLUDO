class_name UpdateCheck
extends RefCounted
## The pure part of the test APK's self-update: reading the version file
## (latest.json) that the Android workflow publishes with each test build on
## GitHub, and deciding whether it offers a newer build. See docs/TEST_APK_UPDATES.md.

const RELEASES_MARK := "/releases/download/"
const GITHUB := "https://github.com/"


## Returns a clean offer from the version file's text, or {} when it can't be used.
## The APK must be in the same GitHub repository's releases as the version file.
static func parse(text: String, manifest_url: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		return {}
	var build := _whole_number(data.get("build", 0))
	var size := _whole_number(data.get("size", 0))
	var apk_url := str(data.get("apk_url", ""))
	var sha := str(data.get("sha256", "")).strip_edges().to_lower()
	if build <= 0 or size <= 0 or not is_sha256(sha) or not same_release_place(apk_url, manifest_url):
		return {}
	var signer := str(data.get("signer_sha256", "")).strip_edges().to_lower().replace(":", "")
	if not is_sha256(signer):
		signer = ""
	var page := str(data.get("page_url", ""))
	var base := repo_base(manifest_url)
	if not page.to_lower().begins_with(base + "/releases") or not _plain_url(page):
		page = ""
	return {
		"build": build,
		"version": str(data.get("version", "")).left(20),
		"apk_url": apk_url,
		"size": size,
		"sha256": sha,
		"signer_sha256": signer,
		"page_url": page,
	}


## "https://github.com/owner/repo" (lower case) for a release download address, else "".
static func repo_base(url: String) -> String:
	var lower := url.to_lower()
	if not lower.begins_with(GITHUB):
		return ""
	var at := lower.find(RELEASES_MARK)
	if at <= GITHUB.length():
		return ""
	var base := lower.left(at)
	if base.trim_prefix(GITHUB).count("/") != 1:
		return ""
	return base


## True when the APK address is a release download in the version file's own repository.
static func same_release_place(apk_url: String, manifest_url: String) -> bool:
	var base := repo_base(manifest_url)
	if base.is_empty() or not _plain_url(apk_url):
		return false
	var lower := apk_url.to_lower()
	return lower.begins_with(base + RELEASES_MARK) and lower.ends_with(".apk")


static func is_newer(offer: Dictionary, current_build: int) -> bool:
	return not offer.is_empty() and int(offer.get("build", 0)) > current_build


## False only when both sides know their signing key and the keys differ: Android
## then refuses to install the new APK over the old one.
static func signer_matches(offer: Dictionary, own_signer: String) -> bool:
	var theirs := str(offer.get("signer_sha256", ""))
	var mine := own_signer.strip_edges().to_lower().replace(":", "")
	return theirs.is_empty() or mine.is_empty() or theirs == mine


static func is_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for c in value:
		if not "0123456789abcdef".contains(c):
			return false
	return true


static func apk_file_name(build: int) -> String:
	return "RsLUDO-test-%d.apk" % build


## The build number in a downloaded file's name, or 0.
static func build_from_file_name(file_name: String) -> int:
	if not file_name.begins_with("RsLUDO-test-") or not file_name.ends_with(".apk"):
		return 0
	var middle := file_name.trim_prefix("RsLUDO-test-").trim_suffix(".apk")
	return int(middle) if middle.is_valid_int() else 0


## "66 MB", or "0.8 MB" for small files.
static func megabytes(bytes: int) -> String:
	var mb := bytes / 1048576.0
	return ("%.1f MB" % mb) if mb < 10.0 else ("%d MB" % roundi(mb))


static func progress_text(done: int, total: int) -> String:
	if total <= 0:
		return "Downloading..."
	return "Downloading... %s of %s" % [megabytes(mini(done, total)), megabytes(total)]


static func _whole_number(value: Variant) -> int:
	if typeof(value) == TYPE_INT:
		return value
	if typeof(value) == TYPE_FLOAT and is_equal_approx(value, roundf(value)):
		return int(value)
	return 0


static func _plain_url(url: String) -> bool:
	return url.begins_with("https://") and not url.contains("..") and not url.contains(" ") \
		and not url.contains("\"") and not url.contains("\\") and not url.contains("@")
