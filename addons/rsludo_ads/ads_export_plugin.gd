@tool
extends EditorExportPlugin
## Puts RS Ludo's AdMob plugin (android/, built into bin/ by
## tools/build_ads_plugin.sh), Google's AdMob and consent SDKs, and the AdMob
## app ID into the Android app. Godot only adds Android libraries to Gradle
## builds; the build workflows turn this plugin on just for those.

const AAR := "rsludo_ads/bin/rsludo-ads-%s.aar"
## Keep in step with addons/rsludo_ads/android/build.gradle.
const DEPENDENCIES := [
	"com.google.android.gms:play-services-ads:24.9.0",
	"com.google.android.ump:user-messaging-platform:4.0.0",
	"com.google.firebase:firebase-messaging:24.1.2",
]
const TEST_APP_ID := "ca-app-pub-3940256099942544~3347511713"


func _get_name() -> String:
	return "RsLudoAds"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _aar(debug: bool) -> String:
	return AAR % ("debug" if debug else "release")


func _has_aar(debug: bool) -> bool:
	return FileAccess.file_exists("res://addons/" + _aar(debug))


func _get_android_libraries(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
	if not _has_aar(debug):
		push_warning("AdMob plugin not found at res://addons/%s (run tools/build_ads_plugin.sh); this build has no ads." % _aar(debug))
		return PackedStringArray()
	return PackedStringArray([_aar(debug)])


func _get_android_dependencies(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
	return PackedStringArray(DEPENDENCIES) if _has_aar(debug) else PackedStringArray()


## AdMob stops the app at start-up without its app ID in the manifest.
func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, debug: bool) -> String:
	if not _has_aar(debug):
		return ""
	return "        <meta-data android:name=\"com.google.android.gms.ads.APPLICATION_ID\" android:value=\"%s\" />\n" % app_id()


## The app ID built in (project setting rsludo/ads/android_app_id), or Google's test app ID.
static func app_id() -> String:
	var id := str(ProjectSettings.get_setting("rsludo/ads/android_app_id", TEST_APP_ID)).strip_edges()
	var regex := RegEx.new()
	regex.compile("^ca-app-pub-\\d{16}~\\d{10}$")
	return id if regex.search(id) != null else TEST_APP_ID
