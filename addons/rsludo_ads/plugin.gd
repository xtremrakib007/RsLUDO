@tool
extends EditorPlugin
## Registers the export plugin that adds AdMob to the Android app.

const ExportPluginScript := preload("res://addons/rsludo_ads/ads_export_plugin.gd")

var _export_plugin: EditorExportPlugin


func _enter_tree() -> void:
	_export_plugin = ExportPluginScript.new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	if _export_plugin:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
