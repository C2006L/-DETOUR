extends SceneTree
# ============================================================
# V0.6.2 正常经济三布局试玩
# 规则：不注入金币、不预置满塔；只用初始 300 金、击杀奖励、波次奖励与
# 地形改造的正常收支。每波准备阶段按固定优先级尝试建造/升级。
# 布局：A 初始北+南 / B 双拆开中线 / C 双拆后在 (7,7) 封中线。
# 旧版用 V0.4 墙位 (5,7)，在 V0.5 三分支地图不合法，C 实际等于 B。
# 用法：Godot --headless --path <项目> --script res://tests/economy_playtest.gd
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const BOOSTS = preload("res://scripts/detour_boosts.gd")

var lines: Array[String] = []
var m = null

# 每布局的建造优先级：stage = 在第几波准备阶段尝试
func _plan(tag: String) -> Array:
	var common := [
		{"stage": 1, "kind": "minigun", "slot": 3},
		{"stage": 1, "kind": "minigun", "slot": 8},
		{"stage": 2, "kind": "cannon", "slot": 6},
		{"stage": 2, "kind": "minigun", "slot": 0},
		{"stage": 2, "kind": "upgrade", "slot": 3},
		{"stage": 3, "kind": "upgrade", "slot": 8},
		{"stage": 3, "kind": "upgrade", "slot": 6},
		{"stage": 3, "kind": "minigun", "slot": 7},
		{"stage": 3, "kind": "upgrade", "slot": 0},
	]
	# B 布局主路更靠近底部横廊，优先补 (1,10) 与 (17,10) 的火力覆盖
	if tag == "B":
		common[1]["slot"] = 9
		common[3]["slot"] = 1
	# V1.1：C 封回中线后路线与 A 相同（北+南），应沿用 A 的平台策略；
	# 旧脚本沿用 V0.4 的"上方绕行"假设，导致 C 的比较条件不公平。

	# 16 波内容：第 4 波起把剩余平台补齐，之后逐级升满（同一套规则，不因布局特殊化）
	var used := {}
	for a in common:
		if a["kind"] != "upgrade":
			used[int(a["slot"])] = true
	var mix := {2: "cannon", 5: "cannon", 9: "cannon", 4: "tesla", 7: "tesla"}
	var auto: Array = []
	for slot in range(C.BUILD_CELLS.size()):
		if used.has(slot):
			continue
		auto.append({"stage": 4, "kind": String(mix.get(slot, "minigun")), "slot": slot})
	for lv_stage in [5, 8, 11, 14]:
		for slot in range(C.BUILD_CELLS.size()):
			auto.append({"stage": lv_stage, "kind": "upgrade", "slot": slot})
	return common + auto

func _initialize() -> void:
	var options := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.split("=", true, 1)
		if pair.size() == 2:
			options[pair[0]] = pair[1]
	if options.get("--bond-projection", "") == "1":
		await _project_bonds()
		return
	if options.has("--policy"):
		await _run_comparison(String(options.get("--mode", "standard")), String(options["--policy"]),
			String(options.get("--capture-result", "")))
		return
	Engine.time_scale = 8.0
	for tag in ["A", "B", "C"]:
		await _run(tag)
	var f := FileAccess.open("res://tests/economy_playtest.txt", FileAccess.WRITE)
	if f != null:
		for line in lines:
			f.store_line(line)
		f.close()
	for line in lines:
		print(line)
	quit(0)

func _log(text: String) -> void:
	lines.append(text)
	print(text)

func _load() -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene

# Hold the standard two-route layout and assume every enemy is defeated.
# The regular economy matches separately measure the selected card in live combat.
func _project_bonds() -> void:
	root.get_node("DetourSession").select_mode("standard")
	await _load()
	var payouts: Array = []
	for wave in range(1, m.wave_limit + 1):
		m._start_wave()
		var amounts := [0, 0, 0]
		for kind: String in m.spawn_queue:
			var route: String = m.path_manager.pick_route_for_spawn()
			var base := float(C.ENEMIES[kind]["reward"]) * float(m._bounty_for_route(route)) \
				* C.wave_bounty_scale(wave, m.wave_limit)
			amounts[0] += maxi(1, roundi(base))
			amounts[1] += maxi(1, roundi(base * 0.90))
			amounts[2] += maxi(1, roundi(base * 0.80))
		payouts.append(amounts)
		m.spawn_queue.clear()
		m._finish_wave()
	for i in range(payouts.size()):
		var row: Array = payouts[i]
		var lost_a: int = row[0] - row[2]
		if i + 1 < payouts.size():
			lost_a += int(payouts[i + 1][0]) - int(payouts[i + 1][2])
		print("BOND_ROW ", JSON.stringify({"wave": i + 1, "normal": row[0],
			"original_net": 80 - (row[0] - row[1]), "a_net": 80 - lost_a,
			"b_net": 35 - (row[0] - row[1])}))
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit()

