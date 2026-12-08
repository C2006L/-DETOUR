extends SceneTree
# V0.7 主界面视觉验收：在 1280x720 / 1024x768 / 800x600 三档窗口截屏。
# 非无头运行（需要真实渲染），命令：
#   Godot.exe --path <project> --script res://tests/capture_v07_menu.gd

const OUT := "res://docs/screenshots/v07_menu/"

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await _settle(4)
	for res in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(800, 600)]:
		var w := get_root()
		w.content_scale_size = Vector2i(1280, 720)
		w.size = res
		change_scene_to_file("res://ui/main_menu.tscn")
		await _settle(12)
		var img: Image = get_root().get_texture().get_image()
		var name := "%dx%d" % [res.x, res.y]
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		print("MENU SHOT ", name)
	quit(0)

func _settle(frames: int) -> void:
	for _i in range(frames):
		await process_frame
