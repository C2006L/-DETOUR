extends SceneTree
# ============================================================
# V0.5.3 炮塔系统验收（真实逻辑运行，非注入断言）
# 覆盖：三路线索敌锁定 / 转头不开火检测 / 炮口与弹道一致 / 子弹追踪
#       / 射程边界精度 / 三种炮塔各自数据 / 升级与出售 / 部位选中
# 只读逻辑，不改任何数值。
# 测量隔离原则：命中/伤害归属需要单塔场景，否则多塔的伤害会互相串账。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: int = 0
var passes: int = 0
var rows: Array[Dictionary] = []

func _initialize() -> void:
	print("=== DETOUR V0.5.3 TOWER AUDIT ===")
	await _t1_route_coverage()
	await _t1b_simultaneous()
	await _t2_barrel_vs_projectile()
	await _t3_projectile_homing()
	await _t4_range_precision()
	await _t5_upgrade_and_sell()
	await _t6_pick_parts()
	await _t7_static_target_rate()
	print("")
	print("=== TOWER DATA TABLE ===")
	for r in rows:
		print("  DATA %-7s route=%-6s shots=%-3d hits=%-3d dmg=%-7.1f sw=%-2d stall=%-2d maxerr=%.3f avgss=%.3f maxWait=%d" % [
			String(r["type"]), String(r["route"]), int(r["shots"]), int(r["hits"]), float(r["dmg"]),
			int(r["sw"]), int(r["stall"]), float(r["err"]), float(r["avg_ss"]), int(r["wait"])])
	print("")
	print("T053 PASS=%d FAIL=%d" % [passes, fails])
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

func _open_mid(m: Node) -> void:
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)

# 在指定路线上放置一个敌人到指定折点下标，可冻结移动
func _put_enemy(m: Node, route: String, idx: int, frozen: bool, type: String = "scout") -> DetourEnemy:
	var pts: Array[Vector3] = m.path_manager.route_world_points(route)
	if pts.is_empty():
		pts = m.path_manager.get_points()
	var e := DetourEnemy.new()
	m.add_child(e)
	e.setup(type, pts, m.path_manager, route)
	e.died.connect(m._on_enemy_died)
	e.reached_core.connect(m._on_enemy_reached_core)
	m.enemies.append(e)
	var i := mini(idx, pts.size() - 1)
	e.path_index = i
	e.global_position = pts[i]
	if frozen:
		e.move_speed = 0.0
	return e

# 单塔测量：命中/伤害全部归属该塔（场景内只有这一座塔）
func _measure(m: Node, tw: DetourTower, frames: int, route: String) -> Dictionary:
	var hp_prev: Dictionary = {}
	var hits := 0
	var dmg := 0.0
	var max_err := 0.0
	var ss_sum := 0.0
	var ss_n := 0
	var wait_streak := 0
	var max_wait := 0
	var sw0: int = tw.target_switches
	var shots0: int = tw.shots_fired
	var last_tid := 0
	var since_switch := 999
	for _i in range(frames):
		await process_frame
		for e in m.enemies:
			if not is_instance_valid(e):
				continue
			var eid: int = e.get_instance_id()
			if hp_prev.has(eid):
				var before: float = hp_prev[eid]
				if e.hp < before:
					hits += 1
					dmg += before - e.hp
			hp_prev[eid] = e.hp
		if not is_instance_valid(tw):
			continue
		if tw.current_target != null:
			var tid: int = tw.current_target.get_instance_id()
			if tid != last_tid:
				last_tid = tid
				since_switch = 0
			since_switch += 1
			max_err = maxf(max_err, tw.last_aim_error)
			# 稳态误差：换目标后 20 帧内的初始对准不计入
			if since_switch > 20 and tw.last_aim_error > 0.0001:
				ss_sum += tw.last_aim_error
				ss_n += 1
		else:
			last_tid = 0
		if tw.current_target != null and tw.cooldown <= 0.0 \
				and tw.last_aim_error > tw.aim_tolerance:
			wait_streak += 1
			max_wait = maxi(max_wait, wait_streak)
		else:
			wait_streak = 0
	return {
		"type": tw.tower_type, "route": route,
		"shots": tw.shots_fired - shots0, "hits": hits, "dmg": dmg,
		"sw": tw.target_switches - sw0, "stall": tw.stall_fires,
		"err": max_err, "avg_ss": ss_sum / float(maxi(ss_n, 1)), "wait": max_wait,
	}