# Each policy reuses the same build order and spends only actual session funds.
func _run_comparison(mode: String, policy: String, capture_path: String) -> void:
	var session = root.get_node("DetourSession")
	if not session.MODES.has(mode) or policy not in ["skip", "normal", "economy", "tower", "late_bond", "hold_late"]:
		push_error("Unknown economy mode or policy")
		quit(2)
		return
	session.select_mode(mode)
	_tag = mode + "/" + policy
	await _load()
	m.ui._on_speed()
	var plan := _plan("A")
	var done := {}
	for wave in range(1, m.wave_limit + 1):
		var opening: int = m.gold
		var hp_before: int = m.core_hp
		var kills_before: int = m._kills
		var leaked_before: int = m.leaked
		var hold := policy == "hold_late" and wave >= 12
		var cost := {"build": 0, "upgrade": 0} if hold else _spend(plan, done, wave)
		var after_build: int = m.gold
		var wave_policy := ("skip" if hold else "normal") if policy == "hold_late" else policy
		var card := _choose_for_policy(wave_policy, wave)
		var card_cost := int(BOOSTS.card(card).get("cost", 0))
		var supply: int = m.gold - after_build + card_cost
		var before_start: int = m.gold
		m._on_wave_start_requested()
		var early: int = m.gold - before_start
		var after_start: int = m.gold
		var frames := 0
		var peak_alive := 0
		var closest_progress := 0.0
		while m.wave_active and not m.game_over and frames < 12000:
			await process_frame
			frames += 1
			peak_alive = maxi(peak_alive, m.enemies.size())
			for enemy: DetourEnemy in m.enemies:
				closest_progress = maxf(closest_progress, enemy.progress)
		if m.wave_active:
			push_error("Wave %d did not finish within the frame budget" % wave)
			quit(2)
			return
		var fixed := 0 if m.game_over else C.wave_clear_reward(wave, m.wave_limit)
		var settlements: int = m._kills - kills_before + m.leaked - leaked_before
		var expected := 0
		for group in m.wave_groups(wave):
			expected += int(group["count"])
		if (not m.game_over or m.core_hp > 0) and settlements != expected:
			push_error("Wave %d settlement count differs from its configuration" % wave)
			quit(2)
			return
		var levels := [0, 0, 0]
		for tower: DetourTower in m.towers.values():
			levels[tower.level - 1] += 1
		print("ECON_ROW ", JSON.stringify({"mode": mode, "policy": policy, "wave": wave,
			"opening": opening, "build": cost["build"], "upgrade": cost["upgrade"],
			"boost": card, "boost_cost": card_cost, "supply": supply, "early": early,
			"kills": m._kills - kills_before, "kill_gold": m.gold - after_start - fixed,
			"fixed": fixed, "closing": m.gold, "hp_before": hp_before, "hp": m.core_hp,
			"enemies": expected, "spawned": expected - m.spawn_queue.size(), "settled": settlements,
			"completed": settlements == expected and m.core_hp > 0,
			"peak_alive": peak_alive, "closest_progress": closest_progress,
			"leaked": m.leaked - leaked_before, "towers": m.towers.size(), "levels": levels}))
		if m.game_over:
			break
	var won: bool = m.game_over and m.core_hp > 0 and m.wave_index == m.wave_limit \
		and m.ui.result_title.text.replace(" ", "").contains("守住")
	print("ECON_FINAL ", JSON.stringify({"mode": mode, "policy": policy, "won": won,
		"wave": m.wave_index, "hp": m.core_hp, "gold": m.gold, "boosts": m.boosts_taken}))
	if not capture_path.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png(capture_path) != OK:
			push_error("Could not save economy result screenshot")
			won = false
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(0 if won else 1)

func _choose_for_policy(policy: String, wave: int) -> String:
	var preference: Array[String] = []
	match policy:
		"normal":
			if m.core_hp <= m.core_hp_max - 2:
				preference.append("field_repair")
			if wave in [8, 11, 12, 15, 16]:
				preference.append_array(["overclock", "shield"])
			preference.append_array(["reach", "cryo", "heavy_splash"])
		"economy":
			preference = ["war_bond"]
		"tower":
			preference = ["heavy_splash", "cryo", "reach", "overclock"]
		"late_bond":
			if wave >= 12:
				preference = ["war_bond"]
	for id in preference:
		if id in m.current_boost_choices() and m.gold >= int(BOOSTS.CARDS[id]["cost"]):
			m._choose_boost(id)
			return id
	m._skip_boost()
	return ""

