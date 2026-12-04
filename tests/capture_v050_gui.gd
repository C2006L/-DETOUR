extends SceneTree
# ============================================================
# V0.5 真实窗口验收与截图：
#  1) 初始地图（北/南开放、中线关闭）
#  2) 双拆 R1/R2 后中线开放
#  3) 三路线分流（HUD 与路线可视化）
#  4) 高地建造提示 / 炮塔拾取（V0.4.5 修复保持）
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v050_check/"

var m = null
var _log: Array[String] = []

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0

	# 1) 初始地图
	await _shot("01_initial_map")
	_note("INIT routes N=%s M=%s S=%s" % [
		str(m.path_manager.route_available("north")),
		str(m.path_manager.route_available("mid")),
		str(m.path_manager.route_available("south"))])

	# 2) 双拆开放中线：拆 R1(8,7) 和 R2(13,7)
	m.gold = 999
	m._execute_terrain("clear_rubble", C.R1_CELL)
	m._execute_terrain("clear_rubble", C.R2_CELL)
	await _shot("02_mid_route_open")
	_note("MID open=%s len=%d" % [
		str(m.path_manager.route_available("mid")),
		m.path_manager.get_route_cells("mid").size() - 1])

	# 3) 三路线：显示活跃路线切换
	m.path_manager.set_active_route("south")
	m.world.refresh_route_lines()
	await _shot("03_south_route_active")
	_note("ACTIVE route=%s" % m.path_manager.get_active_route())

	# 4) 高地建造预览：选机枪悬停高地 P1(8,3)
	m.ui.hide_menus()
	m.gold = 999
	await _key(KEY_1)
	await _hover_cell(C.FIXED_PADS[0])
	await _shot("04_high_ground_preview")
	_note("HIGH P0=%s note=%s" % [
		str(m.path_manager.is_high_ground(C.FIXED_PADS[0])),
		m.ui._build_info_warning.text])

	# 5) 炮塔拾取保持：在高地建重炮，点顶部
	m.ui.hide_menus()
	m.ui.clear_build_selection()
	await _key(KEY_2)
	await _hover_cell(C.FIXED_PADS[0])
	await _click_cell(C.FIXED_PADS[0], 0.30)
	await _click_cell(C.FIXED_PADS[0], 1.30)
	var menu_ok: bool = m.ui.tower_menu != null and m.ui.tower_menu.visible
	_note("PICK top menu=%s slot=%d" % [str(menu_ok), m.ui.selected_tower_slot])
	await _shot("05_tower_pick_top")

	_flush()
	quit(0)

func _settle(n: int) -> void:
	for _i in range(n): await process_frame
	for _i in range(2): await RenderingServer.frame_post_draw

func _shot(name: String) -> void:
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))

func _screen_of_cell(cell: Vector2i, y: float, zoff: float = 0.0) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, y)
	wp.z += zoff
	return m.world.main_camera.unproject_position(wp)

func _hover_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	var scr := _screen_of_cell(cell, y, zoff)
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr; mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(4)

func _click_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	await _hover_cell(cell, y, zoff)
	var scr := _screen_of_cell(cell, y, zoff)
	m.get_viewport().warp_mouse(scr)
	var down := InputEventMouseButton.new()
	down.position = scr; down.global_position = scr
	down.button_index = MOUSE_BUTTON_LEFT; down.pressed = true
	Input.parse_input_event(down)
	await process_frame
	var up := InputEventMouseButton.new()
	up.position = scr; up.global_position = scr
	up.button_index = MOUSE_BUTTON_LEFT; up.pressed = false
	Input.parse_input_event(up)
	await _settle(3)

func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code; ev.pressed = true; ev.echo = false
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code; up.pressed = false
	Input.parse_input_event(up)
	await process_frame

func _note(t: String) -> void:
	_log.append(t)
	print("GUI | ", t)

func _flush() -> void:
	var f := FileAccess.open(ProjectSettings.globalize_path(OUT + "log.txt"), FileAccess.WRITE)
	if f:
		for line in _log: f.store_line(line)
		f.close()
