class_name SignInWindow
## Shows the server's sign-in page as a pop-up over the game instead of a separate browser.
##
## - Web: a small window opened the moment the player taps (so pop-up blockers allow it),
##   then pointed at the sign-in page. The page closes the window itself when sign-in
##   succeeds, fails or is cancelled, and the game picks up the result.
## - Android: a Chrome Custom Tab, which slides over the game. With ?return=app the page
##   opens rsludo://signin when it is done, which brings the game back to the front and
##   closes the tab (the app's manifest gets that link from addons/rsludo_links).

const WINDOW_NAME := "rsludo_signin"
const WINDOW_FEATURES := "popup=yes,width=460,height=680"
## Custom Tabs protocol: an ACTION_VIEW intent carrying this extra opens as a Custom Tab.
const CUSTOM_TAB_SESSION := "android.support.customtabs.extra.SESSION"


## The sign-in address with return=app added, so the page sends the player back to the app.
static func with_app_return(url: String) -> String:
	if url.contains("return=app"):
		return url
	return url + ("&" if url.contains("?") else "?") + "return=app"


## Web: opens an empty pop-up while the tap still counts, to be filled in by open_web().
static func prepare_web() -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval("""(function () {
		try {
			var w = window.open('', '%s', '%s');
			if (w && w.document && !w.document.body.textContent) {
				w.document.title = 'Sign in to RS Ludo';
				w.document.body.style.cssText = 'margin:0;background:#0d1333;color:#c9d6f5;font:17px system-ui,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh';
				w.document.body.textContent = 'Opening sign-in...';
			}
			window.__rsludoSignIn = w || null;
		} catch (e) { window.__rsludoSignIn = null; }
	})();""" % [WINDOW_NAME, WINDOW_FEATURES], true)


## Web: shows the sign-in page in the pop-up. False when the browser blocked it.
static func open_web(url: String) -> bool:
	var js := """(function (url) {
		try {
			var w = window.__rsludoSignIn;
			if (!w || w.closed) { w = window.open(url, '%s', '%s'); }
			else { w.location.href = url; }
			if (!w) { return 'blocked'; }
			window.__rsludoSignIn = w;
			try { w.focus(); } catch (e) {}
			return 'open';
		} catch (e) { return 'blocked'; }
	})(%s)""" % [WINDOW_NAME, WINDOW_FEATURES, JSON.stringify(url)]
	return str(JavaScriptBridge.eval(js, true)) == "open"


## Android: opens the address in a Custom Tab over the game. False when it could not.
static func open_android(url: String) -> bool:
	if not Engine.has_singleton("AndroidRuntime"):
		return false
	var runtime: Object = Engine.get_singleton("AndroidRuntime")
	var activity: Variant = runtime.getActivity()
	if activity == null:
		return false
	var uri: Variant = JavaClassWrapper.wrap("android.net.Uri").parse(url)
	if uri == null or JavaClassWrapper.get_exception() != null:
		return false
	var view: Variant = JavaClassWrapper.wrap("android.content.Intent").Intent("android.intent.action.VIEW", uri)
	if view == null or JavaClassWrapper.get_exception() != null:
		return false
	var extras: Variant = JavaClassWrapper.wrap("android.os.Bundle").Bundle()
	if extras == null or JavaClassWrapper.get_exception() != null:
		return false
	extras.putBinder(CUSTOM_TAB_SESSION, null)
	if JavaClassWrapper.get_exception() != null:
		return false
	view.putExtras(extras)
	if JavaClassWrapper.get_exception() != null:
		return false
	var open := func() -> void: activity.startActivity(view)
	activity.runOnUiThread(runtime.createRunnableFromGodotCallable(open))
	return JavaClassWrapper.get_exception() == null