func _run(tag: String) -> void:
	_tag = tag
	await _load()
	var start_gold: int = int(m.gold)
	# 注意：_execute_terrain() 返回 void，不能用返回值判断成败，只能查地形状态。
	if tag == "B" or tag == "C":
		m._execute_terrain("clear_rubble", C.R1_CELL)
		m._execute_terrain("clear_rubble", C.R2_CELL)
		if m.path_manager.grid.can_clear_rubble(C.R1_CELL) \
			or m.path_manager.grid.can_clear_rubble(C.R2_CELL):
			_log("ECON ERROR layout=%s 双拆未全部生效" % tag)
	if tag == "C":
		m._execute_terrain("build_wall", Vector2i(7, 7))
		if not m.path_manager.grid.is_wall(Vector2i(7, 7)):
			_log("ECON ERROR layout=%s 中线建墙失败" % tag)

	var mid_open: bool = m.path_manager.route_available("mid")
	if tag == "A" and mid_open:
		_log("ECON ERROR layout=A 中线应当关闭")
	if tag == "B" and not mid_open:
		_log("ECON ERROR layout=B 双拆后中线应当开放")
	if tag == "C" and mid_open:
		_log("ECON ERROR layout=C 建墙后中线应当关闭")

	var terrain_gold: int = int(m.gold)
	var branches: Array[String] = []
	for key in ["north", "mid", "south"]:
		if m.path_manager.route_available(key):
			branches.append("%s=%d" % [key, m.path_manager.get_route_cells(key).size() - 1])
	_log("ECON LAYOUT=%s active=%s len=%.0f routes=%s start_gold=%d after_terrain_gold=%d walls=%d" % [
		tag, m.path_manager.get_active_route(), m.path_manager.get_path_length(),
		", ".join(branches), start_gold, terrain_gold,
		int(m.path_manager.grid.wall_count())])

	var plan := _plan(tag)
	var done := {}
	for wave in range(1, C.WAVES.size() + 1):
		_spend(plan, done, wave)
		_pick_boost()
		var gold_before: int = int(m.gold)
		var hp_before: int = int(m.core_hp)
		var leak_before: int = int(m.leaked)
		m._on_wave_start_requested()
		var frames := 0
		while m.wave_active and not m.game_over and frames < 60000:
			await process_frame
			frames += 1
		var income: int = int(m.gold) - gold_before
		var leaked_now: int = int(m.leaked) - leak_before
		_log("ECON WAVE layout=%s wave=%d frames=%d gold=%d->%d income=%+d hp=%d->%d leaked=%d towers=%d" % [
			tag, wave, frames, gold_before, int(m.gold), income,
			hp_before, int(m.core_hp), leaked_now, m.towers.size()])
		if m.game_over:
			break

	var won: bool = m.game_over and int(m.core_hp) > 0
	_log("ECON FINAL layout=%s won=%s wave=%d hp=%d leaked=%d kills=%d gold=%d towers=%d" % [
		tag, str(won), int(m.wave_index), int(m.core_hp), int(m.leaked),
		int(m._kills), int(m.gold), m.towers.size()])

# V1.1：模拟真实玩家每波选一张可用强化（火力优先，买不起则跳过）。
# 旧版脚本从不选卡，导致地形改道多赚的钱无法转化为战力，A/B/C 比较失真。
func _pick_boost() -> void:
	if not m.is_boost_pending():
		return
	var ids: Array[String] = m.current_boost_choices()
	var preference := ["overclock", "reach", "cryo", "heavy_splash",
		"shield", "field_repair", "war_bond"]
	for id in preference:
		if not ids.has(id):
			continue
		var cost: int = int(BOOSTS.CARDS[id]["cost"])
		if int(m.gold) >= cost:
			m._choose_boost(id)
			return
	m._skip_boost()

func _spend(plan: Array, done: Dictionary, stage: int) -> Dictionary:
	var spent := {"build": 0, "upgrade": 0}
	for i in range(plan.size()):
		var action: Dictionary = plan[i]
		if int(action["stage"]) > stage or done.has(i):
			continue
		var slot: int = int(action["slot"])
		if action["kind"] == "upgrade":
			var tw = m.towers.get(slot)
			if tw == null:
				continue
			var cost: int = int(tw.upgrade_cost())
			if cost < 0:
				done[i] = true
				continue
			if int(m.gold) < cost:
				continue
			var before: int = m.gold
			m._on_upgrade_requested(slot)
			spent["upgrade"] += before - int(m.gold)
			_log("ECON ACTION layout=%s wave=%d UPGRADE slot=%d cost=%d gold_after=%d" % [
				_current_tag(), stage, slot, cost, int(m.gold)])
			done[i] = true
		else:
			if m.towers.has(slot):
				done[i] = true
				continue
			var kind: String = str(action["kind"])
			var price: int = int(C.TOWERS[kind]["cost"])
			if int(m.gold) < price:
				continue
			var before: int = m.gold
			m._on_build_choice(kind, slot)
			spent["build"] += before - int(m.gold)
			_log("ECON ACTION layout=%s wave=%d BUILD %s slot=%d cost=%d gold_after=%d" % [
				_current_tag(), stage, kind, slot, price, int(m.gold)])
			done[i] = true
	return spent

var _tag: String = ""
func _current_tag() -> String:
	return _tag
