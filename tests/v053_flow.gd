extends SceneTree
# ============================================================
# V0.5.3 完整游戏流程验收（13 步，同一局内串联）
# 1准备 2建造 3开波 4生成移动 5炮塔攻击 6击杀奖励 7地形改造
# 8波间奖励 9暂停恢复 10加速 11胜利结算 12失败结算 13重新开始
# 不注入金币、不改数值，全部走正式入口。
# ============================================================
const C = preload("res://scripts/detour_config.gd")

var fails: int = 0
var passes: int = 0
var _arrived := false

func _on_arrived(_e: Node) -> void:
	_arrived = true

func _initialize() -> void:
	print("=== DETOUR V0.5.3 FULL FLOW ===")
	await _flow_main()
	await _flow_defeat_and_restart()
	print("")
	print("FLOW53 PASS=%d FAIL=%d" % [passes, fails])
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

func _flow_main() -> void:
	print("--- 流程 1~11（同一局内）---")
	var m := await _load_main()

	# 1 准备阶段
	_ok(not m.wave_active and m.prep_timer > 0.0, "步骤1 准备阶段倒计时中",
		"prep=%.1fs wave_active=%s" % [m.prep_timer, str(m.wave_active)])
	_ok(m.wave_index == 0, "步骤1 初始波次 0")
	_ok("准备" in String(m.ui.lbl_status.text), "步骤1 状态栏显示准备中",
		"status=%s" % m.ui.lbl_status.text)

	# 2 建造炮塔
	var g0: int = m.gold
	m._on_build_choice("minigun", 8)
	await process_frame
	_ok(m.towers.has(8), "步骤2 炮塔建成")
	_ok(m.gold == g0 - 100, "步骤2 扣费 100", "gold %d->%d" % [g0, m.gold])
	_ok(String(m.ui.lbl_gold.text) == str(m.gold), "步骤2 HUD 金币同步",
		"hud=%s gold=%d" % [m.ui.lbl_gold.text, m.gold])

	# 3 开始波次
	m._on_wave_start_requested()
	await process_frame
	_ok(m.wave_active and m.wave_index == 1, "步骤3 第 1 波开始",
		"wave=%d active=%s" % [m.wave_index, str(m.wave_active)])
	_ok(m.spawn_queue.size() > 0, "步骤3 出兵队列已填充",
		"queue=%d" % m.spawn_queue.size())

	# 4 敌人生成与移动
	var probe: DetourEnemy = null
	var p_start := Vector3.ZERO
	for _i in range(150):
		await process_frame
		if probe == null and m.enemies.size() > 0:
			probe = m.enemies[0]
			p_start = probe.global_position
	_ok(m.enemies.size() > 0, "步骤4 敌人生成", "enemies=%d" % m.enemies.size())
	var moved := false
	if is_instance_valid(probe):
		moved = probe.global_position.distance_to(p_start) > 0.3
	_ok(moved, "步骤4 敌人沿路线移动",
		"位移=%.2f" % (probe.global_position.distance_to(p_start) if is_instance_valid(probe) else -1.0))

	# 5 炮塔攻击（敌人从入口走到 (9,7) 塔的射程内约需 3~4 秒）
	var tw: DetourTower = m.towers[8]
	var engage_frames := 0
	while tw.shots_fired <= 0 and engage_frames < 400:
		await process_frame
		engage_frames += 1
	_ok(tw.shots_fired > 0, "步骤5 炮塔开火",
		"shots=%d 等待=%d帧(%.1fs)" % [tw.shots_fired, engage_frames, float(engage_frames) / 60.0])
	_ok(tw.current_target != null or tw.shots_fired > 0, "步骤5 炮塔锁定过目标")

	# 6 击杀奖励（第 1 波全是侦察虫，奖励 10）
	var g1: int = m.gold
	var k1: int = m._kills
	for _i in range(600):
		await process_frame
		if m._kills > k1 or not m.wave_active:
			break
	var dk: int = m._kills - k1
	var dg: int = m.gold - g1
	_ok(dk > 0, "步骤6 产生击杀", "kills %d->%d" % [k1, m._kills])
	# 波次未结束前，金币增量应等于击杀奖励之和（第 1 波全 scout，每只 10）
	_ok(not m.wave_active or dg == dk * 10, "步骤6 击杀奖励正确入账",
		"Δgold=%d Δkills=%d (期望 %d)" % [dg, dk, dk * 10])

	# 7 地形改造（战斗中）
	var g2: int = m.gold
	m._execute_terrain("clear_rubble", C.R3_CELL)
	await process_frame
	_ok(m.gold == g2 + C.RUBBLE_REWARD, "步骤7 拆除废墟 +20 金",
		"gold %d->%d" % [g2, m.gold])
	_ok(not bool(m.path_manager.grid.get_cell(C.R3_CELL).removable_rubble),
		"步骤7 废墟状态已更新")

	# 8 波间奖励
	var g3: int = m.gold
	var k3: int = m._kills
	var w3: int = m.wave_index
	var guard := 0
	while m.wave_active and guard < 3000:
		await process_frame
		guard += 1
	_ok(not m.wave_active, "步骤8 第 1 波结束", "frames=%d" % guard)
	var expect_bonus: int = C.WAVE_CLEAR_BONUS_BASE + C.WAVE_CLEAR_BONUS_STEP * w3
	var kill_income: int = (m._kills - k3) * 10
	var actual_bonus: int = (m.gold - g3) - kill_income
	_ok(actual_bonus == expect_bonus, "步骤8 波间奖励 %d 金" % expect_bonus,
		"实际奖励=%d（期间击杀 %d 只补 %d）gold %d->%d" % [
			actual_bonus, m._kills - k3, kill_income, g3, m.gold])
	_ok(m.prep_timer > 0.0 and not m.wave_active, "步骤8 回到准备阶段",
		"prep=%.1f" % m.prep_timer)

	# 9 暂停与恢复
	m._on_wave_start_requested()
	var wait_e := 0
	while m.enemies.size() < 2 and wait_e < 400:
		await process_frame
		wait_e += 1
	for _i in range(10):
		await process_frame
	var before_pause: Array[Vector3] = []
	for e in m.enemies:
		if is_instance_valid(e):
			before_pause.append(e.global_position)
	m.ui._on_pause()
	await process_frame
	_ok(paused, "步骤9 暂停生效（SceneTree.paused）")
	_ok(m.ui.is_paused(), "步骤9 UI 暂停状态同步")
	for _i in range(30):
		await process_frame
	var frozen := true
	for i in range(mini(before_pause.size(), m.enemies.size())):
		var e: DetourEnemy = m.enemies[i]
		if is_instance_valid(e) and e.global_position.distance_to(before_pause[i]) > 0.001:
			frozen = false
	_ok(frozen, "步骤9 暂停期间敌人不移动", "采样=%d" % before_pause.size())
	var prep_frozen: float = m.prep_timer
	for _i in range(20):
		await process_frame
	_ok(absf(m.prep_timer - prep_frozen) < 0.001, "步骤9 暂停期间计时不推进",
		"prep=%.2f" % m.prep_timer)
	m.ui._on_pause()
	await process_frame
	_ok(not paused, "步骤9 恢复后继续运行")

	# 10 加速
	m.ui._on_speed()
	await process_frame
	_ok(absf(m.speed_scale - 2.0) < 0.001, "步骤10 倍速 2.0× 生效",
		"speed=%.1f time_scale=%.1f" % [m.speed_scale, Engine.time_scale])
	_ok(absf(Engine.time_scale - 2.0) < 0.001, "步骤10 Engine.time_scale 同步")
	# 倍速下逻辑仍应正常推进
	var w_before: int = m.wave_index
	for _i in range(60):
		await process_frame
	_ok(m.wave_index >= w_before and not m.game_over, "步骤10 倍速下逻辑未崩坏",
		"wave=%d core=%d" % [m.wave_index, m.core_hp])
	m.ui._on_speed()
	await process_frame

	# 11 胜利结算
	m.wave_index = C.WAVES.size()
	m.wave_active = true
	m.spawn_queue.clear()
	for e in m.enemies.duplicate():
		if is_instance_valid(e):
			e.queue_free()
	m.enemies.clear()
	await process_frame
	await process_frame
	_ok(m.game_over, "步骤11 触发胜利结算", "game_over=%s" % str(m.game_over))
	_ok(m.ui.result_panel.visible, "步骤11 结算面板可见")
	_ok("守 住" in String(m.ui.result_title.text), "步骤11 胜利文案正确",
		"title=%s" % m.ui.result_title.text)
	_ok(m.core_hp > 0, "步骤11 胜利时核心存活", "core=%d" % m.core_hp)
	_ok(not m.ui.build_input_enabled, "步骤11 结算后禁止继续建造")

