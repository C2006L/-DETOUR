extends SceneTree
# ============================================================
# V0.4.3 真实窗口 GUI 验收采集（窗口模式）
# 输入通过真实视口鼠标/键盘事件进入正式输入链；截图从窗口纹理读取。
# 用法：
#   V043_MODE=size V043_SIZE=1024x768 Godot.exe --path <项目> --script res://tests/capture_v043_gui.gd
#   不带 MODE 则采集完整交互序列。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/"
const FRAMES := "res://docs/screenshots/v043_frames/"

var m = null
var _frame_no: int = 0
var _log: Array[String] = []
var _mode: String = ""

func _initialize() -> void:
	_mode = OS.get_environment("V043_MODE")
	var size_arg := OS.get_environment("V043_SIZE")
	_dir(OUT)
	_dir(FRAMES)
	if size_arg != "":
		var parts := size_arg.split("x")
		if parts.size() == 2:
			var size := Vector2i(int(parts[0]), int(parts[1]))
			DisplayServer.window_set_size(size)
			_note("WINDOW SET %s" % str(size))
			await process_frame
	await _load()

	if _mode == "size":
		var vp: Vector2 = m.get_viewport().get_visible_rect().size
		_note("SIZE viewport=%s gold=%d len=%.0f" % [str(vp), m.gold, m.path_manager.get_path_length()])
		await _shot("V043_SIZE_%s" % (size_arg if size_arg != "" else "default"), false)
		_flush()
		quit(0)
		return

	Engine.time_scale = 1.0
	m.prep_timer = 99999.0
	await _full_sequence()
	_flush()
	quit(0)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v043_gui_log.txt", FileAccess.WRITE)
	if f != null:
		for line in _log:
			f.store_line(line)
		f.close()
	for line in _log:
		print("GUI | ", line)

func _load() -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene

func _full_sequence() -> void:
	_note("INIT gold=%d len=%.0f towers=%d" % [
		m.gold, m.path_manager.get_path_length(), m.towers.size()])

	# 1) 真实鼠标建造炮塔：键盘选机枪塔 -> 鼠标点击平台 (6,5)
	await _key(KEY_1)
	await _hover_cell(Vector2i(6, 5))
	await _shot("V043_01_build_preview")
	await _click_cell(Vector2i(6, 5))
	_note("BUILD slot3 exists=%s gold=%d towers=%d" % [
		str(m.towers.has(3)), m.gold, m.towers.size()])
	await _shot("V043_02_tower_built")

	# 2) 真实鼠标打开塔菜单 -> 升级 -> 出售
	var scr := _screen_of_cell(Vector2i(6, 5))
	await _click_pos(scr)
	_note("MENU visible=%s selected=%d" % [
		str(m.ui.tower_menu != null and m.ui.tower_menu.visible), m.ui.selected_tower_slot])
	await _shot("V043_03_tower_menu")
	var up = m.ui.tower_menu.get_node("VBoxContainer/Upgrade")
	var up_center: Vector2 = up.get_global_rect().position + up.size * 0.5
	await _click_pos(up_center)
	_note("UPGRADE level=%d gold=%d" % [int(m.towers[3].level), m.gold])
	await _shot("V043_04_upgraded")
	await _click_pos(scr)
	var sell = m.ui.tower_menu.get_node("VBoxContainer/Sell")
	var sell_center: Vector2 = sell.get_global_rect().position + sell.size * 0.5
	await _click_pos(sell_center)
	_note("SELL towers=%d gold=%d" % [int(m.towers.size()), m.gold])
	await _shot("V043_05_sold")

	# 3) UI 点击不得穿透到地图：建造模式下点底栏空白，塔数不变
	await _key(KEY_1)
	var bar = m.ui._bottom_bar
	var bar_pos: Vector2 = bar.get_global_rect().position + Vector2(16, 12)
	var before := int(m.towers.size())
	await _click_pos(bar_pos)
	_note("UI_GUARD towers_before=%d towers_after=%d selected=%s" % [
		before, int(m.towers.size()), m.ui.selected_build_type()])
	await _shot("V043_06_ui_no_passthrough")
	await _key(KEY_ESCAPE)

	# 4) 半透明墙预览：真实点击拆 R1/R2 -> W 进入建墙 -> 悬停 (5,7)
	await _key(KEY_D)
	await _hover_cell(C.RUBBLE_CELLS[0])
	await _click_cell(C.RUBBLE_CELLS[0])
	await _confirm_terrain()
	_note("R1 len=%.0f gold=%d" % [m.path_manager.get_path_length(), m.gold])
	await _hover_cell(C.RUBBLE_CELLS[1])
	await _click_cell(C.RUBBLE_CELLS[1])
	await _confirm_terrain()
	_note("R2 len=%.0f gold=%d" % [m.path_manager.get_path_length(), m.gold])
	await _key(KEY_W)
	await _hover_cell(Vector2i(5, 7))
	_note("WALL PREVIEW state=%s len=%.0f panel=%s" % [
		m.world.wall_preview_state(), m.path_manager.get_path_length(),
		str(m.ui.terrain_panel_visible())])
	await _shot("V043_07_wall_preview")

	# 5) 三布局真实战斗窗口：每局重载场景、按正常经济建塔、点开始波次
	for layout in ["A", "B", "C"]:
		await _layout_battle(layout)

