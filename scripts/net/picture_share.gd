class_name PictureShare
extends RefCounted
## Hands a picture to the phone's share sheet (WhatsApp, Facebook and so on).
##
## The Android app does it through the RsLudoShare plugin (in addons/rsludo_ads), the web
## game through the browser. Where neither can, the picture is saved instead.
## Nothing is uploaded: the player picks where it goes.

const PLUGIN_NAME := "RsLudoShare"
const FILE_NAME := "rs-ludo-win.png"

## The Android side (tests put a stand-in here).
static var plugin: Object = null


## Returns how it went out: "sheet", "saved" (to the Pictures folder or as a download),
## "text" (this app can only share words) or "" when nothing worked.
static func share(png: PackedByteArray, text: String) -> String:
	if png.is_empty():
		return ""
	if plugin == null and Engine.has_singleton(PLUGIN_NAME):
		plugin = Engine.get_singleton(PLUGIN_NAME)
	if plugin != null and bool(plugin.call("sharePicture", png, text, "Share your win")):
		return "sheet"
	if OS.has_feature("web"):
		if str(JavaScriptBridge.eval(web_script(png, text), true)) == "sheet":
			return "sheet"
		JavaScriptBridge.download_buffer(png, FILE_NAME, "image/png")
		DisplayServer.clipboard_set(text)
		return "saved"
	if OS.get_name() in ["Android", "iOS"]:
		return "text" if InviteLink.share(text) != "" else ""
	var folder := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	var file := FileAccess.open(folder.path_join(FILE_NAME), FileAccess.WRITE) if folder != "" else null
	if file == null:
		return ""
	file.store_buffer(png)
	file.close()
	DisplayServer.clipboard_set(text)
	return "saved"


## Opens the browser's share sheet with the picture; answers '' where it cannot.
static func web_script(png: PackedByteArray, text: String) -> String:
	return """(function (data, t) {
		try {
			var raw = atob(data), bytes = new Uint8Array(raw.length);
			for (var i = 0; i < raw.length; i++) { bytes[i] = raw.charCodeAt(i); }
			var give = { files: [new File([bytes], '%s', { type: 'image/png' })], text: t };
			if (!navigator.share || !navigator.canShare || !navigator.canShare(give)) { return ''; }
			navigator.share(give).catch(function () {});
			return 'sheet';
		} catch (e) { return ''; }
	})(%s, %s)""" % [FILE_NAME, JSON.stringify(Marshalls.raw_to_base64(png)), JSON.stringify(text)]
