@tool
extends EditorExportPlugin
## Puts the GodotGooglePlayBilling Android plugin (and Google's Play Billing library)
## into the app, so scripts/net/play_billing.gd can sell coin packs.
##
## The plugin's .aar files are not kept in the repository: the Play Store workflow
## (.github/workflows/play-release.yml) builds them from the plugin's source at a
## fixed version and copies them to bin/. Godot only adds Android libraries to
## Gradle builds (the "Android Release" preset).

const PLUGIN := "GodotGooglePlayBilling"
## Must match the Play Billing library version the plugin was built with.
const BILLING_LIBRARY := "com.android.billingclient:billing-ktx:8.0.0"


func _get_name() -> String:
	return "RsLudoBilling"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


## Paths are relative to res://addons/.
func _aar(debug: bool) -> String:
	return "rsludo_billing/bin/%s-%s.aar" % [PLUGIN, "debug" if debug else "release"]


func _get_android_libraries(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
	if not FileAccess.file_exists("res://addons/" + _aar(debug)):
		push_warning("Google Play Billing plugin not found at res://addons/%s; coin packs will not be available in this build." % _aar(debug))
		return PackedStringArray()
	return PackedStringArray([_aar(debug)])


func _get_android_dependencies(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
	if not FileAccess.file_exists("res://addons/" + _aar(debug)):
		return PackedStringArray()
	return PackedStringArray([BILLING_LIBRARY])