# ------------------------------------------------------------
# T1：三条路线分别被对应平台的炮塔覆盖（每条路线单独场景，归属清晰）
# ------------------------------------------------------------
func _t1_route_coverage() -> void:
	print("--- T1 三路线覆盖（单塔隔离） ---")
	var cases := [
		{"route": "north", "slot": 0},
		{"route": "mid", "slot": 3},
		{"route": "south", "slot": 4},
	]
	for c in cases:
		var m := await _load_main()
		m.path_manager.reset_grid()
		_open_mid(m)
		m.gold = 5000
		var slot: int = int(c["slot"])
		m._on_build_choice("minigun", slot)
		await process_frame
		var tw: DetourTower = m.towers[slot]
		var n: int = m.path_manager.route_world_points(String(c["route"])).size()
		for k in range(3):
			_put_enemy(m, String(c["route"]), int(float(n) * (0.25 + 0.15 * k)), false)
		await process_frame
		var d: Dictionary = await _measure(m, tw, 300, String(c["route"]))
		rows.append(d)
		_ok(int(d["shots"]) > 0,
			"T1 %s线被 slot%d 机枪塔覆盖" % [String(c["route"]), slot],
			"shots=%d hits=%d" % [int(d["shots"]), int(d["hits"])])
		_ok(int(d["stall"]) == 0, "T1 %s线无安全网兜底" % String(c["route"]),
			"stall=%d" % int(d["stall"]))
		_ok(int(d["sw"]) <= 3, "T1 %s线目标锁定稳定" % String(c["route"]),
			"sw=%d/300f" % int(d["sw"]))
		_ok(int(d["wait"]) <= 12, "T1 %s线无持续转头不开火" % String(c["route"]),
			"最长待发=%d帧" % int(d["wait"]))

