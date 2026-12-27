class_name InviteLink
## Invite links for private rooms and Team Up parties.
##
## A link looks like https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34. It opens the
## web game straight into that room. On an Android phone with the RS Ludo app, the web
## page offers to open the room in the app instead, through rsludo://join/AB12CD34
## (the app's manifest gets that link from addons/rsludo_links).
##
## Sharing uses the phone's share sheet where there is one (Android app, phone
## browsers), WhatsApp when there is not, and always copies the invite as well.

## Project setting with the web game's address, used where the game does not run on the web.
const BASE_URL_SETTING := "rsludo/online/invite_url"
const DEFAULT_BASE_URL := "https://xtremrakib007.github.io/RsLUDO/"
## The app's own link: rsludo://join/<code>.
const APP_SCHEME := "rsludo"
const APP_HOST := "join"
## rsludo://signin brings the app back after signing in (see SignInWindow).
const SIGN_IN_HOST := "signin"
const QUERY_KEY := "join"
## Android Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY: reopened from Recents, so the
## link was already used.
const FLAG_LAUNCHED_FROM_HISTORY := 0x00100000


## A room or team code in the form the server uses, or "" when text is not one.
static func normalize_code(text: String) -> String:
	var code := text.strip_edges().to_upper()
	if code.length() != 8:
		return ""
	for i in code.length():
		var c := code.unicode_at(i)
		var letter := c >= 65 and c <= 90
		var digit := c >= 48 and c <= 57
		if not letter and not digit:
			return ""
	return code


## The room code in an invite link (web link or rsludo:// link) or a bare code,
## or "" when there is none.
static func code_from_link(text: String) -> String:
	var link := text.strip_edges()
	if link.is_empty():
		return ""
	var app_prefix := "%s://%s/" % [APP_SCHEME, APP_HOST]
	if link.to_lower().begins_with(app_prefix):
		var rest := link.substr(app_prefix.length())
		for stop in ["/", "?", "#"]:
			var at := rest.find(stop)
			if at >= 0:
				rest = rest.substr(0, at)
		return normalize_code(rest)
	var query_at := link.find("?")
	if query_at >= 0:
		var query := link.substr(query_at + 1)
		var hash_at := query.find("#")
		if hash_at >= 0:
			query = query.substr(0, hash_at)
		for pair in query.split("&", false):
			var parts := pair.split("=", true, 1)
			if parts.size() == 2 and parts[0].uri_decode().to_lower() == QUERY_KEY:
				return normalize_code(parts[1].uri_decode())
		return ""
	return normalize_code(link)


## The web game's address with no query or fragment, ending in "/" or a file name.
static func clean_base(base: String) -> String:
	var url := base.strip_edges()
	for stop in ["#", "?"]:
		var at := url.find(stop)
		if at >= 0:
			url = url.substr(0, at)
	if url.is_empty():
		url = DEFAULT_BASE_URL
	if not url.ends_with("/") and not url.get_file().contains("."):
		url += "/"
	return url


## The link that opens a room: the web game's address with ?join=<code>.
static func link_for(code: String, base: String = DEFAULT_BASE_URL) -> String:
	var clean := normalize_code(code)
	if clean.is_empty():
		return ""
	return "%s?%s=%s" % [clean_base(base), QUERY_KEY, clean]


## The app's own link for a room, which the Android app opens.
static func app_link_for(code: String) -> String:
	var clean := normalize_code(code)
	return "" if clean.is_empty() else "%s://%s/%s" % [APP_SCHEME, APP_HOST, clean]


## The invite text sent to a friend: the link, plus the code for typing by hand.
static func message_for(code: String, url: String, team_up: bool) -> String:
	var what := "be my Team Up partner in RS Ludo" if team_up else "play RS Ludo with me"
	return "Come %s! Tap to join: %s\nOr open Online Ludo and type the code %s under JOIN A FRIEND." % [what, url, normalize_code(code)]


## Opens WhatsApp (the app on phones, the website elsewhere) with the invite typed in.
static func whatsapp_url(text: String) -> String:
	return "https://wa.me/?text=" + text.uri_encode()


