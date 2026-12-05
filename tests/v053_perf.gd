extends SceneTree
# ============================================================
# V0.5.3 性能与稳定性验收
# 覆盖：多敌人/多炮塔压力、特效节点回收、暂停逻辑隔离、
#       倍速逻辑正确性、节点泄漏、帧耗时
# 不删除任何视觉效果，只做测量。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: int = 0
var passes: int = 0

func _initialize() -> void:
	print("=== DETOUR V0.5.3 PERFORMANCE ===")
	await _p1_stress()
	await _p2_particles_and_leak()
	await _p3_pause_isolation()
	await _p4_speed_ratio()
	print("")
	print("PERF53 PASS=%d FAIL=%d" % [passes, fails])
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

func _nodes() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))

func _build_max(m: Node) -> void:
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	m.gold = 999999
	var types := ["minigun", "cannon", "tesla"]
	for i in range(12):
		m._on_build_choice(types[i % 3], i)

func _spawn_many(m: Node, n: int, hp: float) -> void:
	for _i in range(n):
		m._spawn_enemy("scout")
	await process_frame
	for e in m.enemies:
		if is_instance_valid(e):
			e.max_hp = hp
			e.hp = hp

# ------------------------------------------------------------
# P1：12 塔 + 60 敌人压力
# ------------------------------------------------------------
func _p1_stress() -> void:
	print("--- P1 12 塔 / 60 敌人压力 ---")
	var m := await _load_main()
	m.prep_timer = 999999.0
	await process_frame
	_build_max(m)
	await process_frame
	_ok(m.towers.size() == 12, "P1 12 座炮塔全部建成", "towers=%d" % m.towers.size())
	m.core_hp = 999
	_spawn_many(m, 60, 3000.0)
	await process_frame
	_ok(m.enemies.size() == 60, "P1 60 个敌人同时存在", "enemies=%d" % m.enemies.size())

	var t_sum := 0.0
	var t_max := 0.0
	var shots0 := 0
	for slot in m.towers:
		shots0 += (m.towers[slot] as DetourTower).shots_fired
	for _i in range(600):
		var t0 := Time.get_ticks_usec()
		await process_frame
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		t_sum += dt
		t_max = maxf(t_max, dt)
	var shots1 := 0
	for slot in m.towers:
		shots1 += (m.towers[slot] as DetourTower).shots_fired
	var avg := t_sum / 600.0
	_ok(avg < 33.0, "P1 平均帧耗时 < 33ms（30fps 预算）", "avg=%.2fms max=%.2fms" % [avg, t_max])
	_ok(shots1 > shots0, "P1 12 塔同时开火", "shots %d->%d" % [shots0, shots1])
	_ok(m.enemies.size() > 0, "P1 压力下敌人仍在场", "enemies=%d" % m.enemies.size())
	print("  INFO  P1 结束: enemies=%d 存活塔=%d 总节点=%d" % [
		m.enemies.size(), m.towers.size(), _nodes()])

# ------------------------------------------------------------
# P2：固定人口下的特效回收与节点泄漏
# ------------------------------------------------------------
func _p2_particles_and_leak() -> void:
	print("--- P2 特效回收 / 节点泄漏 ---")
	var m := await _load_main()
	m.prep_timer = 999999.0
	await process_frame
	var base_empty := _nodes()
	_build_max(m)
	m.core_hp = 999
	await process_frame
	var base := _nodes()   # 12 塔已建成后的基准（含塔模型与碰撞体）
	# 固定 30 个高血量敌人，冻结在三条路线上（不移动就不会漏到核心），
	# 只让炮塔持续开火制造特效，从而单独观察节点是否泄漏。
	_spawn_many(m, 30, 99999.0)
	var keys := ["north", "mid", "south"]
	for i in range(m.enemies.size()):
		var e: DetourEnemy = m.enemies[i]
		if not is_instance_valid(e):
			continue
		var k: String = keys[i % 3]
		var pts: Array[Vector3] = m.path_manager.route_world_points(k)
		var idx: int = int(float(pts.size() - 2) * (0.25 + 0.5 * float(i % 5) / 4.0))
		e.global_position = pts[clampi(idx, 0, pts.size() - 1)]
		e.path_index = mini(idx + 1, pts.size() - 1)
		e.move_speed = 0.0
	await process_frame
	var nodes_after_spawn := _nodes()
	var samples: Array[int] = []
	var shots_prev := 0
	for round_i in range(6):
		for _i in range(300):
			await process_frame
		samples.append(_nodes())
	var s := ""
	for v in samples:
		s += "%d " % v
	print("  INFO  空场=%d 建塔后=%d 出兵后=%d 采样(每300帧)=%s" % [
		base_empty, base, nodes_after_spawn, s])
	var growth := int(samples[samples.size() - 1]) - int(samples[0])
	_ok(growth < 120, "P2 固定人口持续交火 1800 帧节点数稳定",
		"首=%d 末=%d 净增=%d" % [int(samples[0]), int(samples[samples.size() - 1]), growth])
	_ok(m.enemies.size() == 30, "P2 敌人数量全程稳定", "enemies=%d" % m.enemies.size())
	# 清空敌人后，节点应回落到出兵前的量级（特效无残留）
	for e in m.enemies.duplicate():
		if is_instance_valid(e):
			e.queue_free()
	m.enemies.clear()
	for _i in range(240):
		await process_frame
	var after_clear := _nodes()
	_ok(after_clear <= nodes_after_spawn - 200,
		"P2 清空敌人后节点显著回落（特效已回收）",
		"出兵后=%d 清空后=%d 空场基准=%d" % [nodes_after_spawn, after_clear, base])
	_ok(after_clear <= base + 120,
		"P2 清空后节点数回到建塔后基准（无泄漏）",
		"clear=%d 建塔后=%d 差=%d" % [after_clear, base, after_clear - base])

