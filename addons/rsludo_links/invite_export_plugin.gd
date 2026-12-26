@tool
extends EditorExportPlugin
## Adds an intent filter for rsludo://join/<code> to the Android app's main activity,
## so tapping "Open in the app" on an invite page opens the room in the app.
## Godot only applies this to Gradle builds (the Play Store "Android Release" preset).

const InviteLinkScript := preload("res://scripts/net/invite_link.gd")


func _get_name() -> String:
	return "RsLudoInviteLinks"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return InviteLinkScript.android_intent_filter()
