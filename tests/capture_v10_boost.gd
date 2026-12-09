extends SceneTree
# V1.0 波间强化面板视觉验收：三档分辨率真实窗口截屏。
# 非无头运行：Godot.exe --path <project> --script res://tests/capture_v10_boost.gd

const OUT := "res://docs/screenshots/v10_boost/"

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	for res in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(800, 600)]:
		var w := get_root()
		w.content_scale_size = Vector2i(1280, 720)
		w.size = res
		change_scene_to_file("res://main.tscn")
		for _i in range(12):
			await process_frame
		var img: Image = w.get_texture().get_image()
		var name := "%dx%d" % [res.x, res.y]
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		print("BOOST SHOT ", name)
	quit(0)
