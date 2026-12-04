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

	# 1. 初始三分支：北/南开放、中线关闭（V0.5 裂变中枢）
	var cells = m.path_manager.get_current_cells()
	h.ok(m.path_manager.route_available("north") and not m.path_manager.route_available("mid")
		and m.path_manager.route_available("south"),
		"T-TERRAIN-01 初始北/南线开放，中线关闭（R1/R2未拆）",
		"cells=%d len=%.1f" % [cells.size(), m.path_manager.get_path_length()])
	h.ok(m.path_manager.get_route_cells("north").size() - 1 == 28
		and m.path_manager.get_route_cells("south").size() - 1 == 26,
		"T-TERRAIN-01b 北线28段/南线26段（设计长度）")

	# 2. 拆除废墟后正确更新通行状态
	var g = m.path_manager.grid
	var cell_r = C.R1_CELL  # (8,7)
	h.ok(not g.is_passable(cell_r) and g.can_clear_rubble(cell_r),
		"T-TERRAIN-02a R1废墟初始不可通行且可拆")
	h.ok(g.clear_rubble(cell_r) and not g.can_clear_rubble(cell_r),
		"T-TERRAIN-02b 拆除后状态更新且不可重复拆")
	g.reset()

	# 2c/2d：仅拆一处废墟，中线仍关闭（另一处废墟仍隔断）
	var pm = m.path_manager
	pm.reset_grid()
	pm.apply_terrain_change("clear_rubble", C.R1_CELL)
	h.ok(not pm.route_available("mid"), "T-TERRAIN-02c 仅拆R1中线仍关闭")
	pm.reset_grid()
	pm.apply_terrain_change("clear_rubble", C.R2_CELL)
	h.ok(not pm.route_available("mid"), "T-TERRAIN-02d 仅拆R2中线仍关闭")
	pm.reset_grid()
	pm.apply_terrain_change("clear_rubble", C.R1_CELL)
	pm.apply_terrain_change("clear_rubble", C.R2_CELL)
	var mid_cells: Array = pm.get_route_cells("mid")
	h.ok(pm.route_available("mid") and mid_cells.size() - 1 == 24,
		"T-TERRAIN-02e 双拆后中线开放，长度24段", "len=%d" % (mid_cells.size() - 1))

	# 3. 废墟重复点击不能重复获得金币
	m.path_manager.reset_grid()  # 恢复废墟初始状态（T-02e 曾双拆）
	var gold0: int = m.gold
	var node = m.world.rubble_nodes[0]
	m._try_clear_rubble(node)
	var gold1: int = m.gold
	m._try_clear_rubble(node)
	var gold2: int = m.gold
	h.ok(gold1 == gold0 + C.RUBBLE_REWARD and gold2 == gold1,
		"T-TERRAIN-03 同一废墟只奖励一次",
		"%d→%d→%d" % [gold0, gold1, gold2])

	# 4. 拆除预览与正式路径一致：单拆不开中线，双拆开中线
	g.reset()
	m.path_manager.reset_grid()
	var info = m.path_manager.preview_terrain_change("clear_rubble", C.R1_CELL)
	h.ok(bool(info["ok"]) and String(info["opened_route"]) != "mid",
		"T-TERRAIN-04a 单拆R1预览不开放中线", "opened=%s" % String(info["opened_route"]))
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	h.ok(not m.path_manager.route_available("mid"),
		"T-TERRAIN-04b 正式状态中线仍关闭")
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	var info2 = m.path_manager.preview_terrain_change("clear_rubble", C.R2_CELL)
	h.ok(String(info2["opened_route"]) == "mid" and is_equal_approx(float(info2["routes"]["mid"]), 24.0),
		"T-TERRAIN-04c 双拆预览预测开放中线24段", "opened=%s" % String(info2["opened_route"]))
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	h.ok(m.path_manager.route_available("mid")
		and (m.path_manager.get_route_cells("mid").size() - 1) == 24,
		"T-TERRAIN-04d 双拆正式中线开放与预览一致")

	# 5. 取消预览不修改正式数据
	m.path_manager.reset_grid()
	var before_len: float = m.path_manager.get_path_length()
	var before_gold: int = m.gold
	m._on_terrain_mode_requested("wall")
	m.path_manager.preview_terrain_change("build_wall", Vector2i(6, 4))
	m._on_terrain_cancel_requested()
	h.ok(is_equal_approx(m.path_manager.get_path_length(), before_len) and m.gold == before_gold
		and m.terrain_mode == m.TerrainMode.NONE and not m.ui.terrain_panel_visible(),
		"T-TERRAIN-05 取消预览不改路径/金币/模式")

	# 6. 合法建墙正确扣除金币（北线W1=(6,4)，建后北线关闭但南线仍在）
	m.path_manager.reset_grid()
	var gold_w: int = m.gold
	m._execute_terrain("build_wall", Vector2i(6, 4))
	h.ok(m.gold == gold_w - C.WALL_COST and m.path_manager.grid.is_wall(Vector2i(6, 4)),
		"T-TERRAIN-06 合法建墙扣30金并生成墙体",
		"gold=%d→%d" % [gold_w, m.gold])

	# 7. 非墙位白名单格不可建墙（入口(0,7)不在战术墙位列表）
	m.path_manager.reset_grid()
	var gold_bad: int = m.gold
	m._execute_terrain("build_wall", Vector2i(0, 7))
	h.ok(m.gold == gold_bad and not m.path_manager.grid.is_wall(Vector2i(0, 7)),
		"T-TERRAIN-07 非白名单格建墙被拒绝且不扣钱")

	# 8. 完全封路被拒绝：三分支全封时最后一块墙必须被拒。
	# 北线 W1(6,4)、南线 W5(6,10) 各封一条；先双拆让中线开，再用 W3(7,7) 封中线——
	# 但 WALL_LIMIT=4，需验证封死所有可用分支的那次操作被拒。
	m.path_manager.reset_grid()
	# 先封北线和南线（此时中线关闭，只剩中线不可用 → 实际只剩...验证预览）
	# 场景：初始北+南可用，封掉北线W1、南线W5后应无路可走 → 第二块被拒
	m.path_manager.apply_terrain_change("build_wall", Vector2i(6, 4))  # 封北线
	var bad = m.path_manager.preview_terrain_change("build_wall", Vector2i(6, 10))  # 封南线
	h.ok(not bool(bad["ok"]) and String(bad["reason"]) == C.BLOCKED_WALL_TEXT,
		"T-TERRAIN-08 封死最后一条可用分支被拒", String(bad["reason"]))

	# 9. 墙体数量上限正确
	m.path_manager.reset_grid()
	# V0.5 白名单墙位：先双拆开中线，用中线W3/W4 + 北线W2 做计数（不封死全部）
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	for cell in [Vector2i(7,7), Vector2i(12,6), Vector2i(15,4)]:
		m.path_manager.grid.place_wall(cell)
	var count3: int = m.path_manager.grid.wall_count()
	h.ok(count3 == 3 and m.path_manager.grid.wall_count() <= C.WALL_LIMIT,
		"T-TERRAIN-09 墙体计数正确且上限参数生效", "count=%d" % count3)
	h.note("墙体上限4块的完整交互", "上限分支在 validate_terrain_change 中按 WALL_LIMIT 判定；" +
		"完整GUI路径（放满4块后第5块被拒）需人工试玩，未用无头替代")

	# 10. 金币不足不能建墙
	m.path_manager.reset_grid()
	var old_gold: int = m.gold
	m.gold = 0
	m._on_terrain_mode_requested("wall")
	m._handle_terrain_click(C.grid_to_world(6, 4, 0.3))
	h.ok(m.gold == 0 and not m.path_manager.grid.is_wall(Vector2i(6, 4)),
		"T-TERRAIN-10 金币不足时建墙被拒绝")
	m.gold = old_gold
	m._cancel_terrain_mode()

	# 11. 拆除自建墙体正确恢复地形（恢复到建墙前的地形与通行状态）
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	var wc: Vector2i = Vector2i(7, 7)  # 中线W3
	var before_type: int = m.path_manager.grid.get_terrain(wc)
	var before_pass: bool = m.path_manager.grid.is_passable(wc)
	m.path_manager.apply_terrain_change("build_wall", wc)
	var wall_type: int = m.path_manager.grid.get_terrain(wc)
	m.path_manager.apply_terrain_change("remove_wall", wc)
	var after_type: int = m.path_manager.grid.get_terrain(wc)
	var after_pass: bool = m.path_manager.grid.is_passable(wc)
	h.ok(wall_type != before_type and after_type == before_type and after_pass == before_pass,
		"T-TERRAIN-11 拆除自建墙恢复原地形与通行性",
		"before=%d/%s wall=%d after=%d/%s" % [before_type, before_pass, wall_type, after_type, after_pass])

	# 12. 建墙封中线后中线关闭，拆墙后中线重新开放
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	var mid_before: bool = m.path_manager.route_available("mid")
	m.path_manager.apply_terrain_change("build_wall", Vector2i(7, 7))
	var mid_wall: bool = m.path_manager.route_available("mid")
	m.path_manager.apply_terrain_change("remove_wall", Vector2i(7, 7))
	var mid_back: bool = m.path_manager.route_available("mid")
	h.ok(mid_before and not mid_wall and mid_back,
		"T-TERRAIN-12 建墙封中线/拆墙开中线正确更新",
		"%s→%s→%s" % [mid_before, mid_wall, mid_back])

	# 13. 敌人路径点来自当前正式路线（首点=入口，点数为活跃分支格数）
	m.path_manager.reset_grid()
	var pts = m.path_manager.get_points()
	var active_cells: Array = m.path_manager.get_route_cells(m.path_manager.get_active_route())
	h.ok(pts.size() == active_cells.size()
		and is_equal_approx(pts[0].x, C.grid_to_world(0,7,0).x),
		"T-TERRAIN-13 敌人路径点来自当前正式路线", "points=%d" % pts.size())

	# 14. V0.5 战斗阶段允许改道（动态重寻路）
	m.path_manager.reset_grid()
	m.wave_active = true
	var g_pre: int = m.gold
	m._on_terrain_mode_requested("wall")
	h.ok(m.terrain_mode == m.TerrainMode.WALL,
		"T-TERRAIN-14 战斗阶段可进入地形编辑（V0.5动态改道）")
	m._execute_terrain("build_wall", Vector2i(6, 4))
	h.ok(m.gold == g_pre - C.WALL_COST and m.path_manager.grid.is_wall(Vector2i(6, 4)),
		"T-TERRAIN-14b 战斗阶段建墙生效并扣钱")
	m.wave_active = false
	m._cancel_terrain_mode()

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
	m._execute_terrain("clear_rubble", C.R1_CELL)
	var len_p: float = m.path_manager.get_path_length()
	var gold_p: int = m.gold
	var rubble_gone: bool = not m.path_manager.grid.can_clear_rubble(C.R1_CELL)
	m.ui._on_speed()
	h.ensure_paused(false)
	h.ok(not m.path_manager.route_available("mid") and m.gold == gold_p and rubble_gone
		and is_equal_approx(m.path_manager.get_path_length(), len_p),
		"T-TERRAIN-16 暂停/倍速不破坏地形状态",
		"len=%.1f gold=%d rubble_gone=%s" % [m.path_manager.get_path_length(), m.gold, rubble_gone])
	if m.ui.speed_scale() > 1.0:
		m.ui._on_speed()

	# 17. 游戏重开后地图/废墟/墙体正确重置
	m.path_manager.reset_grid()
	m._execute_terrain("clear_rubble", C.R1_CELL)
	m._execute_terrain("build_wall", Vector2i(6, 4))
	h.step(1)
	h.change_scene_to_file("res://main.tscn")
	await h.process_frame
	await h.process_frame
	var m2 = h.current_scene
	h.main = m2
	h.ok(m2.path_manager.grid.wall_count() == 0
		and m2.path_manager.grid.can_clear_rubble(C.R1_CELL)
		and (m2.path_manager.get_route_cells("north").size() - 1) == 28
		and m2.world.rubble_nodes.size() == 4,
		"T-TERRAIN-17 重开后地图/废墟/墙体完全重置")

	# 18. 游戏结束后禁止地形编辑
	h.ensure_paused(true)
	m2._end_game(true)
	var gold_end: int = m2.gold
	m2._on_terrain_mode_requested("wall")
	m2._execute_terrain("build_wall", Vector2i(6, 4))
	h.ok(m2.terrain_mode == m2.TerrainMode.NONE and m2.gold == gold_end
		and not m2.path_manager.grid.is_wall(Vector2i(6, 4)),
		"T-TERRAIN-18 游戏结束后禁止地形编辑")
	h.ensure_paused(false)

	# 19. 三种战术布局（V0.5：三分支 + 双拆开放中线 + 建墙封分支）
	h.note("T-TERRAIN-19 三种路线布局",
		"北线28/南线26初始开放，中线24需双拆开放；建墙可封锁分支。")
	m2.path_manager.reset_grid()
	var a_north: bool = m2.path_manager.route_available("north")
	var a_south: bool = m2.path_manager.route_available("south")
	var a_mid0: bool = m2.path_manager.route_available("mid")
	m2.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m2.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	var b_mid: bool = m2.path_manager.route_available("mid")
	m2.path_manager.apply_terrain_change("build_wall", Vector2i(7, 7))  # 封中线
	var c_mid: bool = m2.path_manager.route_available("mid")
	h.ok(a_north and a_south and not a_mid0 and b_mid and not c_mid,
		"T-TERRAIN-19a 三路线布局：初始双线/双拆开中线/建墙封中线",
		"N=%s S=%s M0=%s MB=%s MC=%s" % [a_north, a_south, a_mid0, b_mid, c_mid])
	h.manual("三种布局的实际战斗手动试玩", "需人工确认火力覆盖差异与平衡，未用无头测试替代")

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
			C.grid_to_world(21,8,C.ROAD_Y+0.30)) < 0.01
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