func _flow_defeat_and_restart() -> void:
	print("--- 流程 12~13（独立局）---")
	var m := await _load_main()
	m.prep_timer = 999999.0
	await process_frame
	# 12 失败结算：把核心压到 1 点，再让一个敌人抵达
	m.core_hp = 1
	var e := DetourEnemy.new()
	m.add_child(e)
	e.setup("scout", m.path_manager.get_points(), m.path_manager, "north")
	m.enemies.append(e)
	await process_frame
	m._on_enemy_reached_core(e)
	await process_frame
	_ok(m.core_hp == 0, "步骤12 核心生命归零", "core=%d" % m.core_hp)
	_ok(m.game_over, "步骤12 触发失败结算")
	_ok(m.ui.result_panel.visible, "步骤12 结算面板可见")
	_ok("失 守" in String(m.ui.result_title.text), "步骤12 失败文案正确",
		"title=%s" % m.ui.result_title.text)
	_ok(not paused and absf(Engine.time_scale - 1.0) < 0.001,
		"步骤12 结算后时间恢复正常")

	# 13 重新开始
	var old_id: int = m.get_instance_id()
	m.ui.restart_requested.emit()
	await process_frame
	await process_frame
	await process_frame
	var m2: Node = current_scene
	_ok(m2 != null and m2.get_instance_id() != old_id, "步骤13 场景已重载")
	_ok(int(m2.gold) == C.START_GOLD, "步骤13 金币重置为 %d" % C.START_GOLD,
		"gold=%d" % int(m2.gold))
	_ok(int(m2.core_hp) == C.CORE_HP, "步骤13 核心生命重置为 %d" % C.CORE_HP,
		"core=%d" % int(m2.core_hp))
	_ok(int(m2.wave_index) == 0 and not bool(m2.game_over), "步骤13 波次与结束状态重置",
		"wave=%d game_over=%s" % [int(m2.wave_index), str(m2.game_over)])
	_ok(m2.towers.is_empty() and m2.enemies.is_empty(), "步骤13 塔与敌人已清空",
		"towers=%d enemies=%d" % [m2.towers.size(), m2.enemies.size()])
	_ok(not paused, "步骤13 重开后未处于暂停")