# ------------------------------------------------------------
# P3：暂停后逻辑隔离
# ------------------------------------------------------------
func _p3_pause_isolation() -> void:
	print("--- P3 暂停逻辑隔离 ---")
	var m := await _load_main()
	m.prep_timer = 30.0
	await process_frame
	m._on_build_choice("minigun", 8)
	m.core_hp = 999
	# 把一个静止靶放到塔的射程内，确保暂停前后都处于交战状态
	_spawn_many(m, 1, 99999.0)
	var e0: DetourEnemy = m.enemies[0]
	e0.global_position = (m.towers[8] as DetourTower).global_position + Vector3(0, 0, -2.0)
	e0.move_speed = 0.0
	await process_frame
	for _i in range(90):
		await process_frame
	var tw: DetourTower = m.towers[8]
	var shots0: int = tw.shots_fired
	_ok(shots0 > 0, "P3 暂停前已进入交战", "shots=%d" % shots0)
	var pos0: Vector3 = e0.global_position
	var prep0: float = m.prep_timer
	var nodes0 := _nodes()
	m.ui._on_pause()
	await process_frame
	for _i in range(120):
		await process_frame
	_ok(tw.shots_fired == shots0, "P3 暂停期间炮塔不开火",
		"shots %d->%d" % [shots0, tw.shots_fired])
	_ok(e0.global_position.distance_to(pos0) < 0.001, "P3 暂停期间敌人不移动",
		"位移=%.4f" % e0.global_position.distance_to(pos0))
	_ok(absf(m.prep_timer - prep0) < 0.001, "P3 暂停期间准备计时不推进",
		"prep %.2f->%.2f" % [prep0, m.prep_timer])
	_ok(absf(_nodes() - nodes0) < 40, "P3 暂停期间不产生持续增长的节点",
		"nodes %d->%d" % [nodes0, _nodes()])
	m.ui._on_pause()
	await process_frame
	for _i in range(60):
		await process_frame
	_ok(tw.shots_fired > shots0, "P3 恢复后炮塔继续开火",
		"shots %d->%d" % [shots0, tw.shots_fired])

# ------------------------------------------------------------
# P4：倍速逻辑一致性
# 同时测"进程逻辑时间"（_elapsed 累计 delta）与"物理位移"，
# 两者必须按相同比例缩放，否则倍速会让炮塔相对变强/变弱。
# ------------------------------------------------------------
func _p4_speed_ratio() -> void:
	print("--- P4 倍速逻辑一致性 ---")
	var a := await _speed_run(1.0)
	var b := await _speed_run(2.0)
	Engine.time_scale = 1.0
	var r_logic: float = float(b["elapsed"]) / maxf(float(a["elapsed"]), 0.0001)
	var r_move: float = float(b["dist"]) / maxf(float(a["dist"]), 0.0001)
	var r_shot: float = float(b["shots"]) / maxf(float(a["shots"]), 1.0)
	print("  INFO  1x: elapsed=%.3fs dist=%.2f shots=%d" % [float(a["elapsed"]), float(a["dist"]), int(a["shots"])])
	print("  INFO  2x: elapsed=%.3fs dist=%.2f shots=%d" % [float(b["elapsed"]), float(b["dist"]), int(b["shots"])])
	_ok(r_logic > 1.9 and r_logic < 2.1, "P4 逻辑时间按 2× 推进", "比值=%.3f" % r_logic)
	_ok(absf(r_move - r_logic) / r_logic < 0.15, "P4 敌人移动与逻辑时间同步缩放",
		"移动比值=%.3f vs 逻辑比值=%.3f" % [r_move, r_logic])
	_ok(absf(r_shot - r_logic) / r_logic < 0.30, "P4 开火节奏与逻辑时间同步缩放",
		"开火比值=%.3f vs 逻辑比值=%.3f" % [r_shot, r_logic])

func _speed_run(ts: float) -> Dictionary:
	var m := await _load_main()
	m.prep_timer = 999999.0
	await process_frame
	m._on_build_choice("minigun", 8)
	m.core_hp = 999
	_spawn_many(m, 1, 99999.0)
	var e: DetourEnemy = m.enemies[0]
	# 放在北线长直道中段，避免 120 帧内跨越折点导致位移被截断
	var pts: Array[Vector3] = m.path_manager.route_world_points("north")
	e.global_position = pts[8]
	e.path_index = 12
	await process_frame
	Engine.time_scale = ts
	var p0: Vector3 = e.global_position
	var t0: float = m._elapsed
	var s0: int = (m.towers[8] as DetourTower).shots_fired
	for _i in range(120):
		await process_frame
	var out := {
		"elapsed": m._elapsed - t0,
		"dist": e.global_position.distance_to(p0),
		"shots": (m.towers[8] as DetourTower).shots_fired - s0,
	}
	Engine.time_scale = 1.0
	return out
