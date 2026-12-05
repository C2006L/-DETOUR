extends SceneTree
# ============================================================
# V0.5.3 炮塔实际输出测量（多目标场景）
# 单塔隔离，6 个高血量静止目标分布在射程内不同距离/角度，
# 跑 10 秒，统计总伤害、命中事件数、有效目标数。
# 用于给出"溅射 / 范围伤害"的真实收益，而非配置表理论值。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: int = 0
var passes: int = 0

func _initialize() -> void:
	print("=== DETOUR V0.5.3 TOWER DPS ===")
	for t in ["minigun", "cannon", "tesla"]:
		await _run(t, 1)
	for t in ["minigun", "cannon", "tesla"]:
		await _run(t, 6)
	print("")
	print("DPS53 PASS=%d FAIL=%d" % [passes, fails])
	quit(0)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene

func _run(type: String, n_targets: int) -> void:
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 99999
	m.prep_timer = 999999.0
	m._on_build_choice(type, 8)
	await process_frame
	var tw: DetourTower = m.towers[8]
	var base: Vector3 = tw.global_position
	# 目标分布在塔前方 1.2~2.8 格，互不重叠，确保都在射程内
	var offsets := [
		Vector3(0, 0, -1.2), Vector3(1.1, 0, -1.1), Vector3(-1.1, 0, -1.1),
		Vector3(0.6, 0, -2.2), Vector3(-0.6, 0, -2.2), Vector3(0, 0, -2.8),
	]
	var pts: Array[Vector3] = m.path_manager.route_world_points("north")
	for i in range(n_targets):
		var e := DetourEnemy.new()
		m.add_child(e)
		e.setup("scout", pts, m.path_manager, "north")
		m.enemies.append(e)
		e.global_position = base + offsets[i]
		e.move_speed = 0.0
		e.max_hp = 999999.0
		e.hp = 999999.0
	await process_frame
	var hp0: Dictionary = {}
	for e in m.enemies:
		hp0[e.get_instance_id()] = e.hp
	var s0: int = tw.shots_fired
	for _i in range(600):
		await process_frame
	var total := 0.0
	var touched := 0
	for e in m.enemies:
		if not is_instance_valid(e):
			continue
		var lost: float = float(hp0[e.get_instance_id()]) - e.hp
		if lost > 0.0:
			touched += 1
			total += lost
	var shots: int = tw.shots_fired - s0
	var nominal_dps: float = float(C.TOWERS[type]["damage"]) / float(C.TOWERS[type]["interval"])
	var dps: float = total / 10.0
	var per_shot: float = total / float(maxi(shots, 1))
	print("  DPS %-7s targets=%d shots=%-3d total=%-8.1f dps=%-6.2f 每发有效伤害=%-5.2f 命中目标数=%d 理论单体dps=%.2f" % [
		type, n_targets, shots, total, dps, per_shot, touched, nominal_dps])

# 对照：静止靶 5 秒的单体节奏（已被 tower_audit 覆盖，这里只做交叉验证）
func _unused() -> void:
	pass
