extends SceneTree
# ============================================================
# V0.5.2a 「修复前」现场取证脚本（只在临时关闭互斥修复时运行一次）
#
# 复现玩家报告的步骤：
#   1) 点【建墙】→ 进入建墙模式
#   2) 点【机枪塔】卡片
#   3) 把鼠标移到建造平台
# 期望（Bug 现场）：建墙模式与炮塔建造同时激活，幽灵与建墙预览并存
#   4) 点平台 → 执行地形操作，炮塔摆不上去
#
# 运行方式：临时把 DetourUI._SKIP_EMIT_TMP 置 true 后执行本脚本，
# 拍完立刻恢复。脚本本身不参与 run_tests。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v052a_check/"

var m = null
var _log: Array[String] = []
var _tag: String = ""
var _f_both: String = ""
var _f_place: String = ""

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	# 同一个脚本拍"修复前/修复后"两组对照：靠环境变量切换输出文件名，
	# 保证两次走的是完全相同的操作路径，唯一差别是互斥修复是否生效。
	_tag = OS.get_environment("V052A_TAG")
	if _tag == "after":
		_f_both = "00c_after_both_modes"
		_f_place = "00d_after_can_place"
	else:
		_tag = "before"
		_f_both = "00_before_both_modes"
		_f_place = "00b_before_cannot_place"
	_note("TAG=%s" % _tag)
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 5000
	m.paused = false
	m.path_manager.reset_grid()
	m.selected_cell = Vector2i(-1, -1)
	m.capture_hover_cell = Vector2i(-1, -1)
	await _settle(2)

	# 1) 建墙
	await _click_pos(m.ui.btn_wall.get_global_rect().get_center())
	_note("step1 terrain=%d (%s)" % [m.terrain_mode, "WALL" if m.terrain_mode == 1 else "?"])

	# 2) 点机枪塔卡片
	var card = m.ui._build_cards.get("minigun")
	await _click_pos(card.get_global_rect().get_center())
	_note("step2 terrain=%d build='%s'" % [m.terrain_mode, m.ui.selected_build_type()])
	_note("step2 两模式并存 = %s" % str(m.terrain_mode != 0 and m.ui.selected_build_type() != ""))

	# 3) 鼠标移到合法建造平台，观察两种预览是否同时出现
	var pad_cell: Vector2i = C.BUILD_CELLS[0]
	await _move_to(m.world.main_camera.unproject_position(
		C.grid_to_world(pad_cell.x, pad_cell.y, 0.12)))
	await _settle(6)
	_note("step3 ghost=%s terrain_panel=%s" % [
		str(is_instance_valid(m.build_preview)), str(m.ui.terrain_panel_visible())])
	await _shot(_f_both)

	# 4) 点平台：期望"摆不上塔"
	var t0: int = m.towers.size()
	await _click_pos(m.world.main_camera.unproject_position(
		C.grid_to_world(pad_cell.x, pad_cell.y, 0.12)))
	await _settle(6)
	_note("step4 towers %d → %d   (期望 +1)" % [t0, m.towers.size()])
	_note("step4 status=%s" % m.ui.lbl_status.text)
	await _shot(_f_place)

	_flush()
	quit(0)

func _move_to(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(3)

func _click_pos(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await process_frame
	var down := InputEventMouseButton.new()
	down.position = scr
	down.global_position = scr
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	Input.parse_input_event(down)
	await process_frame
	var up := InputEventMouseButton.new()
	up.position = scr
	up.global_position = scr
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(4)

func _settle(n: int) -> void:
	for _i in range(n):
		await process_frame
	for _i in range(2):
		await RenderingServer.frame_post_draw

func _shot(name: String) -> void:
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		_note("SHOT %s" % name)

func _note(t: String) -> void:
	_log.append(t)
	print("BEFORE | ", t)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v052a_before_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()
