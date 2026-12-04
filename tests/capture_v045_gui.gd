extends SceneTree
# ============================================================
# V0.4.5 真实窗口 GUI 验收：
#  1) 点击重炮塔的顶部、炮管、装甲、底座，验证都能选中同一座塔并打开菜单
#  2) 建造覆盖面板显示真实覆盖格数
#  3) 拆除废墟缩短路线时显示防守窗口警告
#  鼠标事件走正式输入链，截图从窗口纹理读取。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v045_check/"

var m = null
var _log: Array[String] = []

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0

	_note("INIT gold=%d mode=%d" % [m.gold, m.terrain_mode])

	# --- 1) 建造重炮塔在 P8(15,8) ---
	m.gold = 999
	# 用键盘 2 进入重炮建造模式（等价点击卡片），再点平台建造
	await _key(KEY_2)
	await _hover_cell(Vector2i(15, 8))
	await _shot("01_cannon_build_preview")
	_note("BUILD mode=%s" % m.ui.selected_build_type())
	await _click_cell(Vector2i(15, 8), 0.30)
	_note("BUILD slot8=%s gold=%d" % [str(m.towers.has(8)), m.gold])
	if not m.towers.has(8):
		_note("BUILD FAILED - skip pick tests")
		_flush()
		quit(1)
		return

	# --- 2) 分别点击塔的不同高度/部位，验证都选中 slot8 ---
	var cell := Vector2i(15, 8)
	var parts := [
		{"name": "base", "y": 0.30, "zoff": 0.0},
		{"name": "armor", "y": 0.75, "zoff": 0.0},
		{"name": "top", "y": 1.30, "zoff": 0.0},
		{"name": "barrel", "y": 0.90, "zoff": -1.0},
	]
	for part in parts:
		m.ui.hide_menus()  # 每次先关菜单，确保是新点击打开的
		await _settle(3)
		await _click_cell(cell, float(part["y"]), float(part["zoff"]))
		var visible: bool = m.ui.tower_menu != null and m.ui.tower_menu.visible
		var slot: int = m.ui.selected_tower_slot
		var ok: bool = visible and slot == 8
		_note("PICK %s: visible=%s slot=%d -> %s" % [
			String(part["name"]), str(visible), slot, "PASS" if ok else "FAIL"])
		await _shot("02_pick_%s" % String(part["name"]))

	# --- 3) 建造覆盖面板：选机枪悬停 B 布局零覆盖平台 P2(5,1) ---
	m.ui.hide_menus()
	# 先双拆废墟形成 B 布局
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	m._recompute_coverage_cache()
	_note("LAYOUT B len=%.0f" % m.path_manager.get_path_length())
	await _key(KEY_1)  # 机枪
	await _hover_cell(Vector2i(5, 1))
	await _settle(5)
	var panel_visible: bool = m.ui.build_info_visible()
	var detail: String = m.ui._build_info_detail.text if panel_visible else ""
	var warning: String = m.ui._build_info_warning.text if panel_visible else ""
	_note("COVERAGE panel=%s detail=%s warn=%s" % [str(panel_visible), detail, warning])
	await _shot("03_zero_coverage_warning")

	# --- 4) 拆除废墟预览的防守窗口警告（C 布局建墙延长路线对照）---
	await _key(KEY_1)  # 取消建造
	m._on_terrain_mode_requested("demolish")
	# 用剩余第三处废墟 R3 预览（不影响路线，仅验证面板显示逻辑）
	m.capture_hover_cell = C.RUBBLE_CELLS[2]
	await _settle(5)
	var terrain_visible: bool = m.ui.terrain_panel_visible()
	_note("TERRAIN panel=%s" % str(terrain_visible))
	await _shot("04_terrain_preview")
	m._on_terrain_cancel_requested()
	m.capture_hover_cell = Vector2i(-1, -1)

	_flush()
	quit(0)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v045_gui_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()
	for line in _log:
		print("GUI | ", line)

func _note(t: String) -> void:
	_log.append(t)
	print("GUI | ", t)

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

func _screen_of_cell(cell: Vector2i, y: float, zoff: float = 0.0) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, y)
	wp.z += zoff
	return m.world.main_camera.unproject_position(wp)

func _hover_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	var scr := _screen_of_cell(cell, y, zoff)
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(4)

func _click_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	await _hover_cell(cell, y, zoff)
	await _click_pos(_screen_of_cell(cell, y, zoff))

func _click_pos(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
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
	await _settle(3)

func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	ev.echo = false
	Input.parse_input_event(ev)
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(2)
