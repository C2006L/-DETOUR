extends RefCounted
# ============================================================
# V0.4 动态改道用例：路线重算 / 预览隔离 / 合法性 / 经济 / 阶段守卫
# 路线长度单位统一为「格」（= 世界单位 1），N 格即 N-1 段。
# ============================================================

const C = preload("res://scripts/detour_config.gd")

func _same_cells(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		if a[i] != b[i]:
			return false
	return true

func run(h) -> void:
	var m = h.main
	h.ensure_paused(true)
	m.gold = 600
	m.wave_active = false
	m.game_over = false

	# --------------------------------------------------------
	# T-TERRAIN-01 / 02：初始路线与配置完全一致，且不含斜向相邻
	var route0: Array = m.path_manager.route_cells
	h.ok(route0.size() == 38, "T-TERRAIN-01 初始路线 38 格", "cells=%d" % route0.size())
	h.ok(_same_cells(route0, C.path_full_cells()), "T-TERRAIN-01b 与 PATH_CELLS 展开一致")
	var diagonal_hits := 0
	for i in range(route0.size() - 1):
		var a: Vector2i = route0[i]
		var b: Vector2i = route0[i + 1]
		if absi(a.x - b.x) + absi(a.y - b.y) != 1:
			diagonal_hits += 1
	h.ok(diagonal_hits == 0, "T-TERRAIN-02 路线无斜向相邻格", "violations=%d" % diagonal_hits)
	h.ok(route0[0] == C.ENTRY_CELL and route0[route0.size() - 1] == C.GOAL_CELL,
		"T-TERRAIN-02b 起终点为入口与核心")

	# --------------------------------------------------------
	# T-TERRAIN-10：预览隔离（preview_wall 后正式地形 / 路线 / 金币都不变）
	var gold_before: int = m.gold
	var grid_probe: TerrainGrid = m.terrain.preview_wall(Vector2i(3, 6))
	h.ok(grid_probe.wall_count() == 1 and m.terrain.wall_count() == 0,
		"T-TERRAIN-10 preview_wall 只改副本", "probe=%d live=%d" % [grid_probe.wall_count(), m.terrain.wall_count()])
	h.ok(m.path_manager.route_cells.size() == 38 and m.gold == gold_before,
		"T-TERRAIN-10b 预览不改正式路线与金币")

	# --------------------------------------------------------
	# T-TERRAIN-11：非法墙位（入口 / 核心 / 平台 / 废墟 / 纯地面）
	h.ok(not m.terrain.can_place_wall(Vector2i(0, 7)), "T-TERRAIN-11a 入口不可封")
	h.ok(not m.terrain.can_place_wall(Vector2i(19, 7)), "T-TERRAIN-11b 核心不可封")
	h.ok(not m.terrain.can_place_wall(Vector2i(1, 5)), "T-TERRAIN-11c 建造平台不可封")
	h.ok(not m.terrain.can_place_wall(Vector2i(6, 7)), "T-TERRAIN-11d 废墟格不可封")
	h.ok(not m.terrain.can_place_wall(Vector2i(9, 1)), "T-TERRAIN-11e 非白名单地面不可封")

	# --------------------------------------------------------
	# T-TERRAIN-14 / 18：进攻阶段禁止改造，已出生敌人不重寻路
	m._spawn_enemy("scout")
	var alive = m.enemies[-1]
	var path_len_before: int = alive.path.size()
	m.wave_active = true
	var g14: int = m.gold
	m._try_place_wall(Vector2i(3, 6))
	h.ok(m.gold == g14 and m.terrain.wall_count() == 0,
		"T-TERRAIN-14 进攻阶段封路被拒绝", "gold=%d" % m.gold)
	m._try_clear_rubble(m.world.rubble_by_cell[Vector2i(6, 7)])
	h.ok(m.world.rubble_by_cell.has(Vector2i(6, 7)) and m.terrain.cleared_count() == 0,
		"T-TERRAIN-18 进攻阶段拆废墟被拒绝", "rubble 仍在列表")
	h.ok(alive.path.size() == path_len_before, "T-TERRAIN-18b 已出生敌人路径不突变")
	m.wave_active = false
	h.clear_enemies()

	# --------------------------------------------------------
	# T-TERRAIN-05：不拆废墟直接封(3,6) → 不连通，拒绝且不扣钱
	var g5: int = m.gold
	m._try_place_wall(Vector2i(3, 6))
	h.ok(m.gold == g5 and m.terrain.wall_count() == 0 and m.path_manager.route_cells.size() == 38,
		"T-TERRAIN-05 封路会切断唯一路线时被拒绝", "gold=%d walls=%d" % [m.gold, m.terrain.wall_count()])

	# --------------------------------------------------------
	# T-TERRAIN-16 / 03：拆 (16,11) 只给钱不改路线；拆 (6,7) 打开左横廊
	m._try_clear_rubble(m.world.rubble_by_cell[Vector2i(16, 11)])
	h.ok(m.path_manager.route_cells.size() == 38 and m.terrain.cleared_count() == 1,
		"T-TERRAIN-16 经济点废墟不改变路线", "cells=%d" % m.path_manager.route_cells.size())
	m._try_clear_rubble(m.world.rubble_by_cell[Vector2i(6, 7)])
	h.ok(m.path_manager.route_cells.size() == 30, "T-TERRAIN-03 拆 (6,7) 后路线 30 格",
		"cells=%d" % m.path_manager.route_cells.size())

	# --------------------------------------------------------
	# T-TERRAIN-06：已开左横廊后封 (8,8) → 右横廊未通，不连通，拒绝
	var g6: int = m.gold
	m._try_place_wall(Vector2i(8, 8))
	h.ok(m.gold == g6 and m.terrain.wall_count() == 0,
		"T-TERRAIN-06 拆单侧后封下方竖廊仍会断路", "gold=%d walls=%d" % [m.gold, m.terrain.wall_count()])

	# --------------------------------------------------------
	# T-TERRAIN-04 / 07：双拆后全横廊直达，再封左廊拉回长路线
	m._try_clear_rubble(m.world.rubble_by_cell[Vector2i(11, 7)])
	h.ok(m.path_manager.route_cells.size() == 24, "T-TERRAIN-04 双拆后全横廊直达 24 格",
		"cells=%d" % m.path_manager.route_cells.size())

	var g9: int = m.gold
	m._try_place_wall(Vector2i(5, 7))
	h.ok(m.path_manager.route_cells.size() == 32, "T-TERRAIN-07 双拆 + 封左廊 = 32 格",
		"cells=%d" % m.path_manager.route_cells.size())
	h.ok(m.gold == g9 - C.WALL_COST, "T-TERRAIN-07b 封路扣 %d 金" % C.WALL_COST, "gold=%d" % m.gold)
	h.ok(m.world.has_wall_visual(Vector2i(5, 7)), "T-TERRAIN-07c 封路后生成路障模型")

	# 已封左廊，再封左侧竖廊 (3,6)：入口侧被彻底堵死 → 必须拒绝
	var g10: int = m.gold
	m._try_place_wall(Vector2i(3, 6))
	h.ok(m.gold == g10 and m.terrain.wall_count() == 1 and m.path_manager.route_cells.size() == 32,
		"T-TERRAIN-08a 已封左廊后再封左侧竖廊会断路，被拒绝", "walls=%d" % m.terrain.wall_count())

	# --------------------------------------------------------
	# T-TERRAIN-08 / 09：独立地形快照验证「封右廊」「双墙回原始」
	var gm := TerrainGrid.new()
	gm.commit_clear(Vector2i(6, 7))
	gm.commit_clear(Vector2i(11, 7))
	gm.commit_wall(Vector2i(10, 7))
	h.ok(m.path_manager.route_length_of(gm) == 30, "T-TERRAIN-08 双拆 + 封右廊 = 30 格",
		"cells=%d" % m.path_manager.route_length_of(gm))

	var g11 := TerrainGrid.new()
	g11.commit_clear(Vector2i(6, 7))
	g11.commit_clear(Vector2i(11, 7))
	g11.commit_wall(Vector2i(5, 7))
	g11.commit_wall(Vector2i(12, 7))
	h.ok(m.path_manager.route_length_of(g11) == 38, "T-TERRAIN-09 双拆 + 双墙恢复 38 格火力分布",
		"cells=%d" % m.path_manager.route_length_of(g11))

	# --------------------------------------------------------
	# T-TERRAIN-12：墙数上限（第 5 块拒绝）
	var g12 := TerrainGrid.new()
	g12.commit_clear(Vector2i(6, 7))
	g12.commit_clear(Vector2i(11, 7))
	var placed := 0
	for cell in [Vector2i(5, 7), Vector2i(12, 7), Vector2i(3, 6), Vector2i(18, 6)]:
		if g12.commit_wall(cell):
			placed += 1
	h.ok(placed == C.WALL_LIMIT, "T-TERRAIN-12a 可建满 %d 块墙" % C.WALL_LIMIT, "placed=%d" % placed)
	h.ok(not g12.can_place_wall(Vector2i(8, 6)), "T-TERRAIN-12b 超过上限后第 %d 块被拒绝" % (C.WALL_LIMIT + 1))

	# 恢复到干净地形，后续用例从 38 格基线重新开始
	m.terrain = TerrainGrid.new()
	m.path_manager.apply_grid(m.terrain)
	m.world.refresh_corridor_roads(m.terrain)
	h.ok(m.path_manager.route_cells.size() == 38, "T-TERRAIN-RESET 地形重置回 38 格基线")

	# --------------------------------------------------------
	# T-TERRAIN-13：金币不足
	m.gold = C.WALL_COST - 1
	m._try_place_wall(Vector2i(3, 6))
	h.ok(m.gold == C.WALL_COST - 1 and m.terrain.wall_count() == 0,
		"T-TERRAIN-13 金币不足时封路被拒绝", "gold=%d" % m.gold)
	m.gold = 600

	# --------------------------------------------------------
	# T-TERRAIN-15：进入 / 取消封路模式
	m.ui.select_build_type("wall")
	h.ok(m.ui.selected_build_type() == "wall", "T-TERRAIN-15a 可进入封路模式")
	m._cancel_build_mode()
	h.ok(m.ui.selected_build_type() == "", "T-TERRAIN-15 取消后退出封路模式")

	# --------------------------------------------------------
	# T-TERRAIN-17：改造后新生敌人按新路线行进
	m.terrain = TerrainGrid.new()
	m.terrain.commit_clear(Vector2i(6, 7))
	m.path_manager.apply_grid(m.terrain)
	m._spawn_enemy("scout")
	var fresh = m.enemies[-1]
	h.ok(fresh.path.size() == m.path_manager.route_cells.size() and fresh.path.size() == 30,
		"T-TERRAIN-17 新生敌人按新路线（30 格）行进",
		"enemy_path=%d route=%d" % [fresh.path.size(), m.path_manager.route_cells.size()])
	h.clear_enemies()

	# 收尾：地形与路线恢复基线，避免影响后续用例
	m.terrain = TerrainGrid.new()
	m.path_manager.apply_grid(m.terrain)
	m.world.refresh_corridor_roads(m.terrain)
