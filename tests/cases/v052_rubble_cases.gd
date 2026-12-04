extends Node
# ============================================================
# V0.5.2 废墟选中（Bug 2）专项断言
# 覆盖：hovered/selected 分离、面板不因鼠标移出而消失、
#       取消路径（点空地 / 取消按钮 / ESC）、确认拆除、
#       固定障碍不可拆、R1+R2 双拆开中线、R3/R4 不改路线。
# 真实鼠标移动与按钮点击由 GUI 脚本 capture_v052_gui.gd 验证。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var _h = null
var _p: int = 0
var _f: Array[String] = []

func run(h) -> void:
	_h = h
	await _sel_persist(h)
	await _sel_cancel_paths(h)
	await _sel_confirm(h)
	await _sel_fixed_obstacle(h)
	await _sel_route_effects(h)
	print("  V052-RUBBLE PASS=%d FAIL=%d" % [_p, _f.size()])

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
	m.gold = 500
	m.path_manager.reset_grid()
	m.capture_hover_cell = Vector2i(-1, -1)
	return m

func _enter_demolish(m) -> void:
	m._on_terrain_mode_requested("demolish")

func _click_cell(m, cell: Vector2i) -> void:
	m.capture_hover_cell = cell
	m._update_terrain_preview()
	m._handle_terrain_click(C.grid_to_world(cell.x, cell.y, 0.2))

# “把鼠标移到某格”＝只更新悬停预览，不点击
func _hover_cell(m, cell: Vector2i) -> void:
	m.capture_hover_cell = cell
	m._update_terrain_preview()

# ------------------------------------------------------------
# 1) 选中持久性：鼠标移开目标后，面板与选中态都不消失
func _sel_persist(h) -> void:
	var m = await _fresh(h)
	_enter_demolish(m)
	_click_cell(m, C.R1_CELL)
	_ok(m.selected_cell == C.R1_CELL and m.ui.terrain_panel_visible(),
		"V052-SEL01 点击废墟后进入选中态并弹出固定面板",
		"selected=%s panel=%s" % [str(m.selected_cell), str(m.ui.terrain_panel_visible())])
	# 鼠标移到空地上（模拟移向面板的路径）
	_hover_cell(m, Vector2i(2, 2))
	_ok(m.selected_cell == C.R1_CELL and m.ui.terrain_panel_visible(),
		"V052-SEL02 鼠标移到空地：选中态与面板都不消失（原 Bug 核心）",
		"selected=%s panel=%s" % [str(m.selected_cell), str(m.ui.terrain_panel_visible())])
	# 鼠标移到另一处废墟：仍不应改变已选对象
	_hover_cell(m, C.R3_CELL)
	_ok(m.selected_cell == C.R1_CELL and m.ui.terrain_panel_visible(),
		"V052-SEL03 鼠标悬停另一处废墟：不会改掉已选对象",
		"selected=%s" % str(m.selected_cell))
	# 多次刷新不应吞掉状态
	for i in range(20):
		_hover_cell(m, Vector2i(2, 2))
	_ok(m.selected_cell == C.R1_CELL and m.ui.terrain_panel_visible(),
		"V052-SEL04 连续 20 帧鼠标在空地：面板保持可见")
	_ok(m.ui.terrain_confirm_enabled(),
		"V052-SEL05 合法废墟的确认按钮可用")
	m.capture_hover_cell = Vector2i(-1, -1)

# ------------------------------------------------------------
# 2) 取消路径
func _sel_cancel_paths(h) -> void:
	var m = await _fresh(h)
	_enter_demolish(m)
	_click_cell(m, C.R2_CELL)
	_ok(m.selected_cell == C.R2_CELL, "V052-CAN01 前置：已选中 R2")
	# 点空白地面 → 取消选择，但仍在拆除模式
	m._handle_terrain_click(C.grid_to_world(2, 2, 0.2))
	_ok(m.selected_cell == Vector2i(-1, -1) and not m.ui.terrain_panel_visible()
		and m.terrain_mode == m.TerrainMode.DEMOLISH,
		"V052-CAN02 点击空白地面取消选择且仍留在拆除模式",
		"selected=%s mode=%d" % [str(m.selected_cell), m.terrain_mode])
	# 取消按钮（UI 信号入口）
	_click_cell(m, C.R2_CELL)
	m._on_terrain_cancel_requested()
	_ok(m.selected_cell == Vector2i(-1, -1) and not m.ui.terrain_panel_visible()
		and m.terrain_mode == m.TerrainMode.NONE,
		"V052-CAN03 取消按钮清除选择并退出拆除模式")
	# ESC 等价路径（_unhandled_input 对 ESC 调用的就是 _cancel_terrain_mode）
	_enter_demolish(m)
	_click_cell(m, C.R2_CELL)
	m._cancel_terrain_mode()
	_ok(m.selected_cell == Vector2i(-1, -1) and not m.ui.terrain_panel_visible(),
		"V052-CAN04 ESC 路径清除选择并关闭面板")
	m.capture_hover_cell = Vector2i(-1, -1)

