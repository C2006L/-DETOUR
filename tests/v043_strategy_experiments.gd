extends SceneTree
# ============================================================
# V0.4.3 战术平衡实验（独立脚本，不改正式游戏配置）
# 6 种策略 × A/B/C 三布局 = 18 组；全程调用正式场景的真实建造/升级/
# 地形改造/波次接口；不注入金币、不预置满塔、不改敌人或炮塔属性。
# 输出：tests/v043_experiment_results.csv
# 用法：Godot --headless --path <项目> --script res://tests/v043_strategy_experiments.gd
# ============================================================

const C = preload("res://scripts/detour_config.gd")

const LAYOUTS := ["A", "B", "C"]
const STRATEGIES := ["S1_BASE", "S2_MINIGUN", "S3_CANNON", "S4_TESLA", "S5_MIXED", "S6_OPTIMIZED"]
const STRATEGY_LABELS := {
	"S1_BASE": "S1 固定优先级基准",
	"S2_MINIGUN": "S2 机枪塔优先",
	"S3_CANNON": "S3 重炮塔优先",
	"S4_TESLA": "S4 电磁塔优先",
	"S5_MIXED": "S5 混合炮塔",
	"S6_OPTIMIZED": "S6 位置优化组合",
}

# 仅挂到实验场景上的采样节点：读取正式运行时状态，不修改任何游戏逻辑。
class ExposureTracker extends Node:
	var main = null
	var active := false
	var wave := 0
	var elapsed := 0.0
	var enemy_state := {}
	var connected := {}
	var outcomes := {}
	var tower_cd := {}
	var shots := {"minigun": 0, "cannon": 0, "tesla": 0}
	var fired_damage := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var fire_time := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var exposure := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var exposure_by_enemy := {}
	var multi_time := 0.0
	var slow_time := 0.0
	var observed_hp_loss := 0.0
	var prev_hp := {}
	var frames := 0

	func begin(w: int) -> void:
		wave = w
		active = true
		elapsed = 0.0
		enemy_state.clear()
		connected.clear()
		outcomes.clear()
		tower_cd.clear()
		shots = {"minigun": 0, "cannon": 0, "tesla": 0}
		fired_damage = {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
		fire_time = {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
		exposure = {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
		exposure_by_enemy.clear()
		multi_time = 0.0
		slow_time = 0.0
		observed_hp_loss = 0.0
		prev_hp.clear()
		frames = 0

	func end() -> Dictionary:
		active = false
		var kills := {"scout": 0, "mech": 0}
		var leaks := {"scout": 0, "mech": 0}
		var travel_scouts: Array[float] = []
		var travel_mechs: Array[float] = []
		var leaked_travel: Array[float] = []
		for id in outcomes:
			var o: Dictionary = outcomes[id]
			if o["reason"] == "killed":
				kills[o["type"]] = int(kills.get(o["type"], 0)) + 1
			else:
				leaks[o["type"]] = int(leaks.get(o["type"], 0)) + 1
				leaked_travel.append(float(o["time"]))
			if o["type"] == "scout":
				travel_scouts.append(float(o["time"]))
			else:
				travel_mechs.append(float(o["time"]))
		return {
			"wave": wave, "frames": frames,
			"kills": kills, "leaks": leaks,
			"shots": shots, "fired_damage": fired_damage, "fire_time": fire_time,
			"exposure": exposure, "exposure_by_enemy": exposure_by_enemy,
			"multi_time": multi_time, "slow_time": slow_time,
			"observed_hp_loss": observed_hp_loss,
			"travel_scout_avg": _avg(travel_scouts), "travel_mech_avg": _avg(travel_mechs),
			"leaked_travel_avg": _avg(leaked_travel),
		}

	static func _avg(a: Array[float]) -> float:
		if a.is_empty():
			return 0.0
		var s := 0.0
		for v in a:
			s += v
		return s / float(a.size())

	func _enemy_gone(_enemy, id: int, reason: String) -> void:
		if not enemy_state.has(id):
			return
		outcomes[id] = {
			"type": enemy_state[id]["type"],
			"reason": reason,
			"time": elapsed - float(enemy_state[id]["start"]),
		}

	func _process(delta: float) -> void:
		if not active or main == null or not main.wave_active:
			return
		elapsed += delta
		frames += 1

		# 冷却从低值跳回高值 => 本帧真实开火一次（正式逻辑在 _fire 后重置 cooldown）
		for slot in main.towers:
			var tw = main.towers[slot]
			if tw == null:
				continue
			var id: int = tw.get_instance_id()
			var cd := float(tw.cooldown)
			if tower_cd.has(id) and cd > float(tower_cd[id]) + 0.001:
				var t: String = String(tw.tower_type)
				shots[t] = int(shots.get(t, 0)) + 1
				var mult := float(DetourConfig.UPGRADE_DAMAGE_MULT[tw.level - 1])
				var rate := float(DetourConfig.UPGRADE_RATE_MULT[tw.level - 1])
				fired_damage[t] = float(fired_damage.get(t, 0.0)) + float(tw.damage) * mult
				fire_time[t] = float(fire_time.get(t, 0.0)) + float(tw.interval) / rate
			tower_cd[id] = cd

		var live := {}
		for e in main.enemies:
			if e == null or not is_instance_valid(e):
				continue
			var id: int = e.get_instance_id()
			live[id] = true
			if not enemy_state.has(id):
				enemy_state[id] = {"type": String(e.enemy_type), "start": elapsed}
				if not connected.has(id):
					connected[id] = true
					e.died.connect(_enemy_gone.bind(id, "killed"))
					e.reached_core.connect(_enemy_gone.bind(id, "leaked"))
			var et: String = String(e.enemy_type)
			if not exposure_by_enemy.has(et):
				exposure_by_enemy[et] = {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
			var cover := 0
			for slot in main.towers:
				var tw = main.towers[slot]
				if tw == null:
					continue
				var dx: float = e.global_position.x - tw.global_position.x
				var dz: float = e.global_position.z - tw.global_position.z
				if dx * dx + dz * dz <= float(tw.range) * float(tw.range):
					var t: String = String(tw.tower_type)
					exposure[t] = float(exposure.get(t, 0.0)) + delta
					exposure_by_enemy[et][t] = float(exposure_by_enemy[et].get(t, 0.0)) + delta
					cover += 1
			if cover >= 2:
				multi_time += delta
			if float(e.slow_timer) > 0.0:
				slow_time += delta
			var hp := float(e.hp)
			if prev_hp.has(id) and hp < float(prev_hp[id]):
				observed_hp_loss += float(prev_hp[id]) - hp
			prev_hp[id] = hp
		for id in prev_hp.keys():
			if not live.has(id):
				prev_hp.erase(id)

var m = null
var tracker: ExposureTracker = null
var rows: Array = []
var log_lines: Array[String] = []

func _initialize() -> void:
	Engine.time_scale = 8.0
	var header := [
		"run_id", "layout", "strategy", "strategy_label", "search_method", "search_scope",
		"seed", "termination", "path_length", "start_gold", "terrain_gold", "final_gold",
		"result", "final_hp", "total_leaks", "kills_scout", "kills_mech",
		"gold_after_w1", "gold_after_w2", "gold_after_w3",
		"leaks_w1", "leaks_w2", "leaks_w3",
		"towers_after_w1", "towers_after_w2", "towers_after_w3",
		"tower_levels_final", "shots_minigun", "shots_cannon", "shots_tesla",
		"fired_damage_minigun", "fired_damage_cannon", "fired_damage_tesla",
		"fire_time_minigun_s", "fire_time_cannon_s", "fire_time_tesla_s",
		"exposure_minigun_s", "exposure_cannon_s", "exposure_tesla_s",
		"exposure_multi_s", "exposure_slow_s",
		"exposure_by_enemy", "travel_scout_avg_s", "travel_mech_avg_s", "leaked_travel_avg_s",
		"observed_hp_loss", "kills_by_wave", "leaks_by_wave", "build_order",
		"total_frames",
	]
	var out := "res://tests/v043_experiment_results.csv"
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		print("EXPERIMENT ERROR cannot open ", out)
		quit(1)
		return
	f.store_line(",".join(header))
	f.close()

	var run_id := 0
	for layout in LAYOUTS:
		for strategy in STRATEGIES:
			run_id += 1
			var row: Dictionary = await _run(layout, strategy, "V043-%02d" % run_id)
			_append_csv(out, row)
			print("EXPERIMENT ", row["run_id"], " ", row["layout"], " ", row["strategy"],
				" result=", row["result"], " hp=", row["final_hp"],
				" leaks=", row["total_leaks"], " len=", row["path_length"],
				" gold=", row["final_gold"])
	Engine.time_scale = 1.0
	var lf := FileAccess.open("res://tests/v043_experiment_log.txt", FileAccess.WRITE)
	if lf != null:
		for line in log_lines:
			lf.store_line(line)
		lf.close()
	print("EXPERIMENT DONE runs=", rows.size())
	quit(0)

func _append_csv(path: String, row: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		return
	f.seek_end()
	var vals: Array[String] = []
	for key in ["run_id", "layout", "strategy", "strategy_label", "search_method", "search_scope",
		"seed", "termination", "path_length", "start_gold", "terrain_gold", "final_gold",
		"result", "final_hp", "total_leaks", "kills_scout", "kills_mech",
		"gold_after_w1", "gold_after_w2", "gold_after_w3",
		"leaks_w1", "leaks_w2", "leaks_w3",
		"towers_after_w1", "towers_after_w2", "towers_after_w3",
		"tower_levels_final", "shots_minigun", "shots_cannon", "shots_tesla",
		"fired_damage_minigun", "fired_damage_cannon", "fired_damage_tesla",
		"fire_time_minigun_s", "fire_time_cannon_s", "fire_time_tesla_s",
		"exposure_minigun_s", "exposure_cannon_s", "exposure_tesla_s",
		"exposure_multi_s", "exposure_slow_s",
		"exposure_by_enemy", "travel_scout_avg_s", "travel_mech_avg_s", "leaked_travel_avg_s",
		"observed_hp_loss", "kills_by_wave", "leaks_by_wave", "build_order", "total_frames"]:
		vals.append(_csv_cell(str(row.get(key, ""))))
	f.store_line(",".join(vals))
	f.close()

static func _csv_cell(s: String) -> String:
	if s.contains(",") or s.contains("\"") or s.contains("\n"):
		return "\"" + s.replace("\"", "\"\"") + "\""
	return s

static func _j(v) -> String:
	return JSON.stringify(v)

func _log(s: String) -> void:
	log_lines.append(s)
	print(s)

func _run(layout: String, strategy: String, run_id: String) -> Dictionary:
	# 正式游戏在 _end_game 会把 time_scale 复位为 1；每组实验重新设定加速倍率
	Engine.time_scale = 8.0
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	var start_gold := int(m.gold)
	if layout == "B" or layout == "C":
		m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[0])
		m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[1])
	if layout == "C":
		m._execute_terrain("build_wall", Vector2i(5, 7))
	var terrain_gold := int(m.gold)
	var path_len: float = m.path_manager.get_path_length()

	tracker = ExposureTracker.new()
	tracker.name = "V043ExposureTracker"
	tracker.main = m
	m.add_child(tracker)

	var ranks := _rank_slots(m)
	var plan := _make_plan(strategy, layout, ranks)
	var actions: Array[String] = []
	var done := {}
	var wave_summaries: Array = []
	var gold_after := {}
	var towers_after := {}
	var leaks_by_wave: Array[int] = []
	var kills_by_wave: Array[Dictionary] = []

	for wave in range(1, C.WAVES.size() + 1):
		_spend(plan, done, wave, actions, wave)
		tracker.begin(wave)
		var gold_before := int(m.gold)
		var hp_before := int(m.core_hp)
		var leak_before := int(m.leaked)
		m._on_wave_start_requested()
		var frames := 0
		while m.wave_active and not m.game_over and frames < 30000:
			await process_frame
			frames += 1
		var s := tracker.end()
		s["gold_before"] = gold_before
		s["gold_after"] = int(m.gold)
		s["hp_before"] = hp_before
		s["hp_after"] = int(m.core_hp)
		s["leaks_delta"] = int(m.leaked) - leak_before
		wave_summaries.append(s)
		gold_after[wave] = int(m.gold)
		towers_after[wave] = int(m.towers.size())
		leaks_by_wave.append(int(s["leaks_delta"]))
		var wkills: Dictionary = s["kills"]
		kills_by_wave.append(wkills)
		_log("EXPERIMENT_WAVE id=%s layout=%s strategy=%s wave=%d frames=%d gold=%d->%d hp=%d->%d leaks=%d kills=%s shots=%s exposure=%s" % [
			run_id, layout, strategy, wave, frames, gold_before, int(m.gold),
			hp_before, int(m.core_hp), int(s["leaks_delta"]), _j(wkills),
			_j(s["shots"]), _j(s["exposure"])])
		if m.game_over:
			break

	var won: bool = m.game_over and int(m.core_hp) > 0
	var total_kills_scout := 0
	var total_kills_mech := 0
	var total_leaks := 0
	var shots := {"minigun": 0, "cannon": 0, "tesla": 0}
	var fired := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var fire_time := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var exposure := {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
	var exposure_be := {}
	var multi := 0.0
	var slow := 0.0
	var observed := 0.0
	var travel_s: Array[float] = []
	var travel_m: Array[float] = []
	var leaked_travel: Array[float] = []
	var total_frames := 0
	for s in wave_summaries:
		total_kills_scout += int(s["kills"].get("scout", 0))
		total_kills_mech += int(s["kills"].get("mech", 0))
		total_leaks += int(s["leaks_delta"])
		total_frames += int(s["frames"])
		for t in ["minigun", "cannon", "tesla"]:
			shots[t] = int(shots[t]) + int(s["shots"][t])
			fired[t] = float(fired[t]) + float(s["fired_damage"][t])
			fire_time[t] = float(fire_time[t]) + float(s["fire_time"][t])
			exposure[t] = float(exposure[t]) + float(s["exposure"][t])
		for et in s["exposure_by_enemy"]:
			if not exposure_be.has(et):
				exposure_be[et] = {"minigun": 0.0, "cannon": 0.0, "tesla": 0.0}
			for t in ["minigun", "cannon", "tesla"]:
				exposure_be[et][t] = float(exposure_be[et][t]) + float(s["exposure_by_enemy"][et][t])
		multi += float(s["multi_time"])
		slow += float(s["slow_time"])
		observed += float(s["observed_hp_loss"])
		if float(s["travel_scout_avg"]) > 0.0:
			travel_s.append(float(s["travel_scout_avg"]))
		if float(s["travel_mech_avg"]) > 0.0:
			travel_m.append(float(s["travel_mech_avg"]))
		if float(s["leaked_travel_avg"]) > 0.0:
			leaked_travel.append(float(s["leaked_travel_avg"]))

	var levels := {}
	for slot in m.towers:
		var tw = m.towers[slot]
		if tw == null:
			continue
		levels[tw.tower_type] = levels.get(tw.tower_type, {})
		var lvkey := str(tw.level)
		levels[tw.tower_type][lvkey] = int(levels[tw.tower_type].get(lvkey, 0)) + 1

	var search_method := "固定优先级脚本；无随机搜索"
	var search_scope := "无搜索：按预设动作表，在金额允许时执行"
	var seed := "N/A(确定性)"
	if strategy == "S6_OPTIMIZED":
		search_method = "静态路径覆盖贪心：按真实射程统计每个平台覆盖的路径格，按分数降序选位/升级"
		search_scope = "10 个真实平台 × 3 种炮塔 × 1~3 级；仅在波次间决策"
		seed = "N/A(确定性，无随机)"
	var termination := "三波结束或核心归零；动作表执行完或金币不足即停"

	var row := {
		"run_id": run_id, "layout": layout, "strategy": strategy,
		"strategy_label": STRATEGY_LABELS[strategy],
		"search_method": search_method, "search_scope": search_scope,
		"seed": seed, "termination": termination,
		"path_length": int(path_len), "start_gold": start_gold, "terrain_gold": terrain_gold,
		"final_gold": int(m.gold), "result": "WIN" if won else "LOSE",
		"final_hp": int(m.core_hp), "total_leaks": int(m.leaked),
		"kills_scout": total_kills_scout, "kills_mech": total_kills_mech,
		"gold_after_w1": gold_after.get(1, 0), "gold_after_w2": gold_after.get(2, 0),
		"gold_after_w3": gold_after.get(3, 0),
		"leaks_w1": leaks_by_wave[0] if leaks_by_wave.size() > 0 else 0,
		"leaks_w2": leaks_by_wave[1] if leaks_by_wave.size() > 1 else 0,
		"leaks_w3": leaks_by_wave[2] if leaks_by_wave.size() > 2 else 0,
		"towers_after_w1": towers_after.get(1, 0), "towers_after_w2": towers_after.get(2, 0),
		"towers_after_w3": towers_after.get(3, 0),
		"tower_levels_final": _j(levels),
		"shots_minigun": shots["minigun"], "shots_cannon": shots["cannon"],
		"shots_tesla": shots["tesla"],
		"fired_damage_minigun": fired["minigun"], "fired_damage_cannon": fired["cannon"],
		"fired_damage_tesla": fired["tesla"],
		"fire_time_minigun_s": fire_time["minigun"], "fire_time_cannon_s": fire_time["cannon"],
		"fire_time_tesla_s": fire_time["tesla"],
		"exposure_minigun_s": exposure["minigun"], "exposure_cannon_s": exposure["cannon"],
		"exposure_tesla_s": exposure["tesla"],
		"exposure_multi_s": multi, "exposure_slow_s": slow,
		"exposure_by_enemy": _j(exposure_be),
		"travel_scout_avg_s": _safe_avg(travel_s), "travel_mech_avg_s": _safe_avg(travel_m),
		"leaked_travel_avg_s": _safe_avg(leaked_travel),
		"observed_hp_loss": observed,
		"kills_by_wave": _j(kills_by_wave), "leaks_by_wave": _j(leaks_by_wave),
		"build_order": _j(actions), "total_frames": total_frames,
	}
	rows.append(row)
	_log("EXPERIMENT_FINAL id=%s layout=%s strategy=%s result=%s hp=%d kills_scout=%d kills_mech=%d leaks=%d gold=%d towers=%d shots=%s" % [
		run_id, layout, strategy, row["result"], int(row["final_hp"]), total_kills_scout,
		total_kills_mech, total_leaks, int(m.gold), int(m.towers.size()), _j(shots)])
	return row

static func _safe_avg(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += v
	return s / float(a.size())

static func _cell_str(cell: Vector2i) -> String:
	return "(%d,%d)" % [cell.x, cell.y]

static func _slot_cell(slot: int) -> String:
	return _cell_str(C.BUILD_CELLS[slot])

# 依据布局实际路线与真实射程，为每个平台计算静态路径覆盖分（玩家开局可见信息）
func _rank_slots(m) -> Dictionary:
	var path_cells: Array = m.path_manager.get_current_cells()
	var out := {}
	for type in C.TOWERS:
		var radius := float(C.TOWERS[type]["range"])
		var scored := []
		for slot in range(C.BUILD_CELLS.size()):
			var bc: Vector2i = C.BUILD_CELLS[slot]
			var p := C.grid_to_world(bc.x, bc.y, 0.0)
			var score := 0.0
			for c in path_cells:
				var w := C.grid_to_world(c.x, c.y, 0.0)
				var d := Vector2(p.x - w.x, p.z - w.z).length()
				if d <= radius:
					score += 1.0 / (1.0 + d * 0.35)
			scored.append({"slot": slot, "score": score})
		scored.sort_custom(func(a, b):
			if absf(float(a["score"]) - float(b["score"])) > 0.001:
				return float(a["score"]) > float(b["score"])
			return int(a["slot"]) < int(b["slot"]))
		var arr: Array[int] = []
		for item in scored:
			arr.append(int(item["slot"]))
		out[type] = arr
	return out

func _alloc(rank: Dictionary, order: Array[String], used: Dictionary) -> Dictionary:
	var out := {}
	for type in order:
		for slot in rank[type]:
			if not used.has(int(slot)):
				out[type] = int(slot)
				used[int(slot)] = true
				break
	return out

func _mk(stage: int, kind: String, slot: int) -> Dictionary:
	return {"stage": stage, "kind": kind, "slot": slot}

func _baseline_plan(layout: String) -> Array:
	var plan := [
		_mk(1, "minigun", 3), _mk(1, "minigun", 8),
		_mk(2, "cannon", 6), _mk(2, "minigun", 0), _mk(2, "upgrade", 3),
		_mk(3, "upgrade", 8), _mk(3, "upgrade", 6), _mk(3, "minigun", 7),
		_mk(3, "upgrade", 0),
	]
	if layout == "B":
		plan[1]["slot"] = 9
		plan[3]["slot"] = 1
	if layout == "C":
		plan[1]["slot"] = 7
		plan[3]["slot"] = 5
	return plan

func _make_plan(strategy: String, layout: String, ranks: Dictionary) -> Array:
	if strategy == "S1_BASE":
		return _baseline_plan(layout)
	var used := {}
	var plan: Array = []
	match strategy:
		"S2_MINIGUN":
			var a := _alloc(ranks, ["minigun", "cannon"], used)
			var mg := []
			for slot in ranks["minigun"]:
				if int(slot) != int(a["minigun"]):
					mg.append(int(slot))
			plan = [
				_mk(1, "minigun", a["minigun"]), _mk(1, "minigun", mg[0]),
				_mk(1, "minigun", mg[1]),
				_mk(2, "upgrade", a["minigun"]), _mk(2, "upgrade", mg[0]),
				_mk(2, "minigun", mg[2]),
				_mk(3, "upgrade", mg[1]), _mk(3, "upgrade", a["minigun"]),
				_mk(3, "minigun", mg[3]),
			]
		"S3_CANNON":
			var a := _alloc(ranks, ["cannon", "minigun"], used)
			var cn := []
			for slot in ranks["cannon"]:
				if int(slot) != int(a["cannon"]):
					cn.append(int(slot))
			plan = [
				_mk(1, "cannon", a["cannon"]), _mk(1, "cannon", cn[0]),
				_mk(2, "upgrade", a["cannon"]), _mk(2, "minigun", a["minigun"]),
				_mk(3, "upgrade", cn[0]), _mk(3, "cannon", cn[1]),
				_mk(3, "upgrade", a["cannon"]),
			]
		"S4_TESLA":
			var a := _alloc(ranks, ["tesla", "minigun"], used)
			var ts := []
			for slot in ranks["tesla"]:
				if int(slot) != int(a["tesla"]):
					ts.append(int(slot))
			plan = [
				_mk(1, "tesla", a["tesla"]), _mk(1, "tesla", ts[0]),
				_mk(2, "minigun", a["minigun"]), _mk(2, "upgrade", a["tesla"]),
				_mk(2, "tesla", ts[1]),
				_mk(3, "minigun", ts[2]), _mk(3, "upgrade", a["minigun"]),
				_mk(3, "upgrade", ts[0]),
			]
		"S5_MIXED":
			var a := _alloc(ranks, ["cannon", "minigun", "tesla"], used)
			var mg := []
			for slot in ranks["minigun"]:
				if not used.has(int(slot)):
					mg.append(int(slot))
			plan = [
				_mk(1, "cannon", a["cannon"]), _mk(1, "minigun", a["minigun"]),
				_mk(2, "tesla", a["tesla"]), _mk(2, "minigun", mg[0]),
				_mk(2, "upgrade", a["minigun"]),
				_mk(3, "upgrade", a["cannon"]), _mk(3, "cannon", mg[1]),
				_mk(3, "upgrade", a["tesla"]),
			]
		"S6_OPTIMIZED":
			# 贪心：按路径覆盖得分优先购买能覆盖最多路径格的组合，升级优先给高分炮塔
			var a := _alloc(ranks, ["cannon", "minigun", "tesla"], used)
			var extra := []
			for slot in ranks["cannon"]:
				if not used.has(int(slot)):
					extra.append(int(slot))
			plan = [
				_mk(1, "cannon", a["cannon"]), _mk(1, "minigun", a["minigun"]),
				_mk(2, "tesla", a["tesla"]), _mk(2, "upgrade", a["cannon"]),
				_mk(2, "minigun", extra[0]),
				_mk(3, "upgrade", a["minigun"]), _mk(3, "cannon", extra[1]),
				_mk(3, "upgrade", a["tesla"]),
			]
	return plan

func _spend(plan: Array, done: Dictionary, stage: int, actions: Array[String], wave: int) -> void:
	for a in plan:
		if int(a["stage"]) > stage:
			continue
		var key := "%d_%s_%d" % [int(a["stage"]), str(a["kind"]), int(a["slot"])]
		if done.has(key):
			continue
		var slot := int(a["slot"])
		if str(a["kind"]) == "upgrade":
			var tw = m.towers.get(slot)
			if tw == null:
				continue
			var cost := int(tw.upgrade_cost())
			if cost < 0 or int(m.gold) < cost:
				continue
			m._on_upgrade_requested(slot)
			actions.append("W%d U %s Lv%d -%d gold=%d" % [
				wave, _slot_cell(slot), int(tw.level), cost, int(m.gold)])
			done[key] = true
		else:
			if m.towers.has(slot):
				done[key] = true
				continue
			var kind := str(a["kind"])
			var price := int(C.TOWERS[kind]["cost"])
			if int(m.gold) < price:
				continue
			m._on_build_choice(kind, slot)
			actions.append("W%d B %s %s -%d gold=%d" % [
				wave, kind, _slot_cell(slot), price, int(m.gold)])
			done[key] = true
