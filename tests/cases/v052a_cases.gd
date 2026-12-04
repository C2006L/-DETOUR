extends Node
# ============================================================
# V0.5.2a 建造模式 × 地形模式 互斥专项断言
#
# 覆盖任务书 10 个交互场景中的【状态不变量】部分：
#   同一时刻不允许 (terrain_mode != NONE) 且 (selected_build_type != "")
#   进入任一方必须把另一方彻底退出（含 selected_cell / 面板 / 预览）
#
# 真实鼠标点击与真实按键（W / 1 / 2 / 3）触发的同一批场景
# 由 tests/capture_v052a_gui.gd 在真实窗口中验证，本文件不替代它。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

const NONE := 0
const WALL := 1
const DEMOLISH := 2

var _h = null
var _p: int = 0
var _f: Array[String] = []

func run(h) -> void:
	_h = h
	await _m1_wall_to_minigun(h)
	await _m2_wall_to_cannon(h)
	await _m3_demolish_to_tesla(h)
	await _m4_build_to_wall(h)
	await _m5_build_to_demolish(h)
	await _m6_key_w_equivalent(h)
	await _m7_key_num_from_wall(h)
	await _m8_key_num_from_demolish(h)
	await _m9_continuous_build(h)
	await _m10_oscillate(h)
	await _m11_wall_demolish_switch(h)
	await _m12_defensive_preview_gate(h)
	print("  V052A PASS=%d FAIL=%d" % [_p, _f.size()])

func _ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_p += 1
	else:
		_f.append(name)
	if _h != null:
		_h.ok(cond, name, detail)

func _fresh(h):
	if h.paused:
		await h.ensure_paused(false)
	h.change_scene_to_file("res://main.tscn")
	await h.process_frame
	await h.process_frame
	var m = h.current_scene
	h.main = m
	m.paused = false
	m.wave_active = false
	m.gold = 5000
	m.prep_timer = 99999.0
	m.path_manager.reset_grid()
	m.capture_hover_cell = Vector2i(-1, -1)
	return m

# 互斥核心不变量
func _exclusive(m) -> bool:
	return not (m.terrain_mode != NONE and m.ui.selected_build_type() != "")

func _place(m, slot: int, screen: Vector2 = Vector2(320.0, 320.0)) -> void:
	var pad: Node3D = m.world.build_pads[slot]
	m._handle_world_click(pad.global_position, screen)

