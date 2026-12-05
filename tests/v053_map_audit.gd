extends SceneTree
# ============================================================
# V0.5.3 地图与地形系统验收
# 覆盖：三路线通行 / 开放与关闭条件 / 拆障碍改线 / 建墙影响寻路
#       / 敌人卡住与瞬移检测 / 拆后路线是否异常缩短 / 平台攻击价值矩阵
# 只读逻辑，不改任何数值。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: int = 0
var passes: int = 0
# GDScript 的 lambda 按值捕获局部变量，闭包内赋值不会回传；
# 到达判定统一走成员标志 + 具名回调。
var _arrived: bool = false

func _on_arrived(_e: Node) -> void:
	_arrived = true

func _initialize() -> void:
	print("=== DETOUR V0.5.3 MAP & TERRAIN AUDIT ===")
	await _m1_initial_routes()
	await _m2_mid_gate()
	await _m3_route_lengths()
	await _m4_tactical_rubble_no_route_change()
	await _m5_walk_all_routes()
	await _m6_wall_blocks_route()
	await _m7_wall_limit()
	await _m8_coverage_matrix()
	print("")
	print("M053 PASS=%d FAIL=%d" % [passes, fails])
	quit(1 if fails > 0 else 0)

func _ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		passes += 1
		print("  PASS  ", name, "  | ", detail)
	else:
		fails += 1
		print("  FAIL  ", name, "  | ", detail)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene

func _route_len(m: Node, key: String) -> float:
	var pts: Array[Vector3] = m.path_manager.route_world_points(key)
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	return total