# ------------------------------------------------------------
# 3) 确认拆除
func _sel_confirm(h) -> void:
	var m = await _fresh(h)
	_enter_demolish(m)
	var g0: int = m.gold
	_click_cell(m, C.R1_CELL)
	# 模拟"鼠标移到面板上再点确认"：中途移开鼠标
	_hover_cell(m, Vector2i(2, 2))
	m._on_terrain_confirm_requested()
	_ok(m.gold == g0 + C.RUBBLE_REWARD,
		"V052-CFM01 确认拆除获得 +20 金", "gold=%d→%d" % [g0, m.gold])
	_ok(not m.path_manager.grid.can_clear_rubble(C.R1_CELL),
		"V052-CFM02 该废墟已不可再拆")
	_ok(not m.ui.terrain_panel_visible() and m.selected_cell == Vector2i(-1, -1),
		"V052-CFM03 确认后面板关闭、选中态清除")
	# 重复确认不应再次加钱
	var g1: int = m.gold
	m._on_terrain_confirm_requested()
	_ok(m.gold == g1, "V052-CFM04 重复确认不重复发奖")
	m.capture_hover_cell = Vector2i(-1, -1)

# ------------------------------------------------------------
# 4) 固定障碍不可拆（不能出现拆除面板）
func _sel_fixed_obstacle(h) -> void:
	var m = await _fresh(h)
	_enter_demolish(m)
	var obstacle: Vector2i = C.STATIC_OBSTACLE_CELLS[0]
	var g0: int = m.gold
	_click_cell(m, obstacle)
	_ok(m.selected_cell == Vector2i(-1, -1) and not m.ui.terrain_panel_visible(),
		"V052-FIX01 点击固定障碍不产生选中态与拆除面板",
		"cell=%s selected=%s" % [str(obstacle), str(m.selected_cell)])
	_ok(m.gold == g0, "V052-FIX02 固定障碍不发放拆除奖励")
	# 所有静态障碍都应拒绝拆除
	var bad := 0
	for cell in C.STATIC_OBSTACLE_CELLS:
		if m.path_manager.grid.can_clear_rubble(cell):
			bad += 1
	_ok(bad == 0, "V052-FIX03 全部静态障碍均不可拆", "violations=%d" % bad)
	m.capture_hover_cell = Vector2i(-1, -1)

# ------------------------------------------------------------
# 5) 拆除对路线的影响：R1+R2 开中线；R3/R4 不改路线
func _sel_route_effects(h) -> void:
	var m = await _fresh(h)
	_enter_demolish(m)
	var len0: float = m.path_manager.get_path_length()
	_ok(not m.path_manager.routes_on_grid(m.path_manager.grid).has("mid"),
		"V052-RTE01 初始中线关闭")
	# 单拆 R1：中线仍关
	_click_cell(m, C.R1_CELL)
	m._on_terrain_confirm_requested()
	_ok(not m.path_manager.routes_on_grid(m.path_manager.grid).has("mid")
		and is_equal_approx(m.path_manager.get_path_length(), len0),
		"V052-RTE02 仅拆 R1 中线仍关闭、路线不变",
		"len=%.1f" % m.path_manager.get_path_length())
	# 再拆 R2：中线开放
	_click_cell(m, C.R2_CELL)
	m._on_terrain_confirm_requested()
	_ok(m.path_manager.routes_on_grid(m.path_manager.grid).has("mid"),
		"V052-RTE03 R1+R2 双拆后中线开放")
	# R3/R4 拆除不改变任何路线长度
	var before_len: float = m.path_manager.get_path_length()
	var before_routes: Dictionary = m.path_manager.routes_on_grid(m.path_manager.grid)
	_click_cell(m, C.R3_CELL)
	m._on_terrain_confirm_requested()
	_click_cell(m, C.R4_CELL)
	m._on_terrain_confirm_requested()
	var after_routes: Dictionary = m.path_manager.routes_on_grid(m.path_manager.grid)
	var same_routes: bool = before_routes.size() == after_routes.size()
	if same_routes:
		for k in before_routes:
			if not after_routes.has(k):
				same_routes = false
				break
	_ok(same_routes and is_equal_approx(m.path_manager.get_path_length(), before_len),
		"V052-RTE04 拆 R3/R4 不改变路线集合与当前路线长度",
		"len=%.1f→%.1f routes=%s" % [before_len, m.path_manager.get_path_length(), str(after_routes.keys())])
	# 四处都能拆且各给 20 金
	_ok(not m.path_manager.grid.can_clear_rubble(C.R3_CELL)
		and not m.path_manager.grid.can_clear_rubble(C.R4_CELL),
		"V052-RTE05 R3/R4 拆除成功")
	m.capture_hover_cell = Vector2i(-1, -1)
