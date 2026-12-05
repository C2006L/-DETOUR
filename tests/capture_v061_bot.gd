extends SceneTree
# ============================================================
# V0.6.1 Hazard Bot 接入取证（真实窗口，非 --headless）
# 用法：
#   V061_TAG=before Godot --script res://tests/capture_v061_bot.gd
#   V061_TAG=after  Godot --script res://tests/capture_v061_bot.gd
# 同一脚本、同一状态采集，保证前后对比视角一致。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v061_bot/"

var m = null
var _tag := "before"

func _initialize() -> void:
	_tag = OS.get_environment("V061_TAG")
	if _tag == "":
		_tag = "before"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 800
	m.paused = false
	await _settle(6)

	await _shot("01_overview")

	# 核心区特写：临时移动相机，截图后完整还原
	var cam: Camera3D = m.world.main_camera
	var orig_pos: Vector3 = cam.position
	var orig_rot: Vector3 = cam.rotation
	var orig_size: float = cam.size
	var target: Vector3 = C.grid_to_world(C.CORE_CELL.x, C.CORE_CELL.y, 0.8)
	cam.size = 9.0
	cam.position = target + Vector3(9.0, 11.0, 9.0)
	cam.look_at(target)
	await _shot("02_core_focus")
	cam.position = orig_pos
	cam.rotation = orig_rot
	cam.size = orig_size
	await _settle(3)

	# 实际运行画面：开启一波，等待敌人进入路线
	m.prep_timer = 0.01
	m._start_wave()
	await _settle(150)
	await _shot("03_running_battle")

	_note("V061_CAPTURE tag=%s guardian=%s" % [_tag, str(m.get("guardian"))])
	_flush()
	quit(0)

func _settle(n: int) -> void:
	for i in range(n):
		await process_frame

func _shot(name: String) -> void:
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + "%s_%s.png" % [name, _tag]))
		_note("SHOT %s_%s" % [name, _tag])

func _note(s: String) -> void:
	print("[V061] " + s)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v061_capture_%s.txt" % _tag, FileAccess.WRITE)
	if f:
		f.store_string("[V061] capture tag=%s\n" % _tag)
		f.close()