## The intent filter that lets the Android app open rsludo://join/<code> and rsludo://signin links.
static func android_intent_filter() -> String:
	return "\n".join([
		"            <intent-filter>",
		"                <action android:name=\"android.intent.action.VIEW\" />",
		"                <category android:name=\"android.intent.category.DEFAULT\" />",
		"                <category android:name=\"android.intent.category.BROWSABLE\" />",
		"                <data android:scheme=\"%s\" android:host=\"%s\" />" % [APP_SCHEME, APP_HOST],
		# rsludo://signin: the sign-in page hands the player back to the app.
		"                <data android:scheme=\"%s\" android:host=\"%s\" />" % [APP_SCHEME, SIGN_IN_HOST],
		"            </intent-filter>",
	])


# --- Platform glue (web page address, Android intent, share sheet) ------------

## Where invite links point: the page this web game runs on, else the project setting.
static func base_url() -> String:
	if OS.has_feature("web"):
		var page := str(JavaScriptBridge.eval("window.location.origin + window.location.pathname", true))
		if page.begins_with("http"):
			return clean_base(page)
	return clean_base(str(ProjectSettings.get_setting(BASE_URL_SETTING, DEFAULT_BASE_URL)))


## The link this copy of the game was opened with ("" when none): the web page's
## address, or the Android intent that started or resumed the app.
static func launch_link() -> String:
	if OS.has_feature("web"):
		return str(JavaScriptBridge.eval("window.location.href", true))
	if OS.get_name() == "Android":
		return _android_intent_link()
	return ""


## Takes ?join= off the web page's address, so reloading does not join again.
static func forget_web_link() -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval("""(function () {
		try {
			var url = new URL(window.location.href);
			if (!url.searchParams.has('join')) { return; }
			url.searchParams.delete('join');
			url.searchParams.delete('web');
			window.history.replaceState(null, '', url.pathname + url.search + url.hash);
		} catch (e) {}
	})();""", true)


static func _android_intent_link() -> String:
	if not Engine.has_singleton("AndroidRuntime"):
		return ""
	var activity: Variant = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity == null:
		return ""
	var intent: Variant = activity.getIntent()
	if intent == null or JavaClassWrapper.get_exception() != null:
		return ""
	if int(intent.getFlags()) & FLAG_LAUNCHED_FROM_HISTORY:
		return ""
	var data: Variant = intent.getDataString()
	return "" if data == null else str(data)


## Shares the invite text. Always copies it too. Returns how it went out:
## "sheet" (share sheet opened), "whatsapp" (WhatsApp opened) or "copied" (clipboard only).
static func share(text: String) -> String:
	DisplayServer.clipboard_set(text)
	if OS.has_feature("web"):
		var js := "(function (t) { if (navigator.share) { navigator.share({ text: t }).catch(function () {}); return 'sheet'; } return ''; })(%s)" % JSON.stringify(text)
		if str(JavaScriptBridge.eval(js, true)) == "sheet":
			return "sheet"
		if OS.has_feature("web_android") or OS.has_feature("web_ios"):
			OS.shell_open(whatsapp_url(text))
			return "whatsapp"
		return "copied"
	if OS.get_name() == "Android":
		if _android_share_sheet(text):
			return "sheet"
		OS.shell_open(whatsapp_url(text))
		return "whatsapp"
	if OS.get_name() == "iOS":
		OS.shell_open(whatsapp_url(text))
		return "whatsapp"
	return "copied"


## Opens Android's share sheet with the invite text. False when it could not.
static func _android_share_sheet(text: String) -> bool:
	if not Engine.has_singleton("AndroidRuntime"):
		return false
	var runtime: Object = Engine.get_singleton("AndroidRuntime")
	var activity: Variant = runtime.getActivity()
	if activity == null:
		return false
	var intent_class: Variant = JavaClassWrapper.wrap("android.content.Intent")
	if intent_class == null:
		return false
	var send: Variant = intent_class.Intent("android.intent.action.SEND")
	if send == null or JavaClassWrapper.get_exception() != null:
		return false
	send.setType("text/plain")
	send.putExtra("android.intent.extra.TEXT", text)
	var chooser: Variant = intent_class.createChooser(send, "Invite a friend")
	if chooser == null or JavaClassWrapper.get_exception() != null:
		return false
	var open := func() -> void: activity.startActivity(chooser)
	activity.runOnUiThread(runtime.createRunnableFromGodotCallable(open))
	return JavaClassWrapper.get_exception() == null
