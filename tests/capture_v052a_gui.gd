extends SceneTree
# ============================================================
# V0.5.2a 建造模式 × 地形模式 互斥——真实窗口交互验收
#
# 任务书 10 个测试全部用【真实鼠标点击】与【真实按键】触发：
#   1 建墙 → 机枪塔        6 炮塔 → W 键
#   2 建墙 → 重炮塔        7 建墙 → 数字键 1/2/3
#   3 拆废墟 → 电磁塔      8 拆废墟 → 数字键 1/2/3
#   4 机枪塔 → 建墙        9 连续建造不退化
#   5 重炮塔 → 拆废墟     10 反复切换无并存/无视觉冲突
#
# 点击走 Input.parse_input_event（正式输入链），UI 卡片/地形按钮点其真实矩形中心，
# 平台/格子点相机反投影坐标；判定读游戏真实状态，不读内部模拟值。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v052a_check/"

const NONE := 0
const WALL := 1
const DEMOLISH := 2

var m = null
var _log: Array[String] = []
var _pass: int = 0
var _fail: int = 0

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await _boot()
	if m == null:
		print("GUI-A FAIL boot")
		quit(1)
		return

	await _t1_wall_to_minigun()
	await _t2_wall_to_cannon()
	await _t3_demolish_to_tesla()
	await _t4_build_to_wall()
	await _t5_build_to_demolish()
	await _t6_key_w()
	await _t7_key_num_from_wall()
	await _t8_key_num_from_demolish()
	await _t9_continuous()
	await _t10_oscillate()

	_note("RESULT PASS=%d FAIL=%d" % [_pass, _fail])
	_flush()
	quit(1 if _fail > 0 else 0)

# ------------------------------------------------------------
func _boot() -> void:
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene
	if m == null:
		return
	m.prep_timer = 99999.0
	m.gold = 5000
	m.paused = false
	m.path_manager.reset_grid()
	m.selected_cell = Vector2i(-1, -1)
	m.capture_hover_cell = Vector2i(-1, -1)
	await _settle(2)

func _reset() -> void:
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

func _exclusive() -> bool:
	return not (m.terrain_mode != NONE and m.ui.selected_build_type() != "")

# ---------- 真实输入 ----------
func _click_btn(btn) -> void:
	await _click_pos(btn.get_global_rect().get_center())

func _click_card(key: String) -> void:
	var card = m.ui._build_cards.get(key)
	if card == null:
		_note("CARD MISSING %s" % key)
		return
	await _click_pos(card.get_global_rect().get_center())

func _click_cell(cell: Vector2i, y: float = 0.30) -> void:
	var wp := C.grid_to_world(cell.x, cell.y, y)
	var scr: Vector2 = m.world.main_camera.unproject_position(wp)
	await _click_pos(scr)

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

