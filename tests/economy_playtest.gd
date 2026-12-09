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
	var preference := ["overclock", "rapid", "reach", "cryo", "heavy_splash",
		"bounty", "shield", "field_repair", "extended_prep", "war_bond"]
	for id in preference:
		if not ids.has(id):
			continue
		var cost: int = int(BOOSTS.CARDS[id]["cost"])
		if int(m.gold) >= cost:
			m._choose_boost(id)
			return
	m._skip_boost()

func _spend(plan: Array, done: Dictionary, stage: int) -> void:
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
			m._on_upgrade_requested(slot)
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
			m._on_build_choice(kind, slot)
			_log("ECON ACTION layout=%s wave=%d BUILD %s slot=%d cost=%d gold_after=%d" % [
				_current_tag(), stage, kind, slot, price, int(m.gold)])
			done[i] = true

var _tag: String = ""
func _current_tag() -> String:
	return _tag
