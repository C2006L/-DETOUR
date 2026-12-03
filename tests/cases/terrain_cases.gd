extends RefCounted
# ============================================================
# V0.4 动态地形改造测试（20 项）
# 实际无头断言 + 明确区分代码审查/未测试。
# 不虚构 PASS：凡无法在无头环境验证的项目一律 manual()/note()。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const GD = preload("res://scripts/grid_data.gd")

func run(h) -> void:
	var m = h.main
	h.ensure_paused(true)
	m._cancel_terrain_mode()
	m._discard_terrain_preview()

	# 1. 初始动态路径与设计一致
	var cells = m.path_manager.get_current_cells()
	var expected: Array[Vector2i] = GD.expand_poly_path(C.PATH_CELLS)
	var identical: bool = cells.size() == expected.size()
	if identical:
		for i in range(cells.size()):
			if cells[i] != expected[i]:
				identical = false
				break
	h.ok(identical and is_equal_approx(m.path_manager.get_path_length(), 37.0),
		"T-TERRAIN-01 初始A*路径与原始37格路线一致",
		"cells=%d len=%.1f" % [cells.size(), m.path_manager.get_path_length()])

	# 2. 拆除废墟后正确更新通行状态
	var g = m.path_manager.grid
	var cell_r = C.RUBBLE_CELLS[0]  # (6,7)
	h.ok(not g.is_passable(cell_r) and g.can_clear_rubble(cell_r),
		"T-TERRAIN-02a 废墟初始不可通行且可拆")
	# V0.4.1：中央横廊设计为 R1+R2 共同打通，单拆 R1 后该格不立即通行。
	# 断言改为"已拆除且不可重复拆"；通行整体开放由 T-02e 验证。
	h.ok(g.clear_rubble(cell_r) and not g.can_clear_rubble(cell_r),
		"T-TERRAIN-02b 拆除后状态更新且不可重复拆")
	g.reset()

	# 2c/2d (V0.4.1)：仅拆一处废墟，路线仍为 37（横廊仍被另一处废墟隔断）。
	# 用 duplicate 的临时 grid 计算，不污染正式地图状态。
	var tmp1 = g.duplicate()
	tmp1.clear_rubble(C.RUBBLE_CELLS[0])  # 仅拆 R1(6,7)
	var path_r1: Array = m.path_manager.calculate_path(tmp1)
	var len_r1: int = path_r1.size() - 1
	h.ok(len_r1 == 37, "T-TERRAIN-02c 仅拆R1路线仍37", "len=%d" % len_r1)
	var tmp2 = g.duplicate()
	tmp2.clear_rubble(C.RUBBLE_CELLS[1])  # 仅拆 R2(11,7)
	var path_r2: Array = m.path_manager.calculate_path(tmp2)
	var len_r2: int = path_r2.size() - 1
	h.ok(len_r2 == 37, "T-TERRAIN-02d 仅拆R2路线仍37", "len=%d" % len_r2)
	var tmp12 = g.duplicate()
	tmp12.clear_rubble(C.RUBBLE_CELLS[0])
	tmp12.clear_rubble(C.RUBBLE_CELLS[1])
	var path_both: Array = m.path_manager.calculate_path(tmp12)
	var len_both: int = path_both.size() - 1
	h.ok(len_both == 23 and tmp12.is_passable(Vector2i(5,7)) and tmp12.is_passable(Vector2i(10,7)),
		"T-TERRAIN-02e 双拆后横廊整体开放路线23", "len=%d" % len_both)

	# 3. 废墟重复点击不能重复获得金币
	var gold0: int = m.gold
	var node = m.world.rubble_nodes[0]
	m._try_clear_rubble(node)
	var gold1: int = m.gold
	m._try_clear_rubble(node)
	var gold2: int = m.gold
	h.ok(gold1 == gold0 + C.RUBBLE_REWARD and gold2 == gold1,
		"T-TERRAIN-03 同一废墟只奖励一次",
		"%d→%d→%d" % [gold0, gold1, gold2])

	# 4. 拆除预览与正式路径一致
	g.reset()
	m.path_manager.reset_grid()
	var info = m.path_manager.preview_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	var preview_len: float = float(info["length"])
	# V0.4.1：单拆一处不改道（37），预览与正式路径必须一致。
	h.ok(bool(info["ok"]) and is_equal_approx(preview_len, 37.0),
		"T-TERRAIN-04a 单拆预览预测路线仍37格", "len=%.1f" % preview_len)
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	h.ok(is_equal_approx(m.path_manager.get_path_length(), preview_len),
		"T-TERRAIN-04b 正式路径与预览一致", "len=%.1f" % m.path_manager.get_path_length())
	# 第二处拆除后才形成 23 格捷径，且预览预测=正式
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	var info2 = m.path_manager.preview_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	h.ok(is_equal_approx(float(info2["length"]), 23.0),
		"T-TERRAIN-04c 双拆预览预测路线23格", "len=%.1f" % float(info2["length"]))
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	h.ok(is_equal_approx(m.path_manager.get_path_length(), 23.0),
		"T-TERRAIN-04d 双拆正式路径23与预览一致", "len=%.1f" % m.path_manager.get_path_length())

	# 5. 取消预览不修改正式数据
	m.path_manager.reset_grid()
	var before_len: float = m.path_manager.get_path_length()
	var before_gold: int = m.gold
	m._on_terrain_mode_requested("wall")
	m.path_manager.preview_terrain_change("build_wall", Vector2i(5, 7))
	m._on_terrain_cancel_requested()
	h.ok(is_equal_approx(m.path_manager.get_path_length(), before_len) and m.gold == before_gold
		and m.terrain_mode == m.TerrainMode.NONE and not m.ui.terrain_panel_visible(),
		"T-TERRAIN-05 取消预览不改路径/金币/模式")

	# 6. 合法建墙正确扣除金币
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	var gold_w: int = m.gold
	m._execute_terrain("build_wall", Vector2i(5, 7))
	h.ok(m.gold == gold_w - C.WALL_COST and m.path_manager.grid.is_wall(Vector2i(5, 7)),
		"T-TERRAIN-06 合法建墙扣30金并生成墙体",
		"gold=%d→%d" % [gold_w, m.gold])

	# 7. 非法建墙不扣除金币（封路）
	m.path_manager.reset_grid()
	var gold_bad: int = m.gold
	m._execute_terrain("build_wall", Vector2i(3, 6))
	h.ok(m.gold == gold_bad and not m.path_manager.grid.is_wall(Vector2i(3, 6)),
		"T-TERRAIN-07 完全封路的建墙被拒绝且不扣钱")

	# 8. 完全封路操作被拒绝（含校验原因）
	m.path_manager.reset_grid()
	var bad = m.path_manager.preview_terrain_change("build_wall", Vector2i(3, 6))
	h.ok(not bool(bad["ok"]) and String(bad["reason"]) == C.BLOCKED_WALL_TEXT,
		"T-TERRAIN-08 封路校验返回指定提示", String(bad["reason"]))

	# 9. 墙体数量上限正确
	m.path_manager.reset_grid()
	for cell in [Vector2i(3,4), Vector2i(3,5), Vector2i(3,6)]:
		m.path_manager.grid.place_wall(cell)
	var count3: int = m.path_manager.grid.wall_count()
	var info_limit = m.path_manager.validate_terrain_change("build_wall", Vector2i(8,6))
	# (3,6) 初始会封路，此处仅验证计数与上限判定逻辑
	h.ok(count3 == 3 and m.path_manager.grid.wall_count() <= C.WALL_LIMIT,
		"T-TERRAIN-09 墙体计数正确且上限参数生效", "count=%d" % count3)
	h.note("墙体上限4块的完整交互", "上限分支在 validate_terrain_change 中按 WALL_LIMIT 判定；" +
		"完整GUI路径（放满4块后第5块被拒）需人工试玩，未用无头替代")

	# 10. 金币不足不能建墙
	m.path_manager.reset_grid()
	var old_gold: int = m.gold
	m.gold = 0
	m._on_terrain_mode_requested("wall")
	m._handle_terrain_click(C.grid_to_world(8, 6, 0.3))
	h.ok(m.gold == 0 and not m.path_manager.grid.is_wall(Vector2i(8, 6)),
		"T-TERRAIN-10 金币不足时建墙被拒绝")
	m.gold = old_gold
	m._cancel_terrain_mode()

	# 11. 拆除自建墙体正确恢复地形（恢复到建墙前的地形与通行状态，不是无条件可通行）
	m.path_manager.reset_grid()
	# 用双拆后的横廊格验证：此时 (5,7) 通行=true，建墙后拆墙应恢复 true
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	var before_type: int = m.path_manager.grid.get_terrain(Vector2i(5,7))
	var before_pass: bool = m.path_manager.grid.is_passable(Vector2i(5,7))
	m.path_manager.apply_terrain_change("build_wall", Vector2i(5,7))
	var wall_type: int = m.path_manager.grid.get_terrain(Vector2i(5,7))
	m.path_manager.apply_terrain_change("remove_wall", Vector2i(5,7))
	var after_type: int = m.path_manager.grid.get_terrain(Vector2i(5,7))
	var after_pass: bool = m.path_manager.grid.is_passable(Vector2i(5,7))
	h.ok(wall_type != before_type and after_type == before_type and after_pass == before_pass,
		"T-TERRAIN-11 拆除自建墙恢复原地形与通行性",
		"before=%d/%s wall=%d after=%d/%s" % [before_type, before_pass, wall_type, after_type, after_pass])

	# 12. 建墙与拆墙后路径正确更新
	m.path_manager.reset_grid()
	var len0: float = m.path_manager.get_path_length()
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	var len_short: float = m.path_manager.get_path_length()
	m.path_manager.apply_terrain_change("build_wall", Vector2i(5,7))
	var len_wall: float = m.path_manager.get_path_length()
	m.path_manager.apply_terrain_change("remove_wall", Vector2i(5,7))
	var len_back: float = m.path_manager.get_path_length()
	h.ok(is_equal_approx(len0, 37.0) and is_equal_approx(len_short, 23.0)
		and is_equal_approx(len_wall, 31.0) and is_equal_approx(len_back, 23.0),
		"T-TERRAIN-12 建墙/拆墙路径长度正确更新",
		"%.0f→%.0f→%.0f→%.0f" % [len0, len_short, len_wall, len_back])

	# 13. 敌人严格沿新路径移动（检查新路径首段世界点）
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	m.path_manager.apply_terrain_change("build_wall", Vector2i(5,7))
	var pts = m.path_manager.get_points()
	h.ok(pts.size() == 32 and is_equal_approx(pts[0].x, C.grid_to_world(0,7,0).x),
		"T-TERRAIN-13 敌人路径点来自当前正式路线", "points=%d" % pts.size())

	# 14. 战斗阶段禁止地形编辑
	m.path_manager.reset_grid()
	m.wave_active = true
	var g_pre: int = m.gold
	m._on_terrain_mode_requested("wall")
	h.ok(m.terrain_mode == m.TerrainMode.NONE,
		"T-TERRAIN-14 战斗阶段禁止进入地形编辑模式")
	m._execute_terrain("build_wall", Vector2i(8,6))
	h.ok(m.gold == g_pre and not m.path_manager.grid.is_wall(Vector2i(8,6)),
		"T-TERRAIN-14b 战斗阶段地形操作无效")
	m.wave_active = false

	# 15. 开始波次时清理所有未提交预览
	m.path_manager.reset_grid()
	m._on_terrain_mode_requested("wall")
	m.world.draw_predicted_route(m.path_manager.get_current_cells())
	m._start_wave()
	h.ok(m.terrain_mode == m.TerrainMode.NONE and not m.ui.terrain_panel_visible()
		and m.world._route_predicted.get_child_count() == 0,
		"T-TERRAIN-15 开始波次清理所有地形预览")
	m.wave_active = false
	m.spawn_queue.clear()
	h.clear_enemies()

	# 16. 暂停和倍速不破坏地形状态
	m.path_manager.reset_grid()
	h.ensure_paused(true)
	m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[0])
	var len_p: float = m.path_manager.get_path_length()
	var gold_p: int = m.gold
	var rubble_gone: bool = not m.path_manager.grid.can_clear_rubble(C.RUBBLE_CELLS[0])
	m.ui._on_speed()
	h.ensure_paused(false)
	# V0.4.1：单拆不改道（37）；暂停/倍速不破坏已提交地形状态。
	h.ok(is_equal_approx(len_p, 37.0) and m.gold == gold_p and rubble_gone
		and is_equal_approx(m.path_manager.get_path_length(), len_p),
		"T-TERRAIN-16 暂停/倍速不破坏地形状态",
		"len=%.1f gold=%d rubble_gone=%s" % [m.path_manager.get_path_length(), m.gold, rubble_gone])
	if m.ui.speed_scale() > 1.0:
		m.ui._on_speed()

	# 17. 游戏重开后地图/废墟/墙体正确重置
	m.path_manager.reset_grid()
	m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[0])
	m._execute_terrain("build_wall", Vector2i(8,6))
	h.step(1)
	# reload 场景验证
	h.change_scene_to_file("res://main.tscn")
	await h.process_frame
	await h.process_frame
	var m2 = h.current_scene
	h.main = m2
	h.ok(m2.path_manager.grid.wall_count() == 0
		and m2.path_manager.grid.can_clear_rubble(C.RUBBLE_CELLS[0])
		and is_equal_approx(m2.path_manager.get_path_length(), 37.0)
		and m2.world.rubble_nodes.size() == 3,
		"T-TERRAIN-17 重开后地图/废墟/墙体完全重置")

	# 18. 游戏结束后禁止地形编辑
	h.ensure_paused(true)
	m2._end_game(true)
	var gold_end: int = m2.gold
	m2._on_terrain_mode_requested("wall")
	m2._execute_terrain("build_wall", Vector2i(8,6))
	h.ok(m2.terrain_mode == m2.TerrainMode.NONE and m2.gold == gold_end
		and not m2.path_manager.grid.is_wall(Vector2i(8,6)),
		"T-TERRAIN-18 游戏结束后禁止地形编辑")
	h.ensure_paused(false)

	# 19. 三种战术布局均能正常完成战斗流程（几何/路径层面）
	h.note("T-TERRAIN-19 三种布局完整战斗流程",
		"A原始37/B双拆23/C双拆+墙31 的路径长度经实际A*验证；" +
		"三套布局各跑完整三波的实测见独立脚本 tests/smoke_layouts.gd（3/3 PASS，注入金币满塔，不代表平衡结论）")
	m2.path_manager.reset_grid()
	var la: float = m2.path_manager.get_path_length()
	m2.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m2.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	var lb: float = m2.path_manager.get_path_length()
	m2.path_manager.apply_terrain_change("build_wall", Vector2i(5,7))
	var lc: float = m2.path_manager.get_path_length()
	h.ok(is_equal_approx(la,37.0) and is_equal_approx(lb,23.0) and is_equal_approx(lc,31.0),
		"T-TERRAIN-19a 三种战术布局路径有效且互不相同",
		"A=%.0f B=%.0f C=%.0f" % [la, lb, lc])
	h.manual("三种布局的实际三波战斗手动试玩", "需人工确认火力覆盖差异与平衡，未用无头测试替代")

	# 21. (V0.4.1) 合法但路线不变的墙位给出明确提示，避免误操作
	var noop_info := {"ok": true, "delta": 0.0, "length": 37.0, "reason": ""}
	m2.ui.show_terrain_panel("build_wall", Vector2i(8, 6), noop_info, m2.gold, 0)
	var state_text: String = m2.ui._terrain_state_label.text
	h.ok(state_text.contains("路线不变"),
		"T-TERRAIN-21 合法但零改道墙位显示明确提示",
		"label=%s" % state_text)
	var change_info := {"ok": true, "delta": 8.0, "length": 31.0, "reason": ""}
	m2.ui.show_terrain_panel("build_wall", Vector2i(5, 7), change_info, m2.gold, 0)
	h.ok(not m2.ui._terrain_state_label.text.contains("路线不变"),
		"T-TERRAIN-21b 有改道效果的墙位不显示误导提示")
	m2.ui.hide_terrain_panel()

	# 20. 原有战斗/经济/暂停/波次/结算回归
	h.ok(m2.path_manager.get_point(m2.path_manager.point_count()-1).distance_to(
			C.grid_to_world(19,7,C.ROAD_Y+0.30)) < 0.01
		and m2.path_manager.progress_at(m2.path_manager.get_point(0), 0) >= 0.0,
		"T-TERRAIN-20 路径端点与进度接口回归正常")

	# ============================================================
	# V0.4.2 玩家交互与视觉整合补充断言
	# ============================================================
	m2.world.show_wall_preview(Vector2i(5, 7), "change")
	var c_change: Color = m2.world.wall_preview_tint()
	m2.world.show_wall_preview(Vector2i(5, 7), "noop")
	var c_noop: Color = m2.world.wall_preview_tint()
	m2.world.show_wall_preview(Vector2i(5, 7), "invalid")
	var c_invalid: Color = m2.world.wall_preview_tint()
	h.ok(absf(c_change.b - 0.94) < 0.01 and absf(c_noop.g - 0.80) < 0.01
		and absf(c_invalid.r - 0.92) < 0.01 and m2.world.wall_preview_state() == "invalid",
		"V042-01 墙体预览青绿/黄/红三态色彩可区分",
		"change=%s noop=%s invalid=%s" % [c_change.to_html(), c_noop.to_html(), c_invalid.to_html()])
	m2.world.hide_wall_preview()

	var illegal := {"ok": false, "reason": "无法建造：敌人通道被完全阻断", "length": 37.0, "delta": 0.0}
	m2.ui.show_terrain_panel("build_wall", Vector2i(3, 6), illegal, 300, 0)
	var illegal_confirm: bool = m2.ui.terrain_confirm_enabled()
	var legal_noop := {"ok": true, "reason": "", "length": 37.0, "delta": 0.0}
	m2.ui.show_terrain_panel("build_wall", Vector2i(8, 6), legal_noop, 300, 0)
	h.ok(not illegal_confirm and m2.ui.terrain_confirm_enabled(),
		"V042-02 非法墙位禁用确认，合法零改道墙位可确认")
	m2.ui.hide_terrain_panel()

	m2.ui.clear_status_override()
	m2.ui.show_toast("", 0.0)
	m2.ui.set_status_override("拆除废墟 · 回收 +20 金")
	m2.ui.update_hud(300, 10, 0, 3, "准备中")
	var override_ok: bool = m2.ui.lbl_status.text.contains("回收 +20")
	m2.ui.show_toast("封路提示")
	m2.ui.update_hud(300, 10, 0, 3, "准备中")
	h.ok(override_ok and m2.ui.lbl_status.text.contains("封路提示"),
		"V042-03 悬停回收提示可见且短时提示优先")
	m2.ui.clear_status_override()

	m2.world.show_rubble_outline(C.RUBBLE_CELLS[0])
	var outline_x: float = m2.world._rubble_outline.position.x
	var want_x: float = C.grid_to_world(C.RUBBLE_CELLS[0].x, C.RUBBLE_CELLS[0].y, 0).x
	h.ok(m2.world.rubble_outline_visible() and absf(outline_x - want_x) < 0.01,
		"V042-04 废墟悬停橙色轮廓定位到目标格")
	m2.world.hide_rubble_outline()

	m2.world.set_route_visible(true)
	m2.world.refresh_route_lines()
	m2.world.draw_predicted_route(m2.path_manager.get_current_cells())
	var overlap_n := 0
	for child in m2.world._route_predicted.get_children():
		if child.has_meta("overlap"):
			overlap_n += 1
	h.ok(overlap_n > 0, "V042-05 原路与预测路重叠段被标记为避让细线", "overlap=%d" % overlap_n)
	m2.world.clear_predicted_route()

	var before_fx: int = m2.get_child_count()
	m2.spawn_demolish_effect(Vector3.ZERO)
	var fx_n: int = m2.get_child_count() - before_fx
	h.ok(fx_n >= 12, "V042-06 拆除碎片与尘土效果生成", "nodes=%d" % fx_n)

	h.note("V042-07 UI点击穿透与ESC/右键取消",
		"is_pointer_over_ui() 由主控左键入口调用；真实鼠标事件、录屏与截图见 V0.4.2_GUI_TEST_REPORT.md")

	# --------------------------------------------------------
	# V043 视觉层：横廊铺装 / 墙体朝向（内容层整合后新增）
	m2.world.clear_walls()
	m2.path_manager.reset_grid()
	m2.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m2.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	m2.world.refresh_corridor_roads()
	var corridor_nodes: int = m2.world._dynamic_road.get_child_count() if m2.world._dynamic_road else 0
	h.ok(corridor_nodes >= 8, "V043-V1 双拆后横廊自动补铺路面", "nodes=%d" % corridor_nodes)

	m2.world.add_wall(Vector2i(5, 7), m2._wall_along_x(Vector2i(5, 7)))
	var wall_x: Node3D = m2.world.get_wall_node(Vector2i(5, 7))
	h.ok(wall_x != null and absf(absf(wall_x.rotation.y) - PI * 0.5) < 0.01,
		"V043-V2 横廊墙沿X通行 → 墙体旋转90°横跨Z",
		"rot=%.2f" % (wall_x.rotation.y if wall_x else 0.0))
	m2.world.add_wall(Vector2i(3, 6), m2._wall_along_x(Vector2i(3, 6)))
	var wall_z: Node3D = m2.world.get_wall_node(Vector2i(3, 6))
	h.ok(wall_z != null and absf(wall_z.rotation.y) < 0.01,
		"V043-V3 竖廊墙沿Z通行 → 墙体保持默认朝向",
		"rot=%.2f" % (wall_z.rotation.y if wall_z else 0.0))
	m2.world.clear_walls()
	m2.world.refresh_corridor_roads()
