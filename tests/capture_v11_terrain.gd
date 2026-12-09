extends SceneTree
# V1.1 地形面板视觉验收：三档分辨率真实窗口截屏。
# 非无头运行：Godot.exe --path <project> --script res://tests/capture_v11_terrain.gd

const OUT := "res://docs/screenshots/v11_terrain/"
const C = preload("res://scripts/detour_config.gd")

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	for res in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(800, 600)]:
		var w := get_root()
		w.content_scale_size = Vector2i(1280, 720)
		w.size = res
		change_scene_to_file("res://main.tscn")
		for _i in range(12):
			await process_frame
		var m = current_scene
		m.call("_skip_boost")
		# 已拆 R1、预览 R2：面板应同时显示"开放新路线"与"中线赏金 +55%"
		m.call("_execute_terrain", "clear_rubble", C.R1_CELL)
		m.call("_select_rubble", C.R2_CELL)
		for _i in range(3):
			await process_frame
		var img: Image = w.get_texture().get_image()
		var name := "%dx%d" % [res.x, res.y]
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		print("TERRAIN SHOT ", name)
	quit(0)
