extends SceneTree
# ============================================================
# V0.5.3 四种战略布局实战（完整 16 波，不注入金币，不改数值）
# 布局A 北线持续火力 / B 中央爆发 / C 南线减速 / D 混合改道
# 记录：建造成本、塔数与类型、击杀、核心剩余、剩余金币、无效建造
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const MAX_FRAMES := 60000

var results: Array[Dictionary] = []

func _initialize() -> void:
	print("=== DETOUR V0.5.3 LAYOUT TEST ===")
	var t0 := Time.get_ticks_msec()
	for key in ["A", "B", "C", "D"]:
		await _run_layout(key)
	print("")
	print("=== LAYOUT SUMMARY ===")
	for r in results:
		print("  %s %-14s cost=%-4d towers=%-2d(%s) kills=%-3d core=%-2d/%-2d gold=%-4d wave=%-2d/%d %s idle=%d" % [
			String(r["key"]), String(r["name"]), int(r["cost"]), int(r["count"]),
			String(r["mix"]), int(r["kills"]), int(r["core"]), C.CORE_HP,
			int(r["gold"]), int(r["wave"]), C.WAVES.size(),
			"WIN " if bool(r["win"]) else "LOSE", int(r["idle"])])
	print("")
	print("用时 %.1fs" % (float(Time.get_ticks_msec() - t0) / 1000.0))
	quit(0)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene

# 布局定义：towers 为 (type, slot) 建造顺序；ops 为地形操作（在开波前执行）
func _policy(key: String) -> Dictionary:
	# 布局设计原则：以任务书指定的重点路线/塔种为主，但对另一条分流出兵路线
	# 保留最低限度补防。否则"只守一条路"会在第 3 波被另一条路的敌人直接穿核心，
	# 得到的是"漏防"结论而不是塔种价值结论。
	match key:
		"A":
			return {
				"name": "北线持续火力(机枪为主)",
				"ops": [],
				"towers": [
					["minigun", 0], ["minigun", 6], ["minigun", 7],   # 北线三座
					["minigun", 11],                                  # 南线最低补防
				],
				"upgrade_order": [0, 6, 7, 11],
			}
		"B":
			return {
				"name": "中央区域爆发(重炮为主)",
				"ops": [],
				"towers": [
					["cannon", 8], ["cannon", 9], ["cannon", 3],
				],
				"upgrade_order": [8, 9, 3],
			}
		"C":
			return {
				"name": "南线减速控制(电磁+补伤)",
				"ops": [],
				"towers": [
					["tesla", 4], ["tesla", 10],     # 南线双电磁控场
					["minigun", 5], ["minigun", 11], # 补足击杀能力
				],
				"upgrade_order": [4, 10, 5, 11],
			}
		_:
			return {
				"name": "混合防御+建墙改道",
				"ops": [
					["clear_rubble", C.R1_CELL],
					["clear_rubble", C.R2_CELL],
					["build_wall", Vector2i(6, 4)],   # 封北线，迫使敌人走中/南
				],
				"towers": [
					["cannon", 3], ["tesla", 11], ["minigun", 10], ["cannon", 8],
				],
				"upgrade_order": [3, 11, 10, 8],
			}

func _run_layout(key: String) -> void:
	var pol := _policy(key)
	print("")
	print("--- 布局%s：%s ---" % [key, String(pol["name"])])
	var m := await _load_main()
	m.path_manager.reset_grid()
	var gold_start: int = m.gold
	var spent := 0

	# 战前地形改造（用正式执行链，扣钱/给钱都会真实发生）
	for op in pol["ops"]:
		m._execute_terrain(String(op[0]), op[1] as Vector2i)
	await process_frame

	var towers: Array = pol["towers"]
	var up_order: Array = pol["upgrade_order"]
	var built: Dictionary = {}
	var frames := 0
	var last_wave := 0
	var wave_log: Array[String] = []

	while frames < MAX_FRAMES:
		await process_frame
		frames += 1
		if m.game_over:
			break
		# 准备阶段执行建造策略（金币够就建，不够就等波次奖励）
		if not m.wave_active:
			var progressed := false
			for t in towers:
				var slot: int = int(t[1])
				if m.towers.has(slot):
					continue
				var cost: int = int(C.TOWERS[String(t[0])]["cost"])
				if m.gold >= cost:
					m._on_build_choice(String(t[0]), slot)
					spent += cost
					progressed = true
			# 全部建完后再升级（优先把已有塔往上推）
			if m.towers.size() >= towers.size():
				for slot in up_order:
					var s: int = int(slot)
					if not m.towers.has(s):
						continue
					var tw: DetourTower = m.towers[s]
					var uc: int = tw.upgrade_cost()
					if uc > 0 and m.gold >= uc + 60:
						m._on_upgrade_requested(s)
						spent += uc
						progressed = true
			m.prep_timer = 0.0  # 跳过 12 秒等待，直接进入下一波
		if m.wave_index > last_wave:
			last_wave = m.wave_index
			wave_log.append("W%d:core%d/gold%d/kill%d" % [
				m.wave_index, m.core_hp, m.gold, m._kills])

	# 统计
	var idle := 0
	var mix := ""
	var counts := {}
	for slot in m.towers:
		var tw: DetourTower = m.towers[slot]
		if tw.shots_fired <= 0:
			idle += 1
		counts[tw.tower_type] = int(counts.get(tw.tower_type, 0)) + 1
	for t in ["minigun", "cannon", "tesla"]:
		if counts.has(t):
			mix += "%s%d " % [t.substr(0, 3), int(counts[t])]
	var rec := {
		"key": key, "name": String(pol["name"]),
		"cost": spent, "count": m.towers.size(), "mix": mix.strip_edges(),
		"kills": m._kills, "core": m.core_hp,
		"gold": m.gold, "wave": m.wave_index, "win": m.game_over and m.core_hp > 0,
		"idle": idle, "frames": frames,
		"gold_start": gold_start, "leaked": m.leaked,
	}
	results.append(rec)
	print("  cost=%d towers=%d(%s) kills=%d core=%d/%d gold=%d wave=%d/%d frames=%d idle=%d leaked=%d" % [
		spent, m.towers.size(), mix, m._kills, m.core_hp, C.CORE_HP, m.gold,
		m.wave_index, C.WAVES.size(), frames, idle, m.leaked])
	print("  波次轨迹: " + " | ".join(wave_log))
	# 单塔明细（用于判断无效建造）
	for slot in m.towers:
		var tw: DetourTower = m.towers[slot]
		print("    slot%-2d %-7s Lv%d shots=%-4d 存活=%s" % [
			int(slot), tw.tower_type, tw.level, tw.shots_fired, str(is_instance_valid(tw))])