func _layout_battle(layout: String) -> void:
	await _load()
	m.prep_timer = 99999.0
	if layout == "B" or layout == "C":
		await _key(KEY_D)
		await _hover_cell(C.RUBBLE_CELLS[0])
		await _click_cell(C.RUBBLE_CELLS[0])
		await _confirm_terrain()
		await _hover_cell(C.RUBBLE_CELLS[1])
		await _click_cell(C.RUBBLE_CELLS[1])
		await _confirm_terrain()
	if layout == "C":
		await _key(KEY_W)
		await _hover_cell(Vector2i(5, 7))
		await _click_cell(Vector2i(5, 7))
		await _key(KEY_ESCAPE)
	# 正常经济：300 起始金币，双拆 +40，建墙 -30，买两座机枪塔
	await _key(KEY_1)
	await _click_cell(Vector2i(6, 5))
	await _click_cell(Vector2i(10, 1))
	await _key(KEY_ESCAPE)
	m.prep_timer = 0.0
	_note("LAYOUT %s prewave len=%.0f gold=%d towers=%d" % [
		layout, m.path_manager.get_path_length(), m.gold, m.towers.size()])
	await _click_pos(m.ui.wave_button.get_global_rect().position + m.ui.wave_button.size * 0.5)
	Engine.time_scale = 4.0
	for _i in range(210):
		await process_frame
	Engine.time_scale = 1.0
	_note("LAYOUT %s battle active=%s enemies=%d wave=%d hp=%d" % [
		layout, str(m.wave_active), m.enemies.size(), m.wave_index, m.core_hp])
	await _shot("V043_08_layout_%s_battle" % layout, true)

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
	print("GUI | ", text)

func _settle(count: int) -> void:
	for _i in range(count):
		await process_frame
	for _i in range(2):
		await RenderingServer.frame_post_draw

func _save_png(path: String) -> void:
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		return
	img.save_png(ProjectSettings.globalize_path(path))

func _record_frame() -> void:
	_frame_no += 1
	await RenderingServer.frame_post_draw
	_save_png(FRAMES + "frame_%03d.png" % _frame_no)

func _shot(name: String, record: bool = true) -> void:
	await _settle(4)
	if record:
		await _record_frame()
		await _record_frame()
	await RenderingServer.frame_post_draw
	_save_png(OUT + name + ".png")
	_note("SHOT %s len=%.0f gold=%d mode=%d" % [
		name, m.path_manager.get_path_length(), m.gold, m.terrain_mode])

func _screen_of_cell(cell: Vector2i) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, 0.30)
	return m.world.main_camera.unproject_position(wp)

func _hover_cell(cell: Vector2i) -> void:
	m.capture_hover_cell = cell
	var scr := _screen_of_cell(cell)
	m.get_viewport().warp_mouse(scr)
	var mm := InputEventMouseMotion.new()
	mm.position = scr
	mm.global_position = scr
	Input.parse_input_event(mm)
	await _settle(4)

func _click_cell(cell: Vector2i) -> void:
	await _hover_cell(cell)
	await _click_pos(_screen_of_cell(cell))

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

func _confirm_terrain() -> void:
	var btn = m.ui._terrain_confirm_btn
	if btn == null:
		return
	await _click_pos(btn.get_global_rect().position + btn.size * 0.5)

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
	await _settle(3)
