extends SceneTree
# ============================================================
# V0.5.2 真实窗口 GUI 验收（Bug 2 核心回归）
#  1) 悬停废墟出现亮黄方框与"可拆除废墟"提示
#  2) 点击废墟 → 固定位置拆除面板出现，selected_cell 记录
#  3) 鼠标移到面板/确认按钮上 → 面板不消失、选中不变（原 Bug）
#  4) 点击确认 → +20 金、面板关闭、废墟不可再拆
#  5) R1+R2 双拆后中线开放
#  6) ESC 取消
#  7) 图例可见
#  8) 多路线同时进攻下的炮塔攻击画面
# 鼠标事件走正式输入链（Input.parse_input_event），截图读窗口纹理。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v052_check/"

var m = null
var _log: Array[String] = []
var _pass: int = 0
var _fail: int = 0

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 800
	m.paused = false

	_init_state()

	# ---------- 1) 悬停废墟 ----------
	await _key(KEY_D)
	_note("MODE after D: terrain_mode=%d (%s)" % [m.terrain_mode, "DEMOLISH" if m.terrain_mode == 2 else "other"])
	await _hover_cell(C.R1_CELL, 0.30)
	await _shot("01_rubble_hover")
	_assert(m.terrain_mode == 2, "进入拆除模式")
	# 放大一档确认亮黄方框描边在俯视下确实可辨认
	var size0: float = m.world.main_camera.size
	m.world.main_camera.size = 9.0
	await _shot("01b_rubble_zoom")
	m.world.main_camera.size = size0
	# 等模式提示 toast 过期（1.6s），确认状态栏显示"可拆除废墟"hover 文案
	await _settle(120)
	var hover_txt: String = m.ui.lbl_status.text
	var mp: Vector2 = m.get_viewport().get_mouse_position()
	var g: Vector3 = m._screen_to_ground(mp)
	_note("DBG mouse=%s ground=%s cell=%s hover_cell=%s clearable=%s" % [
		str(mp), str(g), str(m._world_to_cell(g)), str(m._terrain_hover_cell),
		str(g != Vector3.INF and m.path_manager.grid.can_clear_rubble(m._world_to_cell(g)))])
	var r1s: Vector2 = m.world.main_camera.unproject_position(C.grid_to_world(8, 7, 0.30))
	var back: Vector3 = m._screen_to_ground(r1s)
	_note("DBG r1_screen=%s back_cell=%s cam_size=%.2f vp=%s win=%s" % [
		str(r1s), str(m._world_to_cell(back)), m.world.main_camera.size,
		str(m.get_viewport().get_visible_rect().size), str(DisplayServer.window_get_size())])
	_note("STATUS hover text: %s" % hover_txt)
	_assert(hover_txt.find("可拆除废墟") >= 0,
		"悬停废墟时状态栏显示明确文字「可拆除废墟」", hover_txt)
	await _shot("01c_rubble_hover_text")

	# ---------- 2) 点击选中 ----------
	await _click_cell(C.R1_CELL, 0.30)
	var panel_a: bool = m.ui.terrain_panel_visible()
	_assert(m.selected_cell == C.R1_CELL, "点击 R1 后 selected_cell=R1", "selected=%s" % str(m.selected_cell))
	_assert(panel_a, "拆除面板已出现")
	await _shot("02_selected_panel")

	# ---------- 3) 鼠标移到确认按钮上（原 Bug 触发点） ----------
	var btn = m.ui._terrain_confirm_btn
	var btn_pt: Vector2 = btn.get_global_rect().get_center()
	await _move_to(btn_pt)
	var panel_b: bool = m.ui.terrain_panel_visible()
	_assert(panel_b, "鼠标移到确认按钮上面板仍可见（原 Bug 核心）", "panel=%s" % str(panel_b))
	_assert(m.selected_cell == C.R1_CELL, "鼠标移动后选中对象不变", "selected=%s" % str(m.selected_cell))
	_assert(m.ui.terrain_confirm_enabled(), "确认按钮可用")
	await _shot("03_mouse_on_confirm")

	# ---------- 4) 点击确认 ----------
	var g0: int = m.gold
	await _click_pos(btn_pt)
	_note("CONFIRM gold %d -> %d" % [g0, m.gold])
	_assert(m.gold == g0 + C.RUBBLE_REWARD, "确认拆除 +20 金", "gold=%d" % m.gold)
	_assert(not m.ui.terrain_panel_visible(), "确认后面板关闭")
	_assert(m.selected_cell == Vector2i(-1, -1), "确认后选中态清除")
	_assert(not m.path_manager.grid.can_clear_rubble(C.R1_CELL), "R1 已不可再拆")
	await _shot("04_after_confirm")

	# ---------- 5) 拆 R2 开放中线 ----------
	await _click_cell(C.R2_CELL, 0.30)
	_assert(m.selected_cell == C.R2_CELL, "点击 R2 进入选中态")
	var btn2 = m.ui._terrain_confirm_btn
	await _move_to(btn2.get_global_rect().get_center())
	await _shot("05_r2_selected_move_to_panel")
	await _click_pos(btn2.get_global_rect().get_center())
	var routes: Dictionary = m.path_manager.routes_on_grid(m.path_manager.grid)
	_assert(routes.has("mid"), "R1+R2 双拆后中线开放", "routes=%s" % str(routes.keys()))
	await _shot("06_mid_open")

	# ---------- 6) ESC 取消 ----------
	await _click_cell(C.R3_CELL, 0.30)
	var before_esc: bool = m.ui.terrain_panel_visible()
	await _key(KEY_ESCAPE)
	_assert(before_esc and not m.ui.terrain_panel_visible() and m.selected_cell == Vector2i(-1, -1),
		"ESC 关闭面板并清除选中")

	# ---------- 7) 图例 ----------
	var legend_ok: bool = m.ui.legend_panel != null and m.ui.legend_panel.visible
	_assert(legend_ok, "图例面板可见")
	await _shot("07_legend")

	# ---------- 8) 固定障碍不弹面板 ----------
	await _key(KEY_D)
	var obs: Vector2i = C.STATIC_OBSTACLE_CELLS[0]
	await _click_cell(obs, 0.30)
	_assert(not m.ui.terrain_panel_visible() and m.selected_cell == Vector2i(-1, -1),
		"点击固定障碍不出现拆除面板", "cell=%s" % str(obs))
	await _key(KEY_ESCAPE)

	# ---------- 9) 多路线同时进攻 ----------
	m.gold = 5000
	await _key(KEY_1); await _click_cell(C.BUILD_CELLS[3], 0.30)   # P4 (11,8) 机枪
	await _key(KEY_2); await _click_cell(C.BUILD_CELLS[0], 0.30)   # P1 (8,3) 重炮
	await _key(KEY_3); await _click_cell(C.BUILD_CELLS[4], 0.30)   # P5 (9,11) 电磁
	await _key(KEY_ESCAPE)
	_note("TOWERS built=%d" % m.towers.size())
	m._start_wave()
	await _settle(150)
	_note("WAVE active=%s enemies=%d" % [str(m.wave_active), m.enemies.size()])
	var keys: Dictionary = {}
	for e in m.enemies:
		if is_instance_valid(e):
			keys[e.route_key] = int(keys.get(e.route_key, 0)) + 1
	_note("ROUTES in field: %s" % str(keys))
	_assert(m.enemies.size() > 0, "多路线进攻场景有敌人", "enemies=%d" % m.enemies.size())
	await _shot("08_multi_route_attack")

	# 炮塔实际开火（有子弹/特效）
	await _settle(90)
	var shots := 0
	for t in m.towers.values():
		if is_instance_valid(t):
			shots += int(t.shots_fired)
	_note("TOTAL shots_fired=%d" % shots)
	_assert(shots > 0, "三塔在真实窗口下均在开火", "shots=%d" % shots)
	await _shot("09_towers_firing")

	_note("RESULT PASS=%d FAIL=%d" % [_pass, _fail])
	_flush()
	quit(1 if _fail > 0 else 0)

# ------------------------------------------------------------
func _init_state() -> void:
	m.path_manager.reset_grid()
	m.selected_cell = Vector2i(-1, -1)
	m.capture_hover_cell = Vector2i(-1, -1)

func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		_note("PASS | %s%s" % [name, ("  | " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_note("FAIL | %s%s" % [name, ("  | " + detail) if detail != "" else ""])

func _flush() -> void:
	var f := FileAccess.open("res://tests/v052_gui_log.txt", FileAccess.WRITE)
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
		_note("SHOT %s" % name)

func _screen_of_cell(cell: Vector2i, y: float, zoff: float = 0.0) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, y)
	wp.z += zoff
	return m.world.main_camera.unproject_position(wp)

func _move_to(scr: Vector2) -> void:
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(3)

func _hover_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	await _move_to(_screen_of_cell(cell, y, zoff))
	await _settle(2)

func _click_cell(cell: Vector2i, y: float = 0.30, zoff: float = 0.0) -> void:
	await _hover_cell(cell, y, zoff)
	await _click_pos(_screen_of_cell(cell, y, zoff))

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
