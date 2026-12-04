extends SceneTree
# ============================================================
# V0.5 垂直切片验收：三路线分流 / 动态重寻路 / 前6波战斗
# 不使用注入金币，仅验证系统协同（非经济平衡结论）。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: Array[String] = []

func _initialize() -> void:
	print("=== DETOUR V0.5 VERTICAL SLICE ===")
	await _test_route_split()
	await _test_dynamic_reroute()
	await _test_first6_waves()
	print("V050 SLICE FAIL: ", fails.size())
	for f in fails:
		print("   - ", f)
	quit(1 if fails.size() > 0 else 0)

func _ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		print("  PASS  ", name, "  | ", detail)
	else:
		fails.append(name)
		print("  FAIL  ", name, "  | ", detail)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene

# --- 1. 三路线分流：出兵轮询应覆盖多条路线 ---
func _test_route_split() -> void:
	var m := await _load_main()
	m.path_manager.reset_grid()
	# 双拆开放中线，三条路线都可走
	m.path_manager.apply_terrain_change("clear_rubble", C.R1_CELL)
	m.path_manager.apply_terrain_change("clear_rubble", C.R2_CELL)
	var seen: Dictionary = {}
	for i in range(12):
		var key: String = m.path_manager.pick_route_for_spawn()
		seen[key] = int(seen.get(key, 0)) + 1
	var kinds: int = 0
	for k in seen:
		if int(seen[k]) > 0:
			kinds += 1
	_ok(kinds == 3, "SLICE-1 三路线均被分配（分流生效）",
		"分布=%s" % str(seen))
	# 敌人 setup 后各自持有不同 route_key
	m.gold = 3000
	for slot in range(3):
		m._on_build_choice("cannon", slot)
	m._on_wave_start_requested()
	# 等待足够出兵（spawn_timer 初始0.5s，60fps 约30帧；放120帧覆盖多个敌人）
	for _i in range(120):
		await process_frame
	var ekeys: Dictionary = {}
	for e in m.enemies:
		if is_instance_valid(e):
			ekeys[e.route_key] = int(ekeys.get(e.route_key, 0)) + 1
	_ok(ekeys.size() >= 2, "SLICE-2 实际出兵敌人分属多条路线",
		"敌人路线=%s" % str(ekeys))

# --- 2. 动态重寻路：战斗期建墙后敌人 route_key 更新且路径有效 ---
func _test_dynamic_reroute() -> void:
	var m := await _load_main()
	m.path_manager.reset_grid()
	m.gold = 3000
	# 生成一个走北线的敌人（直接调用主控出兵并取回引用）
	m._spawn_enemy("scout")
	await process_frame
	var enemy = m.enemies[m.enemies.size() - 1]
	enemy.route_key = "north"
	enemy.setup("scout", m.path_manager.route_world_points("north"), m.path_manager, "north")
	var old_path_len: int = enemy.path.size()
	# 战斗期建墙封北线 W1(6,4)
	m.wave_active = true
	m._execute_terrain("build_wall", Vector2i(6, 4))
	_ok(not m.path_manager.route_available("north"), "SLICE-3 战斗期建墙封北线成功")
	# 调用重寻路
	m._reroute_live_enemies()
	_ok(enemy.route_key != "north" and enemy.path.size() > 0,
		"SLICE-4 存活敌人自动改走其他路线",
		"new_route=%s path=%d (old=%d)" % [enemy.route_key, enemy.path.size(), old_path_len])
	m.wave_active = false

# --- 3. 前6波垂直切片：满塔可通关前6波 ---
func _test_first6_waves() -> void:
	var m := await _load_main()
	m.gold = 10000  # 注入仅用于验证链路可跑，非经济结论
	for slot in range(C.BUILD_CELLS.size()):
		var kind := "minigun" if slot % 3 == 0 else ("cannon" if slot % 3 == 1 else "tesla")
		m._on_build_choice(kind, slot)
		m._on_upgrade_requested(slot)
		m._on_upgrade_requested(slot)
	_ok(m.towers.size() == C.BUILD_CELLS.size(), "SLICE-5 全部建造平台可建塔",
		"towers=%d pads=%d" % [m.towers.size(), C.BUILD_CELLS.size()])
	# 跑前6波
	m._on_wave_start_requested()
	var frames := 0
	while m.wave_index < 6 and not m.game_over and frames < 120000:
		await process_frame
		frames += 1
	_ok(not m.game_over and m.wave_index >= 6,
		"SLICE-6 前6波垂直切片通关（三路线分流下）",
		"wave=%d core=%d frames=%d" % [m.wave_index, m.core_hp, frames])
	_ok(m.core_hp > 0, "SLICE-7 前6波核心存活", "core=%d" % m.core_hp)