# ------------------------------------------------------------
# 测试1：建墙 → 机枪塔
func _m1_wall_to_minigun(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("wall")
	var wall_on: bool = m.terrain_mode == WALL
	m.ui.select_build_type("minigun")
	_ok(wall_on and m.terrain_mode == NONE, "M1a 建墙模式下选中机枪塔后地形模式自动退出",
		"terrain=%d" % m.terrain_mode)
	_ok(m.ui.selected_build_type() == "minigun", "M1b 机枪塔已选中", m.ui.selected_build_type())
	_ok(not m.ui.terrain_panel_visible(), "M1c 地形面板已关闭")
	_ok(m.terrain_op_cell == Vector2i(-1, -1), "M1d 无遗留 terrain_op_cell",
		str(m.terrain_op_cell))
	_ok(_exclusive(m), "M1e 不存在两模式同时激活")
	var t0: int = m.towers.size()
	var g0: int = m.gold
	_place(m, 0)
	_ok(m.towers.size() == t0 + 1, "M1f 点击平台成功摆放机枪塔",
		"towers=%d→%d" % [t0, m.towers.size()])
	_ok(m.gold == g0 - int(C.TOWERS["minigun"]["cost"]), "M1g 扣费正确",
		"gold=%d→%d" % [g0, m.gold])

# 测试2：建墙 → 重炮塔
func _m2_wall_to_cannon(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("wall")
	m.ui.select_build_type("cannon")
	_ok(m.terrain_mode == NONE and m.ui.selected_build_type() == "cannon",
		"M2a 建墙 → 重炮塔：地形退出、重炮选中", "terrain=%d type=%s" % [
			m.terrain_mode, m.ui.selected_build_type()])
	var t0: int = m.towers.size()
	_place(m, 1)
	var built: bool = m.towers.size() == t0 + 1
	var ttype: String = ""
	if built and m.towers.has(1):
		ttype = String(m.towers[1].tower_type)
	_ok(built and ttype == "cannon", "M2b 成功摆放重炮塔", ttype)

# 测试3：拆废墟 → 电磁塔
func _m3_demolish_to_tesla(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("demolish")
	m.capture_hover_cell = C.R1_CELL
	m._update_terrain_preview()
	m._handle_terrain_click(C.grid_to_world(C.R1_CELL.x, C.R1_CELL.y, 0.2))
	var had_sel: bool = m.selected_cell == C.R1_CELL
	m.capture_hover_cell = Vector2i(-1, -1)
	m.ui.select_build_type("tesla")
	_ok(had_sel and m.terrain_mode == NONE, "M3a 拆废墟（已选中 R1）→ 电磁塔：地形退出",
		"terrain=%d" % m.terrain_mode)
	_ok(m.selected_cell == Vector2i(-1, -1), "M3b 选中格已清除", str(m.selected_cell))
	_ok(not m.ui.terrain_panel_visible(), "M3c 拆除面板已关闭")
	_ok(m.ui.selected_build_type() == "tesla", "M3d 电磁塔已选中")
	var t0: int = m.towers.size()
	_place(m, 4)
	_ok(m.towers.size() == t0 + 1, "M3e 成功摆放电磁塔")

# 测试4：机枪塔 → 建墙
func _m4_build_to_wall(h) -> void:
	var m = await _fresh(h)
	m.ui.select_build_type("minigun")
	var build_on: bool = m.ui.selected_build_type() == "minigun"
	m._on_terrain_mode_requested("wall")
	_ok(build_on and m.ui.selected_build_type() == "", "M4a 机枪塔 → 建墙：炮塔选择被取消",
		"'%s'" % m.ui.selected_build_type())
	_ok(m.terrain_mode == WALL, "M4b 建墙模式已激活", "terrain=%d" % m.terrain_mode)
	_ok(_exclusive(m), "M4c 不存在两模式同时激活")
	# 点击地图只执行建墙：走地形分支，不应产出炮塔
	var t0: int = m.towers.size()
	m.capture_hover_cell = C.TACTICAL_WALL_CELLS[0]
	m._update_terrain_preview()
	m._handle_terrain_click(C.grid_to_world(
		C.TACTICAL_WALL_CELLS[0].x, C.TACTICAL_WALL_CELLS[0].y, 0.2))
	m.capture_hover_cell = Vector2i(-1, -1)
	_ok(m.towers.size() == t0, "M4d 建墙模式的点击不会产出炮塔",
		"towers=%d" % m.towers.size())

# 测试5：重炮塔 → 拆废墟
func _m5_build_to_demolish(h) -> void:
	var m = await _fresh(h)
	m.ui.select_build_type("cannon")
	m._on_terrain_mode_requested("demolish")
	_ok(m.ui.selected_build_type() == "" and m.terrain_mode == DEMOLISH,
		"M5a 重炮塔 → 拆废墟：炮塔取消、拆除激活", "type='%s' terrain=%d" % [
			m.ui.selected_build_type(), m.terrain_mode])

# 测试6：炮塔模式 → W 键（W 在 _unhandled_input 里等价于 _on_terrain_mode_requested("wall")）
func _m6_key_w_equivalent(h) -> void:
	var m = await _fresh(h)
	m.ui.select_build_type("minigun")
	m._on_terrain_mode_requested("wall")
	_ok(m.terrain_mode == WALL and m.ui.selected_build_type() == "",
		"M6 W 键路径：退出炮塔建造并进入建墙")

# 测试7：建墙 → 数字键 1/2/3（数字键等价于 ui.select_build_type）
func _m7_key_num_from_wall(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("wall")
	m.ui.select_build_type("minigun")
	_ok(m.terrain_mode == NONE and m.ui.selected_build_type() == "minigun",
		"M7a 建墙 + 数字键 1：退出建墙进入机枪")
	m._on_terrain_mode_requested("wall")
	m.ui.select_build_type("cannon")
	_ok(m.terrain_mode == NONE and m.ui.selected_build_type() == "cannon",
		"M7b 建墙 + 数字键 2：退出建墙进入重炮")
	m._on_terrain_mode_requested("wall")
	m.ui.select_build_type("tesla")
	_ok(m.terrain_mode == NONE and m.ui.selected_build_type() == "tesla",
		"M7c 建墙 + 数字键 3：退出建墙进入电磁")

# 测试8：拆废墟 → 数字键 1/2/3
func _m8_key_num_from_demolish(h) -> void:
	var m = await _fresh(h)
	for pair in [["minigun", "1"], ["cannon", "2"], ["tesla", "3"]]:
		m._on_terrain_mode_requested("demolish")
		m.ui.select_build_type(String(pair[0]))
		_ok(m.terrain_mode == NONE and m.ui.selected_build_type() == String(pair[0]),
			"M8 拆废墟 + 数字键 %s：退出拆除进入对应炮塔" % String(pair[1]),
			"terrain=%d type=%s" % [m.terrain_mode, m.ui.selected_build_type()])

# 测试9：炮塔连续建造不退化
func _m9_continuous_build(h) -> void:
	var m = await _fresh(h)
	m.ui.select_build_type("minigun")
	var t0: int = m.towers.size()
	_place(m, 3)
	_ok(m.towers.size() == t0 + 1, "M9a 第一座机枪塔建成")
	_ok(m.ui.selected_build_type() == "minigun", "M9b 建成后仍保持机枪选择（不自动退出）",
		m.ui.selected_build_type())
	_place(m, 5)
	_place(m, 6)
	_ok(m.towers.size() == t0 + 3, "M9c 连续建造三座成功", "towers=%d→%d" % [
		t0, m.towers.size()])

# 测试10：反复切换
func _m10_oscillate(h) -> void:
	var m = await _fresh(h)
	var bad := 0
	var seq: Array = [
		["wall"], ["minigun"], ["demolish"], ["cannon"], ["wall"], ["tesla"],
		["demolish"], ["minigun"], ["wall"], ["demolish"],
	]
	var i := 0
	for step in seq:
		var s: String = String(step[0])
		if s == "wall" or s == "demolish":
			m._on_terrain_mode_requested(s)
		else:
			m.ui.select_build_type(s)
		if not _exclusive(m):
			bad += 1
		# 地形模式下炮塔预览必须不存在
		if m.terrain_mode != NONE and is_instance_valid(m.build_preview):
			bad += 1
		i += 1
	_ok(bad == 0, "M10 十次反复切换后无一次两模式并存", "violations=%d steps=%d" % [bad, i])

# WALL ↔ DEMOLISH 切换不残留（任务书第四节要求）
func _m11_wall_demolish_switch(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("demolish")
	m.capture_hover_cell = C.R1_CELL
	m._update_terrain_preview()
	m._handle_terrain_click(C.grid_to_world(C.R1_CELL.x, C.R1_CELL.y, 0.2))
	var sel_before: bool = m.selected_cell == C.R1_CELL
	m.capture_hover_cell = Vector2i(-1, -1)
	m._on_terrain_mode_requested("wall")
	_ok(sel_before and m.selected_cell == Vector2i(-1, -1),
		"M11a 拆废墟→建墙：selected_cell 不残留", str(m.selected_cell))
	_ok(not m.ui.terrain_panel_visible(), "M11b 拆废墟→建墙：面板不残留")
	_ok(m.terrain_op_cell == Vector2i(-1, -1), "M11c 无遗留 terrain_op_cell")
	m._on_terrain_mode_requested("demolish")
	_ok(m.selected_cell == Vector2i(-1, -1) and not m.ui.terrain_panel_visible(),
		"M11d 切回拆除模式不会自动复活旧面板")

# 防御性闸门：即使 UI 侧被强行置为有选中，地形模式下也不得显示炮塔预览
func _m12_defensive_preview_gate(h) -> void:
	var m = await _fresh(h)
	m._on_terrain_mode_requested("wall")
	# 绕过信号直接写私有字段，模拟"遗漏入口"造成的非法状态
	m.ui._selected_build_type = "minigun"
	m._preview_type = "minigun"
	m._update_build_preview()
	_ok(not is_instance_valid(m.build_preview) and m._preview_type == "",
		"M12a 地形模式下 _update_build_preview 强制隐藏炮塔预览",
		"preview=%s type='%s'" % [str(m.build_preview), m._preview_type])
	# 复原，避免影响后续用例
	m.ui._selected_build_type = ""
	m.ui._refresh_build_cards()
	m._cancel_terrain_mode()