# ------------------------------------------------------------
# T1b：三塔三线同时开火，互不干扰（只验证都能开火，不做归属统计）
# ------------------------------------------------------------
func _t1b_simultaneous() -> void:
	print("--- T1b 三塔三线同时作战 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	_open_mid(m)
	m.gold = 5000
	for slot in [0, 3, 4]:
		m._on_build_choice("minigun", slot)
	await process_frame
	var routes := ["north", "mid", "south"]
	for r in routes:
		var n: int = m.path_manager.route_world_points(r).size()
		for k in range(3):
			_put_enemy(m, r, int(float(n) * (0.28 + 0.14 * k)), false)
	await process_frame
	_ok(m.enemies.size() == 9, "T1b 九敌人同时存在", "enemies=%d" % m.enemies.size())
	var s0 := {}
	for slot in [0, 3, 4]:
		s0[slot] = (m.towers[slot] as DetourTower).shots_fired
	for _i in range(240):
		await process_frame
	var fired := 0
	var detail := ""
	for slot in [0, 3, 4]:
		var tw: DetourTower = m.towers[slot]
		var n: int = tw.shots_fired - int(s0[slot])
		detail += "slot%d=%d " % [slot, n]
		if n > 0:
			fired += 1
	_ok(fired == 3, "T1b 三塔各自都在开火（互不阻塞）", detail)

# ------------------------------------------------------------
# T2：炮口朝向与子弹实际飞行方向一致
# ------------------------------------------------------------
func _t2_barrel_vs_projectile() -> void:
	print("--- T2 炮口方向 vs 弹道方向 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m._on_build_choice("minigun", 8)
	await process_frame
	var tw: DetourTower = m.towers[8]
	var e := _put_enemy(m, "north", 3, true)
	e.global_position = tw.global_position + Vector3(2.4, 0, -2.0)
	await process_frame
	tw.current_target = e
	tw.cooldown = 0.0
	tw._do_fire(e)
	await physics_frame
	var proj: Node3D = null
	for ch in m.get_children():
		if ch is DetourProjectile:
			proj = ch
	_ok(proj != null, "T2 开火生成子弹")
	if proj == null:
		return
	var barrel := -tw.head.global_transform.basis.z
	barrel.y = 0.0
	barrel = barrel.normalized()
	var p0: Vector3 = proj.global_position
	await physics_frame
	var p1: Vector3 = proj.global_position
	var flight := p1 - p0
	flight.y = 0.0
	_ok(flight.length() > 0.01, "T2 子弹确实在飞行", "d=%.3f" % flight.length())
	flight = flight.normalized()
	var ang := rad_to_deg(absf(barrel.angle_to(flight)))
	_ok(ang < 3.0, "T2 炮口朝向与弹道夹角 < 3°", "angle=%.2f°" % ang)
	var to_t := e.global_position - proj.global_position
	to_t.y = 0.0
	var at := rad_to_deg(absf(flight.angle_to(to_t.normalized())))
	_ok(at < 5.0, "T2 弹道指向当前目标", "angle=%.2f°" % at)
	# 子弹应从炮口位置生成，而不是塔心
	var mz := 0.0
	if tw.head != null:
		var m1: Node3D = tw.head.get_node_or_null("MuzzleL")
		var m2: Node3D = tw.head.get_node_or_null("MuzzleR")
		if m1 and m2:
			mz = ((m1.global_position + m2.global_position) * 0.5).y
	var dy := absf(mz - p0.y) if mz > 0.0 else 999.0
	_ok(mz > 0.0 and dy < 0.12, "T2 子弹从炮口位置生成",
		"muzzle_y=%.2f proj_y=%.2f" % [mz, p0.y])

# ------------------------------------------------------------
# T3：子弹追踪移动目标
# ------------------------------------------------------------
func _t3_projectile_homing() -> void:
	print("--- T3 子弹追踪移动目标 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m._on_build_choice("cannon", 8)
	await process_frame
	var tw: DetourTower = m.towers[8]
	var e := _put_enemy(m, "south", 6, false)
	e.global_position = tw.global_position + Vector3(3.0, 0, 3.0)
	e.path = [e.global_position, e.global_position + Vector3(9, 0, 0)]
	e.path_index = 1
	e.move_speed = 2.4
	e.progress = 0.5
	await process_frame
	tw.current_target = e
	tw.cooldown = 0.0
	var hp0: float = e.hp
	tw._do_fire(e)
	await physics_frame
	var proj: Node3D = null
	for ch in m.get_children():
		if ch is DetourProjectile:
			proj = ch
	_ok(proj != null, "T3 生成追踪弹")
	if proj == null:
		return
	var max_dev := 0.0
	var samples := 0
	for _i in range(10):
		if not is_instance_valid(proj):
			break
		var a: Vector3 = proj.global_position
		await physics_frame
		if not is_instance_valid(proj):
			break
		var v: Vector3 = proj.global_position - a
		if v.length() < 0.001:
			continue
		var to_t: Vector3 = e.global_position - proj.global_position
		to_t.y = 0.0
		if to_t.length() < 0.2:
			continue
		var dev := rad_to_deg(absf(v.normalized().angle_to(to_t.normalized())))
		max_dev = maxf(max_dev, dev)
		samples += 1
	for _i in range(120):
		await process_frame
		if not is_instance_valid(proj) or e.hp < hp0:
			break
	_ok(e.hp < hp0, "T3 追踪弹命中移动目标", "hp %.1f -> %.1f" % [hp0, e.hp])
	_ok(samples >= 3 and max_dev < 25.0, "T3 飞行全程紧跟目标（非直线飞走）",
		"samples=%d 最大偏离=%.1f°" % [samples, max_dev])

# ------------------------------------------------------------
# T4：射程边界精度
# ------------------------------------------------------------
func _t4_range_precision() -> void:
	print("--- T4 射程边界精度 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m._on_build_choice("minigun", 8)
	await process_frame
	var tw: DetourTower = m.towers[8]
	_ok(absf(tw.range - 4.5) < 0.001, "T4 普通平台射程 4.5（未被意外加成）",
		"range=%.2f" % tw.range)
	var e := _put_enemy(m, "north", 2, true)
	var base: Vector3 = tw.global_position
	e.global_position = base + Vector3(4.49, 0, 0)
	_ok(tw._in_range(e), "T4 距 4.49 判定在射程内")
	e.global_position = base + Vector3(4.51, 0, 0)
	_ok(not tw._in_range(e), "T4 距 4.51 判定在射程外")
	e.global_position = base + Vector3(3.2, 0, 3.2)
	_ok(not tw._in_range(e), "T4 斜向 4.53 判定超程（径向而非轴向）")
	e.global_position = base + Vector3(0, 1.6, 4.0)
	_ok(tw._in_range(e), "T4 高度差不影响平面射程判定")
	m._on_build_choice("minigun", 3)
	await process_frame
	var hi: DetourTower = m.towers[3]
	_ok(absf(hi.range - 5.1) < 0.001, "T4 高地塔射程 5.1（+0.6 生效）",
		"range=%.2f high_ground=%s" % [hi.range, str(hi.on_high_ground)])

# ------------------------------------------------------------
# T5：升级与出售
# ------------------------------------------------------------
func _t5_upgrade_and_sell() -> void:
	print("--- T5 升级与出售 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	m._on_build_choice("cannon", 8)
	await process_frame
	var tw: DetourTower = m.towers[8]
	_ok(tw.level == 1, "T5 初始等级 Lv1")
	_ok(tw.upgrade_cost() == 90, "T5 Lv1→Lv2 费用 90", "cost=%d" % tw.upgrade_cost())
	var g0: int = m.gold
	m._on_upgrade_requested(8)
	_ok(tw.level == 2 and m.gold == g0 - 90, "T5 升到 Lv2 扣费正确",
		"lv=%d gold %d->%d" % [tw.level, g0, m.gold])
	_ok(tw.upgrade_cost() == 150, "T5 Lv2→Lv3 费用 150", "cost=%d" % tw.upgrade_cost())
	m._on_upgrade_requested(8)
	_ok(tw.level == 3, "T5 升到 Lv3")
	_ok(tw.upgrade_cost() == -1, "T5 满级后升级费用 -1")
	var g1: int = m.gold
	m._on_upgrade_requested(8)
	_ok(m.gold == g1, "T5 满级再升级不扣钱", "gold=%d" % m.gold)
	_ok(absf(float(C.UPGRADE_DAMAGE_MULT[2]) - 2.0) < 0.001, "T5 Lv3 伤害倍率 2.0×")
	var inv: int = tw.invested
	var expect := int(float(inv) * C.SELL_RATIO)
	var g2: int = m.gold
	m._on_sell_requested(8)
	_ok(not m.towers.has(8), "T5 出售后塔被移除")
	_ok(m.gold == g2 + expect, "T5 出售返还 invested×0.6",
		"invested=%d 返还=%d" % [inv, expect])
	_ok(String(m.path_manager.grid.get_cell(C.BUILD_CELLS[8]).occupied) == "",
		"T5 出售后平台占用已释放")

# ------------------------------------------------------------
# T6：炮塔主体 / 炮管 / 底座均可选中
# ------------------------------------------------------------
func _t6_pick_parts() -> void:
	print("--- T6 炮塔部位拾取 ---")
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 5000
	var tri := [["minigun", 8], ["cannon", 9], ["tesla", 10]]
	for t in tri:
		m._on_build_choice(String(t[0]), int(t[1]))
	await process_frame
	var cam: Camera3D = m.world.main_camera
	for t in tri:
		var slot: int = int(t[1])
		var tw: DetourTower = m.towers[slot]
		var base: Vector3 = tw.global_position
		var parts := {
			"底座": base + Vector3(0, 0.18, 0),
			"主体": base + Vector3(0, 0.85, 0),
			"顶部": base + Vector3(0, 1.70, 0),
		}
		for k in parts:
			var sp: Vector2 = cam.unproject_position(parts[k])
			var got: DetourTower = m._ray_pick_tower(sp)
			_ok(got == tw, "T6 %s %s可选中" % [String(C.TOWERS[t[0]]["name"]), String(k)],
				"screen=(%.0f,%.0f)" % [sp.x, sp.y])
		var muzzle := base + Vector3(0, 0.90, -0.85)
		var sp2: Vector2 = cam.unproject_position(muzzle)
		var got2: DetourTower = m._ray_pick_tower(sp2)
		_ok(got2 == tw, "T6 %s 炮管部位可选中" % String(C.TOWERS[t[0]]["name"]),
			"screen=(%.0f,%.0f)" % [sp2.x, sp2.y])

# ------------------------------------------------------------
# T7：静止靶下三塔的实际输出节奏
# ------------------------------------------------------------
func _t7_static_target_rate() -> void:
	print("--- T7 静止靶持续开火（三塔节奏） ---")
	var types := ["minigun", "cannon", "tesla"]
	var slots := [8, 9, 10]
	for i in range(3):
		var m := await _load_main()
		m.path_manager.reset_grid()
		m.gold = 5000
		m._on_build_choice(types[i], slots[i])
		await process_frame
		var tw: DetourTower = m.towers[slots[i]]
		var e := _put_enemy(m, "north", 3, true)
		e.global_position = tw.global_position + Vector3(1.8, 0, -1.6)
		e.hp = 99999.0
		e.max_hp = 99999.0
		await process_frame
		var d: Dictionary = await _measure(m, tw, 300, "static")
		rows.append(d)
		var expect := 5.0 / tw.interval
		_ok(int(d["shots"]) >= int(expect * 0.6),
			"T7 %s 5 秒开火次数接近理论值" % String(C.TOWERS[types[i]]["name"]),
			"shots=%d 理论≈%.0f interval=%.2f" % [int(d["shots"]), expect, tw.interval])
		_ok(int(d["wait"]) <= 10,
			"T7 %s 无持续转头不开火" % String(C.TOWERS[types[i]]["name"]),
			"最长待发=%d帧" % int(d["wait"]))
		_ok(int(d["stall"]) == 0,
			"T7 %s 未触发安全网" % String(C.TOWERS[types[i]]["name"]),
			"stall=%d" % int(d["stall"]))
		_ok(int(d["hits"]) > 0,
			"T7 %s 实际命中" % String(C.TOWERS[types[i]]["name"]),
			"hits=%d dmg=%.1f" % [int(d["hits"]), float(d["dmg"])])
