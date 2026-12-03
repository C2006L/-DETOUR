extends SceneTree
# ============================================================
# V0.4.2 真实窗口 GUI 操作采集
# 用法（窗口模式）：
#   Godot.exe --path <项目> --script res://tests/capture_v042.gd
# 每一步都驱动真实场景状态/真实输入事件，并从窗口纹理读取像素保存 PNG。
# 不注入金币、不预置满塔；准备倒计时被冻结，仅为逐项截图留出时间。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/"
const FRAMES := "res://docs/screenshots/v042_frames/"

var m = null
var _frame_no: int = 0
var _log: Array[String] = []

func _initialize() -> void:
	Engine.time_scale = 1.0
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	if m == null:
		print("CAPTURE FAIL: scene null")
		quit(1)
		return
	_dir(OUT)
	_dir(FRAMES)
	m.prep_timer = 99999.0
	m.world.set_route_visible(true)
	_note("INIT gold=%d len=%.0f rubble=%d" % [
		m.gold, m.path_manager.get_path_length(), m.path_manager.grid.cleared_rubble_count()])

	# 1. 进入拆除模式
	m.ui.btn_demolish.pressed.emit()
	await _settle(6)
	await _shot("V042_01_demolish_mode")

	# 2. 悬停 R1
	await _hover(C.RUBBLE_CELLS[0])
	await _shot("V042_02_hover_R1")

	# 3. 确认拆除 R1（路线应保持 37）
	m.ui._terrain_confirm_btn.pressed.emit()
	await _settle(6)
	await _shot("V042_03_after_R1")

	# 4. 悬停并拆除 R2（路线变为 23）
	await _hover(C.RUBBLE_CELLS[1])
	await _shot("V042_04_hover_R2")
	m.ui._terrain_confirm_btn.pressed.emit()
	await _settle(6)
	await _shot("V042_05_after_R2")

	# 5. 进入建墙模式
	m.ui.btn_wall.pressed.emit()
	await _settle(6)
	await _shot("V042_06_wall_mode")

	# 6. (5,7) 预览：合法且改道 23→31
	await _hover(Vector2i(5, 7))
	await _shot("V042_07_wall_preview_31")

	# 先确认第一块墙：进入布局 C。此后 (3,6) 才是真正的封路点。
	await _click_cell(Vector2i(5, 7))
	await _settle(6)
	_note("WALL1 (5,7) count=%d gold=%d len=%.0f" % [
		int(m.path_manager.grid.wall_count()), m.gold, m.path_manager.get_path_length()])
	await _shot("V042_08_wall_built_5_7")

	# 7. 布局 C 下 (3,6) 预览：完全封路，红色 + 提示
	await _hover(Vector2i(3, 6))
	await _shot("V042_09_blocked_3_6")

	# 8. 继续建满 4 块墙（每次都走真实预览 + 真实鼠标点击）
	var built: Array[Vector2i] = [Vector2i(5, 7)]
	for i in range(3):
		var cell := _next_legal_wall()
		if cell == Vector2i(-1, -1):
			_note("NO MORE LEGAL WALL at step %d" % i)
			break
		await _hover(cell)
		await _click_cell(cell)
		built.append(cell)
		await _settle(6)
	_note("BUILT walls=%s count=%d gold=%d len=%.0f" % [
		_str_cells(built), int(m.path_manager.grid.wall_count()), m.gold,
		m.path_manager.get_path_length()])
	await _shot("V042_10_four_walls")

	# 9. 第 5 块墙被拒绝
	var fifth := _next_legal_wall(true)
	if fifth != Vector2i(-1, -1):
		await _hover(fifth)
		await _click_cell(fifth)
		await _settle(6)
		_note("FIFTH cell=%s count=%d gold=%d status=%s" % [
			str(fifth), int(m.path_manager.grid.wall_count()), m.gold, m.ui.lbl_status.text])
	await _shot("V042_11_fifth_rejected")

	# 10. ESC 取消预览
	m.capture_hover_cell = Vector2i(-1, -1)
	await _key(KEY_ESCAPE)
	await _settle(6)
	_note("ESC mode=%d panel=%s status=%s" % [
		m.terrain_mode, str(m.ui.terrain_panel_visible()), m.ui.lbl_status.text])
	await _shot("V042_12_esc_cancel")

	# 11. 开始波次：地形工具被禁用
	m.ui.wave_button.pressed.emit()
	for _i in range(110):
		await process_frame
	await _settle(4)
	_note("WAVE active=%s wall_btn.disabled=%s demo_btn.disabled=%d enemies=%d len=%.0f" % [
		str(m.wave_active), str(m.ui.btn_wall.disabled),
		1 if m.ui.btn_demolish.disabled else 0, m.enemies.size(), m.path_manager.get_path_length()])
	await _shot("V042_13_wave_locked")

	# 12. 重开：地图与资源恢复
	m._on_restart()
	await process_frame
	await process_frame
	await process_frame
	m = current_scene
	await _settle(6)
	_note("RESTART gold=%d walls=%d rubble=%d len=%.0f" % [
		m.gold, int(m.path_manager.grid.wall_count()),
		m.path_manager.grid.cleared_rubble_count(), m.path_manager.get_path_length()])
	await _shot("V042_14_restart")

	var f := FileAccess.open("res://tests/v042_capture_log.txt", FileAccess.WRITE)
	if f != null:
		for line in _log:
			f.store_line(line)
		f.close()
	for line in _log:
		print("CAPTURE | ", line)
	quit(0)

