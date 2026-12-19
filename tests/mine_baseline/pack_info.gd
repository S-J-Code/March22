extends SceneTree
func _initialize() -> void:
    call_deferred("_report")
func _report() -> void:
    var net := root.get_node("Net")
    print("DATA_HASH ", net.call("_get_data_hash"))
    print("RENDERER ", ProjectSettings.get_setting("rendering/renderer/rendering_method", "default"))
    print("MSAA_3D ", ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0))
    print("VIEWPORT ", ProjectSettings.get_setting("display/window/size/viewport_width"), "x", ProjectSettings.get_setting("display/window/size/viewport_height"))
    quit()
