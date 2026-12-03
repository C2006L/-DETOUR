extends SceneTree
# ============================================================
# V0.4.2 正常经济三布局试玩
# 规则：不注入金币、不预置满塔；只用初始 300 金、击杀奖励、波次奖励与
# 地形改造的正常收支。每波准备阶段按固定优先级尝试建造/升级。
# 用法：Godot --headless --path <项目> --script res://tests/economy_playtest.gd
# ============================================================

const C = preload("res://scripts/detour_config.gd")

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
	# C 布局在横廊建墙后路线从上方绕行，优先补上方平台
	if tag == "C":
		common[1]["slot"] = 7
		common[3]["slot"] = 5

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
	if tag == "B" or tag == "C":
		m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[0])
		m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[1])
	if tag == "C":
		m._execute_terrain("build_wall", Vector2i(5, 7))
	var terrain_gold: int = int(m.gold)
	_log("ECON LAYOUT=%s len=%.0f start_gold=%d after_terrain_gold=%d walls=%d" % [
		tag, m.path_manager.get_path_length(), start_gold, terrain_gold,
		int(m.path_manager.grid.wall_count())])

	var plan := _plan(tag)
	var done := {}
	for wave in range(1, C.WAVES.size() + 1):
		_spend(plan, done, wave)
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