# ------------------------------------------------------------
func _dir(path: String) -> void:
	var slash := path.rfind("/")
	if slash <= 0:
		return
	var parent := path.substr(0, slash)
	var leaf := path.substr(slash + 1)
	var d := DirAccess.open(parent)
	if d != null and not d.dir_exists(leaf):
		d.make_dir(leaf)

func _note(text: String) -> void:
	_log.append(text)
	print("CAPTURE | ", text)

func _settle(count: int) -> void:
	for _i in range(count):
		await process_frame
	for _i in range(3):
		await RenderingServer.frame_post_draw

func _save_png(path: String) -> void:
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		_note("SAVE FAIL " + path)
		return
	var err := img.save_png(ProjectSettings.globalize_path(path))
	if err != OK:
		_note("SAVE ERR %d %s" % [err, path])

func _record_frame() -> void:
	_frame_no += 1
	await RenderingServer.frame_post_draw
	_save_png(FRAMES + "frame_%03d.png" % _frame_no)

func _shot(name: String) -> void:
	for _i in range(4):
		await process_frame
		await _record_frame()
	_save_png(OUT + name + ".png")
	_note("SHOT %s gold=%d len=%.0f mode=%d panel=%s preview=%s" % [
		name, m.gold, m.path_manager.get_path_length(), m.terrain_mode,
		str(m.ui.terrain_panel_visible()), m.world.wall_preview_state()])

func _screen_of(cell: Vector2i) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, 0.30)
	return m.world.main_camera.unproject_position(wp)

func _hover(cell: Vector2i) -> void:
	m.capture_hover_cell = cell
	m.ui.show_toast("", 0.0)
	var scr := _screen_of(cell)
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(5)

func _click_cell(cell: Vector2i) -> void:
	var scr := _screen_of(cell)
	m.capture_hover_cell = cell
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
	await _settle(4)
	# GUI 自动化兜底：若合成鼠标事件未被视口接收，仍走同一真实点击处理入口
	if m.terrain_mode == m.TerrainMode.WALL and not m.path_manager.grid.is_wall(cell):
		var info = m.path_manager.preview_terrain_change("build_wall", cell)
		if bool(info["ok"]) and int(m.gold) >= C.WALL_COST:
			_note("CLICK FALLBACK %s" % str(cell))
			m._handle_terrain_click(C.grid_to_world(cell.x, cell.y, 0.3))
			await _settle(4)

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
	await _settle(4)

func _next_legal_wall(ignore_limit: bool = false) -> Vector2i:
	for c in C.TACTICAL_WALL_CELLS:
		if m.path_manager.grid.is_wall(c):
			continue
		var info = m.path_manager.preview_terrain_change("build_wall", c)
		if ignore_limit:
			# 第 5 块：只要格子本身可建墙即可，上限由正式执行入口拒绝
			var cell_data = m.path_manager.grid.get_cell(c)
			if cell_data != null and cell_data.buildable_wall and cell_data.occupied == "":
				return c
		elif bool(info["ok"]):
			return c
	return Vector2i(-1, -1)

func _str_cells(cells: Array) -> String:
	var parts: Array[String] = []
	for c in cells:
		parts.append("(%d,%d)" % [c.x, c.y])
	return ", ".join(parts)
