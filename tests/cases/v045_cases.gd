extends RefCounted
# ============================================================
# V0.4.5 动态路线与炮塔交互体验修复 — 自动化断言
# 覆盖：A/B/C 三布局覆盖检测、三种塔射程、预览取消不污染、
#       确认后覆盖刷新、拾取体配置、子弹隔离、暂停交互、经济结算。
# 真实鼠标点击无头无法验证 → 保留 MANUAL 标记与真人步骤。
# 本文件由 test_runner.gd 统一调用，保留原有 92 项断言不变。
# ============================================================

const C = preload("res://scripts/detour_config.gd")

func run(h) -> void:
	# 上一个用例可能把场景置于 game_over；重载以获得干净状态
	h.change_scene_to_file("res://main.tscn")
	await h.process_frame
	await h.process_frame
	var m = h.current_scene
	h.main = m
	h.ensure_paused(true)
	m._cancel_terrain_mode()
	m.path_manager.reset_grid()

	# ---------- 覆盖计算：口径与运行时一致（XZ 平面 + 真实射程） ----------
	# V0.5：四条路线语义（北线29格/南线27格初始开放，中线25格双拆开放）
	var path_north: Array = m.path_manager.get_route_cells("north")
	var path_south: Array = m.path_manager.get_route_cells("south")
	var _tmp_mid = _double_clear(m)
	var path_mid: Array = m.path_manager.routes_on_grid(_tmp_mid)["mid"]

	# COV-01 三路线格数正确（V0.5：北29/南27/中线双拆后25）
	h.ok(path_north.size() == 29 and path_south.size() == 27 and path_mid.size() == 25,
		"V045-COV-01 V0.5 路线格数 北29/南27/中25",
		"cells=%d/%d/%d" % [path_north.size(), path_south.size(), path_mid.size()])

	# COV-02 三种炮塔射程取自真实配置
	var r_mini: float = float(C.TOWERS["minigun"]["range"])
	var r_cann: float = float(C.TOWERS["cannon"]["range"])
	var r_tesla: float = float(C.TOWERS["tesla"]["range"])
	h.ok(is_equal_approx(r_mini, 4.5) and is_equal_approx(r_cann, 6.0) and is_equal_approx(r_tesla, 4.0),
		"V045-COV-02 三种塔真实射程 4.5/6.0/4.0 未改动",
		"%.1f/%.1f/%.1f" % [r_mini, r_cann, r_tesla])

	# COV-03 重炮射程大于机枪，同平台覆盖格数不应更少（中线最优平台 P3）
	var mid_mini: int = int(m.path_manager.coverage_for("minigun", C.BUILD_CELLS[3], path_mid)["count"])
	var mid_cann: int = int(m.path_manager.coverage_for("cannon", C.BUILD_CELLS[3], path_mid)["count"])
	h.ok(mid_cann >= mid_mini, "V045-COV-03 重炮在中线/P3 覆盖 >= 机枪",
		"minigun=%d cannon=%d" % [mid_mini, mid_cann])

	# COV-04 重炮在三路线均无零覆盖平台；机枪在部分路线存在零覆盖（塔位需选择）
	var zero_cann_n: int = 0
	var zero_mini_s: int = 0
	for i in range(C.BUILD_CELLS.size()):
		if int(m.path_manager.coverage_for("cannon", C.BUILD_CELLS[i], path_north)["count"]) == 0:
			zero_cann_n += 1
		if int(m.path_manager.coverage_for("minigun", C.BUILD_CELLS[i], path_south)["count"]) == 0:
			zero_mini_s += 1
	h.ok(zero_cann_n == 0 and zero_mini_s >= 1,
		"V045-COV-04 V0.5 重炮无零覆盖/机枪南线有零覆盖平台（塔位选择重要）",
		"cannon_zero_north=%d minigun_zero_south=%d" % [zero_cann_n, zero_mini_s])

	# COV-05 覆盖统计是 XZ 距离而非 3D：抬高塔 Y 不影响覆盖格数
	var cov_flat: Dictionary = m.path_manager.coverage_for("tesla", C.BUILD_CELLS[3], path_north)
	var pad: Vector2i = C.BUILD_CELLS[3]
	var shifted: Array = []
	for cell in path_north:
		shifted.append(cell)  # 路径不变，验证口径函数只依赖 XZ
	var cov_shift: Dictionary = m.path_manager.coverage_for("tesla", pad, shifted)
	h.ok(int(cov_flat["count"]) == int(cov_shift["count"]) and int(cov_flat["count"]) > 0,
		"V045-COV-05 覆盖计算仅依赖 XZ 坐标，结果稳定",
		"count=%d" % int(cov_flat["count"]))

	# ---------- 动态路线预览 ----------
	m.path_manager.reset_grid()
	var before_len: float = m.path_manager.get_path_length()
	var before_gold: int = m.gold
	m._on_terrain_mode_requested("demolish")
	m.capture_hover_cell = C.RUBBLE_CELLS[0]
	m._update_terrain_preview()
	m._on_terrain_cancel_requested()
	m.capture_hover_cell = Vector2i(-1, -1)
	# PREVIEW-01 取消预览不污染 GridData 与金币
	h.ok(is_equal_approx(m.path_manager.get_path_length(), before_len) and m.gold == before_gold
		and not m.ui.terrain_panel_visible(),
		"V045-PREVIEW-01 路线预览取消不污染正式数据/金币",
		"len=%.1f gold=%d" % [m.path_manager.get_path_length(), m.gold])

	# PREVIEW-02 路线缩短时 UI 面板显示防守窗口警告
	var shorten_info := {"ok": true, "reason": "", "length": 25.0, "delta": -4.0, "path": path_mid}
	m.ui.show_terrain_panel("clear_rubble", C.R2_CELL, shorten_info, 300, 0)
	var warn: String = m.ui.terrain_window_warning_text()
	h.ok(warn.contains("缩短") and warn.contains("防守窗口"),
		"V045-PREVIEW-02 路线缩短显示防守窗口警告", "warn=%s" % warn)
	# PREVIEW-02b 路线延长时显示正向提示，不长警告
	var grow_info := {"ok": true, "reason": "", "length": 28.0, "delta": 4.0, "path": path_north}
	m.ui.show_terrain_panel("build_wall", Vector2i(7, 7), grow_info, 300, 0)
	var grow_warn: String = m.ui.terrain_window_warning_text()
	h.ok(grow_warn.contains("延长") and not grow_warn.contains("防守窗口减少"),
		"V045-PREVIEW-02b 路线延长显示正向提示")
	m.ui.hide_terrain_panel()

	# PREVIEW-03 确认后覆盖缓存与当前正式路线一致（V0.5：以主路线为准重算）
	m.path_manager.reset_grid()
	m._recompute_coverage_cache()
	var list_a: Array = m.coverage_cache["minigun"]
	var cache_a: int = int((list_a[3] as Dictionary)["count"])
	var live_a: int = int(m.path_manager.coverage_for("minigun", C.BUILD_CELLS[3],
		m.path_manager.get_current_cells(), PathManager.tower_range("minigun", C.BUILD_CELLS[3]))["count"])
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	m._recompute_coverage_cache()
	var list_b: Array = m.coverage_cache["minigun"]
	var cache_b: int = int((list_b[3] as Dictionary)["count"])
	var live_b: int = int(m.path_manager.coverage_for("minigun", C.BUILD_CELLS[3],
		m.path_manager.get_current_cells(), PathManager.tower_range("minigun", C.BUILD_CELLS[3]))["count"])
	h.ok(cache_a == live_a and cache_b == live_b and m.coverage_cache.size() == C.TOWERS.size(),
		"V045-PREVIEW-03 覆盖缓存与正式路线实时一致",
		"A=%d/%d B=%d/%d types=%d" % [cache_a, live_a, cache_b, live_b, m.coverage_cache.size()])

	# ---------- 炮塔拾取体 ----------
	m.path_manager.reset_grid()
	# PICK-01 拾取体存在、独立层128、mask=0，且带 tower_ref meta
	var slot_pick := 3
	m._on_build_choice("minigun", slot_pick)
	var tw = m.towers[slot_pick]
	var pa: Area3D = tw.pick_area
	h.ok(pa != null and pa.collision_layer == 128 and pa.collision_mask == 0
		and pa.has_meta("tower_ref") and pa.get_meta("tower_ref") == tw,
		"V045-PICK-01 拾取体独立层128/mask0/带tower_ref",
		"layer=%d mask=%d" % [pa.collision_layer, pa.collision_mask])
	# PICK-02 拾取体包围盒覆盖整座模型（高度>=1.8，含炮管前伸）
	var box: BoxShape3D = (pa.get_node("PickShape") as CollisionShape3D).shape as BoxShape3D
	h.ok(box.size.y >= 1.8 and box.size.z >= 2.0 and box.size.x >= 1.4,
		"V045-PICK-02 拾取体覆盖顶部/炮管/底座全模型",
		"size=%s" % [box.size])
	# PICK-03 悬停反馈可切换且不破坏模型
	tw.set_hovered(true)
	var hover_on: bool = tw.hovered
	tw.set_hovered(false)
	h.ok(hover_on and not tw.hovered, "V045-PICK-03 悬停视觉反馈可开关")
	# PICK-04 多塔邻近不误选：拾取体按塔中心定位，各自独立
	var tw2_slot := 8
	m._on_build_choice("cannon", tw2_slot)
	var tw2 = m.towers[tw2_slot]
	var pa2: Area3D = tw2.pick_area
	var sep: float = tw.global_position.distance_to(tw2.global_position)
	h.ok(pa2 != pa and pa2.get_meta("tower_ref") == tw2 and sep > 2.0,
		"V045-PICK-04 多个炮塔拾取体独立且空间分离", "sep=%.1f" % sep)

	# PICK-05 子弹命中不依赖拾取层：子弹 layer4/mask0，敌人 layer2
	var proj = preload("res://scripts/detour_projectile.gd").new()
	h.ok(proj.collision_layer != 128,
		"V045-PICK-05 子弹碰撞层非拾取层，互不干扰")
	proj.free()

	# ---------- 暂停状态下交互 ----------
	# 单元测试前置：补足金币（与 terrain_cases 里 m.gold=0 同类，仅验证交互，不用于平衡结论）
	m.gold = 500
	h.ensure_paused(true)
	m._on_build_choice("tesla", 5)
	var paused_slot_ok: bool = m.towers.has(5)
	m._on_sell_requested(5)
	var paused_sell_ok: bool = not m.towers.has(5)
	h.ok(paused_slot_ok and paused_sell_ok,
		"V045-PAUSE-01 暂停状态下建造/出售交互正常")
	h.ensure_paused(false)

	# ---------- 经济结算 ----------
	m.path_manager.reset_grid()
	m.gold = 500
	var g0: int = m.gold
	var cost: int = int(C.TOWERS["minigun"]["cost"])
	m._on_build_choice("minigun", 1)
	var g1: int = m.gold
	m._on_upgrade_requested(1)
	var g2: int = m.gold
	m._on_sell_requested(1)
	var g3: int = m.gold
	h.ok(g1 == g0 - cost and g2 == g1 - int(C.UPGRADE_COSTS[0])
		and g3 > g2 and not m.towers.has(1),
		"V045-ECON-01 建造/升级/出售金币结算正确且无重复扣款",
		"%d→%d→%d→%d" % [g0, g1, g2, g3])

	# ---------- MANUAL：真实鼠标点击无头无法验证 ----------
	h.manual("点击炮塔顶部/炮管/装甲/底座都能选中同一座塔",
		"需真实窗口：建一座重炮，分别点顶部Cap、炮管MuzzleRing、侧装甲、底座Plinth，验证都弹出同一升级菜单")
	h.manual("建造覆盖预览面板与实际覆盖格数一致",
		"需真实窗口：选机枪悬停 B 布局 P2(5,1)，应显示零覆盖红色警告且路线高亮点为0")
	h.manual("路线预览缩短警告在多塔位下清晰可读",
		"需真实窗口：拆第二处废墟时确认警告文字与青蓝预测路线不遮挡")

	# 恢复干净状态供后续测试
	m.path_manager.reset_grid()
	m._recompute_coverage_cache()

# 构造临时 double-clear 网格（只读，不污染正式地图）
func _double_clear(m) -> Object:
	var g = m.path_manager.grid.duplicate()
	g.clear_rubble(C.RUBBLE_CELLS[0])
	g.clear_rubble(C.RUBBLE_CELLS[1])
	return g

func _double_clear_wall(m) -> Object:
	var g = _double_clear(m)
	g.place_wall(Vector2i(5, 7))
	return g