# ------------------------------------------------------------
# M1：初始只有北线与南线可用，中线被 R1/R2 阻断
# ------------------------------------------------------------
func _m1_initial_routes() -> void:
	print("--- M1 初始路线可用性 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	_ok(m.path_manager.route_available("north"), "M1 初始北线可用")
	_ok(m.path_manager.route_available("south"), "M1 初始南线可用")
	_ok(not m.path_manager.route_available("mid"), "M1 初始中线被废墟阻断（符合设计）")
	_ok(m.path_manager.route_world_points("mid").is_empty(),
		"M1 中线路径为空（不会误派敌人）")
	# 出兵轮询不应分配到中线
	var seen := {}
	for _i in range(20):
		var k: String = m.path_manager.pick_route_for_spawn()
		seen[k] = int(seen.get(k, 0)) + 1
	_ok(not seen.has("mid"), "M1 出兵不会分配到未开放的中线", str(seen))

# ------------------------------------------------------------
# M2：单拆不开中线，双拆才开
# ------------------------------------------------------------
func _m2_mid_gate() -> void:
	print("--- M2 中线开放条件 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	_ok(not m.path_manager.route_available("mid"),
		"M2 只拆 R1 中线仍关闭", "R1 cleared=%d" % m.path_manager.grid.cleared_rubble_count())
	_ok(not m.path_manager.grid.mid_route_open(), "M2 grid.mid_route_open() = false")
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	_ok(m.path_manager.route_available("mid"), "M2 双拆后中线开放")
	_ok(m.path_manager.grid.mid_route_open(), "M2 grid.mid_route_open() = true")
	var pts: Array[Vector3] = m.path_manager.route_world_points("mid")
	_ok(pts.size() > 5, "M2 中线路径点有效", "points=%d" % pts.size())
	# 拆除奖励应各 20 金 —— 走正式执行链验证
	var m2 := await _load_main()
	m2.path_manager.reset_grid()
	var g0: int = m2.gold
	m2._execute_terrain("clear_rubble", C.R2_CELL)
	_ok(m2.gold == g0 + C.RUBBLE_REWARD, "M2 拆除奖励 +20 金",
		"gold %d->%d" % [g0, m2.gold])
	# 重复拆同一格应无效
	var g1: int = m2.gold
	m2._execute_terrain("clear_rubble", C.R2_CELL)
	_ok(m2.gold == g1, "M2 重复拆同一废墟不重复给奖励", "gold=%d" % m2.gold)

# ------------------------------------------------------------
# M3：三条路线长度对比（拆后是否异常缩短）
# ------------------------------------------------------------
func _m3_route_lengths() -> void:
	print("--- M3 路线长度 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	await process_frame
	var ln := _route_len(m, "north")
	var lm := _route_len(m, "mid")
	var ls := _route_len(m, "south")
	print("  INFO  north=%.2f  mid=%.2f  south=%.2f (格)" % [ln, lm, ls])
	_ok(lm > 0.0 and ln > 0.0 and ls > 0.0, "M3 三路线长度均有效",
		"N=%.1f M=%.1f S=%.1f" % [ln, lm, ls])
	_ok(lm < ln and lm < ls, "M3 中线最短（设计意图：高风险高收益）",
		"mid=%.1f vs north=%.1f south=%.1f" % [lm, ln, ls])
	# 中线不能短到不合常理：至少应覆盖 5,7 -> 16,8 的直线距离 11 格
	_ok(lm >= 11.0, "M3 中线长度未异常缩短（≥入口到汇流的直线距离 11 格）",
		"mid=%.2f" % lm)
	# 北/南线长度应接近，不应出现某条被截断
	_ok(absf(ln - ls) < 8.0, "M3 北线与南线长度接近（无截断）",
		"差距=%.2f" % absf(ln - ls))

# ------------------------------------------------------------
# M4：R3/R4 是战术障碍，拆除不改变任何路线
# ------------------------------------------------------------
func _m4_tactical_rubble_no_route_change() -> void:
	print("--- M4 战术障碍不改变路线 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	await process_frame
	var before := {
		"north": _route_len(m, "north"),
		"mid": _route_len(m, "mid"),
		"south": _route_len(m, "south"),
	}
	m.path_manager.apply_terrain_change("clear_rubble", C.R3_CELL)
	await process_frame
	var after3 := {
		"north": _route_len(m, "north"),
		"mid": _route_len(m, "mid"),
		"south": _route_len(m, "south"),
	}
	m.path_manager.apply_terrain_change("clear_rubble", C.R4_CELL)
	await process_frame
	var after4 := {
		"north": _route_len(m, "north"),
		"mid": _route_len(m, "mid"),
		"south": _route_len(m, "south"),
	}
	var same := true
	for k in before:
		if absf(float(before[k]) - float(after4[k])) > 0.001:
			same = false
	_ok(same, "M4 拆 R3/R4 后三路线长度完全不变",
		"N %.1f->%.1f  M %.1f->%.1f  S %.1f->%.1f" % [
			float(before["north"]), float(after4["north"]),
			float(before["mid"]), float(after4["mid"]),
			float(before["south"]), float(after4["south"])])
	_ok(absf(float(after3["north"]) - float(before["north"])) < 0.001,
		"M4 单拆 R3 不改变北线")
	# 战术障碍拆除后应开放该格的炮塔部署能力
	var cell = m.path_manager.grid.get_cell(C.R3_CELL)
	_ok(not bool(cell.passable), "M4 R3 拆除后仍不可通行（不改变敌人路线）",
		"terrain=%d passable=%s" % [int(cell.terrain), str(cell.passable)])
	_ok(bool(cell.buildable_tower), "M4 R3 拆除后开放炮塔部署", "buildable_tower=true")

# ------------------------------------------------------------
# M5：敌人实际走完三条路线（卡住 / 瞬移检测）
# ------------------------------------------------------------
func _m5_walk_all_routes() -> void:
	print("--- M5 三路线实走（卡住/瞬移） ---")
	for key in ["north", "mid", "south"]:
		var m := await _load_main()
		m.path_manager.reset_grid()
		if key == "mid":
			m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
			m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
		m.prep_timer = 999999.0  # 阻止自动开波，保持场景干净
		await process_frame
		var pts: Array[Vector3] = m.path_manager.route_world_points(key)
		var e := DetourEnemy.new()
		m.add_child(e)
		e.setup("scout", pts, m.path_manager, key)
		e.died.connect(m._on_enemy_died)
		m.enemies.append(e)
		await process_frame
		_arrived = false
		e.reached_core.connect(_on_arrived)
		var prev: Vector3 = e.global_position
		var max_jump := 0.0
		var stuck_streak := 0
		var max_stuck := 0
		var dist_expected := e.move_speed / 60.0
		var frames := 0
		while frames < 3000:
			await process_frame
			frames += 1
			if not is_instance_valid(e) or _arrived:
				break
			var cur: Vector3 = e.global_position
			var d: float = Vector2(cur.x - prev.x, cur.z - prev.z).length()
			max_jump = maxf(max_jump, d)
			if d < 0.0008:
				stuck_streak += 1
				max_stuck = maxi(max_stuck, stuck_streak)
			else:
				stuck_streak = 0
			prev = cur
		_ok(_arrived, "M5 %s线敌人抵达核心" % key,
			"frames=%d (%.1fs)" % [frames, float(frames) / 60.0])
		_ok(max_jump < dist_expected * 3.0 + 0.15, "M5 %s线无瞬移" % key,
			"单帧最大位移=%.3f（正常≈%.3f）" % [max_jump, dist_expected])
		_ok(max_stuck < 120, "M5 %s线无卡死（<2s 停滞）" % key,
			"最长停滞=%d帧 (%.2fs)" % [max_stuck, float(max_stuck) / 60.0])

# ------------------------------------------------------------
# M6：建墙影响寻路
# ------------------------------------------------------------
func _m6_wall_blocks_route() -> void:
	print("--- M6 建墙影响寻路 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m.wave_active = false
	m.prep_timer = 999999.0
	await process_frame
	var ln0 := _route_len(m, "north")
	_ok(m.path_manager.route_available("north"), "M6 建墙前北线可用")
	# 在北线 W1(6,4) 建墙
	m._execute_terrain("build_wall", Vector2i(6, 4))
	await process_frame
	_ok(not m.path_manager.route_available("north"), "M6 建墙后北线关闭",
		"墙数=%d" % m.path_manager.grid.wall_count())
	_ok(m.path_manager.route_available("south"), "M6 南线不受影响")
	var ln1 := _route_len(m, "north")
	_ok(ln1 <= 0.001, "M6 北线路径已清空", "len=%.2f" % ln1)
	# 拆墙恢复
	m._execute_terrain("remove_wall", Vector2i(6, 4))
	await process_frame
	_ok(m.path_manager.route_available("north"), "M6 拆墙后北线恢复")
	_ok(absf(_route_len(m, "north") - ln0) < 0.001, "M6 恢复后长度与原来一致",
		"%.2f -> %.2f" % [ln0, _route_len(m, "north")])

	# 同时对已在线上的敌人做重寻路：建墙后敌人不应卡死
	var m2 := await _load_main()
	m2.path_manager.reset_grid()
	m2.gold = 5000
	m2.prep_timer = 999999.0
	await process_frame
	var pts: Array[Vector3] = m2.path_manager.route_world_points("north")
	var e := DetourEnemy.new()
	m2.add_child(e)
	e.setup("scout", pts, m2.path_manager, "north")
	m2.enemies.append(e)
	e.path_index = 3
	e.global_position = pts[3]
	await process_frame
	m2._execute_terrain("build_wall", Vector2i(6, 4))
	await process_frame
	_ok(is_instance_valid(e) and e.route_key != "north",
		"M6 线上敌人被改派到仍可通行的路线", "route_key=%s" % (e.route_key if is_instance_valid(e) else "null"))
	_arrived = false
	if is_instance_valid(e):
		e.reached_core.connect(_on_arrived)
	var f := 0
	while f < 2500 and not _arrived and is_instance_valid(e):
		await process_frame
		f += 1
	_ok(_arrived, "M6 改派后敌人仍能抵达核心（未卡死）",
		"frames=%d (%.1fs)" % [f, float(f) / 60.0])

# ------------------------------------------------------------
# M7：墙体上限与"保留最后一条通路"保护
# ------------------------------------------------------------
func _m7_wall_limit() -> void:
	print("--- M7 墙体上限与阻断保护 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m.prep_timer = 999999.0
	await process_frame
	# 先封北线（W1）
	m._execute_terrain("build_wall", Vector2i(6, 4))
	await process_frame
	_ok(not m.path_manager.route_available("north") and m.path_manager.route_available("south"),
		"M7 封北线后南线仍在", "walls=%d" % m.path_manager.grid.wall_count())
	# 再尝试封南线（W5）：这会让所有路线消失，必须被拒绝
	var g_before: int = m.gold
	m._execute_terrain("build_wall", Vector2i(6, 10))
	await process_frame
	_ok(m.path_manager.route_available("south"),
		"M7 封最后一条路线被拒绝（不会把敌人完全堵死）",
		"south_available=true gold %d->%d" % [g_before, m.gold])
	_ok(m.gold == g_before, "M7 被拒绝的建墙不扣钱", "gold=%d" % m.gold)
	# 在已关闭的北线上加墙不影响任何可用路线，允许
	var ok2: bool = m.path_manager.apply_terrain_change("build_wall", Vector2i(15, 4))
	_ok(ok2, "M7 已关闭路线上补墙不影响寻路，允许", "applied=true")
	# 上限：4 面（继续在剩余可选格上尝试）
	var m2 := await _load_main()
	m2.path_manager.reset_grid()
	m2.gold = 5000
	m2.prep_timer = 999999.0
	await process_frame
	for cell in C.TACTICAL_WALL_CELLS:
		m2._execute_terrain("build_wall", Vector2i(cell.x, cell.y))
		await process_frame
	var placed: int = m2.path_manager.grid.wall_count()
	_ok(placed <= C.WALL_LIMIT, "M7 墙体数量不超过上限 %d" % C.WALL_LIMIT, "walls=%d" % placed)
	_ok(placed >= 2, "M7 至少能建多面墙（战术空间存在）", "walls=%d" % placed)

# ------------------------------------------------------------
# M8：12 个平台的攻击价值矩阵（含高地加成）
# ------------------------------------------------------------
func _m8_coverage_matrix() -> void:
	print("--- M8 平台覆盖矩阵 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	await process_frame
	var grids := {
		"north": m.path_manager.route_paths["north"],
		"mid": m.path_manager.route_paths["mid"],
		"south": m.path_manager.route_paths["south"],
	}
	var types := ["minigun", "cannon", "tesla"]
	print("  PAD    cell     " + "  ".join(["north", "mid", "south"]) + "   (最佳塔 / 覆盖格数)")
	var useless: Array[String] = []
	for i in range(C.BUILD_CELLS.size()):
		var pad: Vector2i = C.BUILD_CELLS[i]
		var line := "  P%-2d (%2d,%2d) " % [i + 1, pad.x, pad.y]
		var total_best := 0
		for rk in ["north", "mid", "south"]:
			var cells: Array = grids[rk]
			var best := 0
			var best_t := ""
			var rng_bonus := C.HIGH_GROUND_RANGE_BONUS if C.HIGH_GROUND_PADS.has(pad) else 0.0
			for t in types:
				# 用实际生效射程（含高地加成）单独计算，避免只看表内基础值
				var r: float = float(C.TOWERS[t]["range"]) + rng_bonus
				var r2 := r * r
				var p := PathManager.pad_xz(pad)
				var cnt := 0
				for c in cells:
					var q := PathManager.cell_xz(c)
					var d := q - p
					if d.dot(d) <= r2 + 0.000001:
						cnt += 1
				if cnt > best:
					best = cnt
					best_t = t
			total_best += best
			line += "%3d/%-2d " % [best, cells.size()]
		print(line)
		if total_best == 0:
			useless.append("P%d(%d,%d)" % [i + 1, pad.x, pad.y])
	_ok(useless.is_empty(), "M8 无完全无攻击价值的平台",
		"无覆盖=%s" % str(useless))