# ---------- 断言/工具 ----------
func _assert(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		_note("PASS | %s%s" % [name, ("  | " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_note("FAIL | %s%s" % [name, ("  | " + detail) if detail != "" else ""])

func _note(t: String) -> void:
	_log.append(t)
	print("V52A | ", t)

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

func _flush() -> void:
	var f := FileAccess.open("res://tests/v052a_gui_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()

# ============================================================
# 测试1：建墙（真实点击按钮）→ 机枪塔（真实点击卡片）→ 点平台
func _t1_wall_to_minigun() -> void:
	await _reset()
	await _click_btn(m.ui.btn_wall)
	var wall_on: bool = m.terrain_mode == WALL
	await _click_card("minigun")
	_assert(wall_on and m.terrain_mode == NONE,
		"T1 点机枪卡片后建墙模式退出", "terrain=%d" % m.terrain_mode)
	_assert(m.ui.selected_build_type() == "minigun", "T1 机枪塔已选中",
		m.ui.selected_build_type())
	_assert(_exclusive(), "T1 两模式不同时激活")
	var t0: int = m.towers.size()
	await _click_cell(C.BUILD_CELLS[0], 0.12)
	_assert(m.towers.size() == t0 + 1, "T1 真实点击平台成功摆放机枪塔",
		"towers=%d→%d" % [t0, m.towers.size()])
	await _shot("01_t1_wall_to_minigun")

# 测试2：建墙 → 重炮塔
func _t2_wall_to_cannon() -> void:
	await _reset()
	await _click_btn(m.ui.btn_wall)
	await _click_card("cannon")
	_assert(m.terrain_mode == NONE and m.ui.selected_build_type() == "cannon",
		"T2 建墙 → 重炮塔：地形退出、重炮选中",
		"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])
	var t0: int = m.towers.size()
	await _click_cell(C.BUILD_CELLS[1], 0.12)
	var ok: bool = m.towers.size() == t0 + 1
	var tt: String = String(m.towers[1].tower_type) if (ok and m.towers.has(1)) else ""
	_assert(ok and tt == "cannon", "T2 成功摆放重炮塔", tt)
	await _shot("02_t2_wall_to_cannon")

# 测试3：拆废墟 → 电磁塔
func _t3_demolish_to_tesla() -> void:
	await _reset()
	await _click_btn(m.ui.btn_demolish)
	await _click_cell(C.R1_CELL, 0.30)
	var sel: bool = m.selected_cell == C.R1_CELL
	await _click_card("tesla")
	_assert(sel and m.terrain_mode == NONE and m.selected_cell == Vector2i(-1, -1),
		"T3 拆废墟（已选 R1）→ 电磁塔：地形退出且选中格清除",
		"terrain=%d selected=%s" % [m.terrain_mode, str(m.selected_cell)])
	_assert(not m.ui.terrain_panel_visible(), "T3 拆除面板已关闭")
	var t0: int = m.towers.size()
	await _click_cell(C.BUILD_CELLS[4], 0.12)
	_assert(m.towers.size() == t0 + 1, "T3 成功摆放电磁塔")
	await _shot("03_t3_demolish_to_tesla")

# 测试4：机枪塔 → 建墙，点地图只建墙不产塔
func _t4_build_to_wall() -> void:
	await _reset()
	await _click_card("minigun")
	var build_on: bool = m.ui.selected_build_type() == "minigun"
	await _click_btn(m.ui.btn_wall)
	_assert(build_on and m.ui.selected_build_type() == "" and m.terrain_mode == WALL,
		"T4 机枪塔 → 建墙：炮塔取消、建墙激活",
		"type='%s' terrain=%d" % [m.ui.selected_build_type(), m.terrain_mode])
	# 必须点一个真正合法的墙位，否则"没产塔"可能只是因为墙也没建成，证明不了路由
	var wcell := _first_legal_wall()
	if wcell == Vector2i(-1, -1):
		_note("T4 找不到合法墙位，改用默认格")
		wcell = C.TACTICAL_WALL_CELLS[0]
	var t0: int = m.towers.size()
	var w0: int = int(m.path_manager.grid.wall_count())
	await _click_cell(wcell, 0.30)
	var w1: int = int(m.path_manager.grid.wall_count())
	_assert(m.towers.size() == t0, "T4 建墙模式下点地图不产塔", "towers=%d" % m.towers.size())
	_assert(w1 == w0 + 1, "T4 同一位置真的执行了建墙（证明走的是地形分支）",
		"wall %d→%d at %s" % [w0, w1, str(wcell)])
	_assert(m.terrain_mode == WALL, "T4 点击后仍在建墙模式")
	await _shot("04_t4_build_to_wall")

# 在战术墙位里找第一个"合法且确实改变路线"的格，用于真实点击验证
func _first_legal_wall() -> Vector2i:
	for c in C.TACTICAL_WALL_CELLS:
		var cell: Vector2i = c
		if m.path_manager.grid.is_wall(cell):
			continue
		var info: Dictionary = m.path_manager.preview_terrain_change("build_wall", cell)
		if bool(info.get("ok", false)) and absf(float(info.get("delta", 0.0))) > 0.01:
			return cell
	return Vector2i(-1, -1)

# 测试5：重炮塔 → 拆废墟
func _t5_build_to_demolish() -> void:
	await _reset()
	await _click_card("cannon")
	await _click_btn(m.ui.btn_demolish)
	_assert(m.ui.selected_build_type() == "" and m.terrain_mode == DEMOLISH,
		"T5 重炮塔 → 拆废墟：炮塔取消、拆除激活",
		"type='%s' terrain=%d" % [m.ui.selected_build_type(), m.terrain_mode])
	await _click_cell(C.R3_CELL, 0.30)
	_assert(m.selected_cell == C.R3_CELL and m.ui.terrain_panel_visible(),
		"T5 拆除模式点击废墟正常弹面板", "selected=%s" % str(m.selected_cell))
	await _shot("05_t5_build_to_demolish")

# 测试6：炮塔建造模式 → 按 W
func _t6_key_w() -> void:
	await _reset()
	await _click_card("minigun")
	await _key(KEY_W)
	_assert(m.terrain_mode == WALL and m.ui.selected_build_type() == "",
		"T6 炮塔模式按 W：退出建造进入建墙",
		"terrain=%d type='%s'" % [m.terrain_mode, m.ui.selected_build_type()])
	await _shot("06_t6_key_w")

# 测试7：建墙 → 数字键 1/2/3
func _t7_key_num_from_wall() -> void:
	await _reset()
	var cases := [[KEY_1, "minigun", "1"], [KEY_2, "cannon", "2"], [KEY_3, "tesla", "3"]]
	for c in cases:
		await _click_btn(m.ui.btn_wall)
		var was_wall: bool = m.terrain_mode == WALL
		await _key(c[0])
		_assert(was_wall and m.terrain_mode == NONE and m.ui.selected_build_type() == String(c[1]),
			"T7 建墙 + 数字键 %s：退出建墙进入%s" % [
				String(c[2]), String(C.TOWERS[c[1]]["name"])],
			"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])
		# 清掉选择，回到可继续下一轮的状态
		await _key(KEY_ESCAPE)
	await _shot("07_t7_key_num_from_wall")

# 测试8：拆废墟 → 数字键 1/2/3
func _t8_key_num_from_demolish() -> void:
	await _reset()
	var cases := [[KEY_1, "minigun", "1"], [KEY_2, "cannon", "2"], [KEY_3, "tesla", "3"]]
	for c in cases:
		await _click_btn(m.ui.btn_demolish)
		var was_demo: bool = m.terrain_mode == DEMOLISH
		await _key(c[0])
		_assert(was_demo and m.terrain_mode == NONE and m.ui.selected_build_type() == String(c[1]),
			"T8 拆废墟 + 数字键 %s：退出拆除进入%s" % [
				String(c[2]), String(C.TOWERS[c[1]]["name"])],
			"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])
		await _key(KEY_ESCAPE)
	await _shot("08_t8_key_num_from_demolish")

# 测试9：连续建造不退化
func _t9_continuous() -> void:
	await _reset()
	await _click_card("minigun")
	var t0: int = m.towers.size()
	var slots := [3, 5, 6]
	for s in slots:
		await _click_cell(C.BUILD_CELLS[s], 0.12)
	_assert(m.towers.size() == t0 + 3, "T9 连续建造三座机枪塔",
		"towers=%d→%d" % [t0, m.towers.size()])
	_assert(m.ui.selected_build_type() == "minigun", "T9 建造后仍保持机枪选择",
		m.ui.selected_build_type())
	await _shot("09_t9_continuous")

# 测试10：反复切换，检查无并存/无预览冲突
func _t10_oscillate() -> void:
	await _reset()
	var bad := 0
	var log_lines: Array[String] = []
	# 交替使用真实点击与真实按键，覆盖两条入口
	var seq: Array = [
		["btn", "wall"], ["card", "minigun"], ["btn", "demolish"], ["key", "2"],
		["btn", "wall"], ["card", "tesla"], ["key", "D"], ["key", "1"],
		["btn", "demolish"], ["key", "3"],
	]
	for step in seq:
		var how := String(step[0])
		var what := String(step[1])
		match how:
			"btn":
				await _click_btn(m.ui.btn_wall if what == "wall" else m.ui.btn_demolish)
			"card":
				await _click_card(what)
			"key":
				if what == "D":
					await _key(KEY_D)
				elif what == "1":
					await _key(KEY_1)
				elif what == "2":
					await _key(KEY_2)
				elif what == "3":
					await _key(KEY_3)
		var exc := _exclusive()
		var ghost: bool = is_instance_valid(m.build_preview)
		# 地形模式下不得存在炮塔幽灵
		var ghost_conflict: bool = ghost and m.terrain_mode != NONE
		if not exc or ghost_conflict:
			bad += 1
		log_lines.append("%s:%s -> terrain=%d build='%s' ghost=%s" % [
			how, what, m.terrain_mode, m.ui.selected_build_type(), str(ghost)])
	for l in log_lines:
		_note("T10 " + l)
	_assert(bad == 0, "T10 十次真实切换无模式并存、无预览冲突",
		"violations=%d steps=%d" % [bad, log_lines.size()])

	# ---- 正/负对照：证明"预览冲突"这条断言不是恒真 ----
	# 正：建造模式下鼠标停在合法平台上，必须有炮塔幽灵与射程环
	await _reset()
	await _click_card("minigun")
	await _move_to(_screen_of_pad(C.BUILD_CELLS[0], 0.12))
	await _settle(5)
	var ghost_build: bool = is_instance_valid(m.build_preview)
	_assert(ghost_build, "T10 正对照：建造模式下平台上有炮塔幽灵预览",
		"ghost=%s" % str(ghost_build))
	await _shot("10b_t10_ghost_positive")
	# 负：同一平台位置切到建墙，幽灵必须立刻消失（防御性闸门生效）
	await _click_btn(m.ui.btn_wall)
	await _move_to(_screen_of_pad(C.BUILD_CELLS[0], 0.12))
	await _settle(5)
	var ghost_wall: bool = is_instance_valid(m.build_preview)
	_assert(not ghost_wall, "T10 负对照：切到建墙后同一平台无炮塔幽灵",
		"ghost=%s terrain=%d" % [str(ghost_wall), m.terrain_mode])
	await _shot("10c_t10_ghost_negative")
	await _shot("10_t10_oscillate")

# 平台的世界坐标 → 屏幕坐标（用于把鼠标停到平台上）
func _screen_of_pad(cell: Vector2i, y: float) -> Vector2:
	var wp := C.grid_to_world(cell.x, cell.y, y)
	return m.world.main_camera.unproject_position(wp)
