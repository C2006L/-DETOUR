extends SceneTree
# ============================================================
# V0.4.4 审计专用：B 布局正常经济多策略实验
# 约束：不注入金币 / 不预置满塔 / 不改敌人·炮塔·经济数值
# 只调用正式场景的公开接口；输出到全新文件，不覆盖任何既有报告。
# 用法：Godot --headless --path <项目> --script res://tests/v044_b_balance_audit.gd
# ============================================================

const C = preload("res://scripts/detour_config.gd")

var m = null
var lines: Array[String] = []

# 每套策略：open = 前 3 波开局动作；fill = 第 4 波起补齐组合；wall = 是否在 (5,7) 建墙
const PLANS := {
	"B0_REPRO": {
		"wall": false, "fill": "mixed",
		"open": {
			1: [["build", "minigun", 3], ["build", "minigun", 9]],
			2: [["build", "cannon", 6]],
			3: [["upgrade", 3], ["upgrade", 9]],
		},
	},
	"B1_CANNON_OPEN": {
		"wall": false, "fill": "cannon",
		"open": {
			1: [["build", "cannon", 8], ["build", "cannon", 7]],
			2: [["build", "cannon", 3], ["upgrade", 8]],
			3: [["upgrade", 7], ["upgrade", 3]],
		},
	},
	"B2_MINIGUN_OPEN": {
		"wall": false, "fill": "minigun",
		"open": {
			1: [["build", "minigun", 8], ["build", "minigun", 7], ["build", "minigun", 3]],
			2: [["upgrade", 8], ["upgrade", 7]],
			3: [["upgrade", 3], ["build", "minigun", 0]],
		},
	},
	"B3_TESLA_OPEN": {
		"wall": false, "fill": "mixed",
		"open": {
			1: [["build", "tesla", 8], ["build", "minigun", 7]],
			2: [["build", "tesla", 3], ["upgrade", 7]],
			3: [["upgrade", 8], ["build", "minigun", 0]],
		},
	},
	"B4_MIX_OPEN": {
		"wall": false, "fill": "mixed",
		"open": {
			1: [["build", "cannon", 8], ["build", "minigun", 7]],
			2: [["build", "minigun", 3], ["upgrade", 8]],
			3: [["upgrade", 7], ["upgrade", 3]],
		},
	},
	"B5_WALL_REROUTE": {
		"wall": true, "fill": "cannon",
		"open": {
			1: [["build", "cannon", 8], ["build", "cannon", 7]],
			2: [["build", "cannon", 3], ["upgrade", 8]],
			3: [["upgrade", 7], ["upgrade", 3]],
		},
	},
}

func _initialize() -> void:
	Engine.time_scale = 8.0
	var keys := ["B0_REPRO", "B1_CANNON_OPEN", "B2_MINIGUN_OPEN", "B3_TESLA_OPEN", "B4_MIX_OPEN", "B5_WALL_REROUTE"]
	for k in keys:
		await _run(k, PLANS[k])
	Engine.time_scale = 1.0
	var f := FileAccess.open("res://tests/v044_b_balance_audit.txt", FileAccess.WRITE)
	if f != null:
		for line in lines:
			f.store_line(line)
		f.close()
	for line in lines:
		print(line)
	quit(0)

func _log(t: String) -> void:
	lines.append(t)
	print(t)

func _load() -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	await process_frame
	m = current_scene

func _run(key: String, plan: Dictionary) -> void:
	Engine.time_scale = 8.0
	await _load()
	if m == null:
		_log("AUDIT ERROR load failed %s" % key)
		return
	# B 布局：拆 R1+R2 双废墟（正常收支）
	m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[0])
	m._execute_terrain("clear_rubble", C.RUBBLE_CELLS[1])
	if bool(plan["wall"]):
		m._execute_terrain("build_wall", Vector2i(5, 7))
	var path_len: int = int(m.path_manager.get_path_length())
	var terrain_gold: int = int(m.gold)
	_log("AUDIT RUN=%s len=%d after_terrain_gold=%d walls=%d" % [
		key, path_len, terrain_gold, int(m.path_manager.grid.wall_count())])

	var open_plan: Dictionary = plan["open"]
	var fill_type: String = String(plan["fill"])
	var done := {}
	for wave in range(1, C.WAVES.size() + 1):
		# 开局动作（前 3 波按计划）
		if open_plan.has(wave):
			for a in open_plan[wave]:
				_act(a, key, wave)
		# 第 4 波起统一补齐：优先铺满平台，再循环升级
		if wave >= 4:
			_auto_fill(fill_type, key, wave)
		var gold_before: int = int(m.gold)
		var hp_before: int = int(m.core_hp)
		var kills_before: int = int(m._kills)
		var leak_before: int = int(m.leaked)
		m._on_wave_start_requested()
		var frames := 0
		while m.wave_active and not m.game_over and frames < 60000:
			await process_frame
			frames += 1
		_log("AUDIT WAVE run=%s w=%d gold=%d->%d(+%d) hp=%d->%d kills+=%d leak+=%d towers=%d frames=%d" % [
			key, wave, gold_before, int(m.gold), int(m.gold) - gold_before,
			hp_before, int(m.core_hp), int(m._kills) - kills_before,
			int(m.leaked) - leak_before, m.towers.size(), frames])
		if m.game_over:
			break
	var won: bool = m.game_over and int(m.core_hp) > 0
	_log("AUDIT FINAL run=%s result=%s wave=%d hp=%d kills=%d leaked=%d gold=%d towers=%d" % [
		key, "WIN" if won else "LOSE", int(m.wave_index), int(m.core_hp),
		int(m._kills), int(m.leaked), int(m.gold), m.towers.size()])

func _act(a: Array, key: String, wave: int) -> void:
	var kind: String = String(a[0])
	if kind == "build":
		var t: String = String(a[1])
		var slot: int = int(a[2])
		if m.towers.has(slot):
			return
		var cost: int = int(C.TOWERS[t]["cost"])
		if int(m.gold) < cost:
			return
		m._on_build_choice(t, slot)
		_log("AUDIT ACT run=%s w=%d BUILD %s slot=%d cost=%d gold=%d" % [key, wave, t, slot, cost, int(m.gold)])
	elif kind == "upgrade":
		var slot2: int = int(a[1])
		var tw = m.towers.get(slot2)
		if tw == null:
			return
		var cost2: int = int(tw.upgrade_cost())
		if cost2 < 0 or int(m.gold) < cost2:
			return
		m._on_upgrade_requested(slot2)
		_log("AUDIT ACT run=%s w=%d UPGRADE slot=%d cost=%d gold=%d" % [key, wave, slot2, cost2, int(m.gold)])

func _auto_fill(fill_type: String, key: String, wave: int) -> void:
	# 先铺满剩余平台（按靠近 B 主路的优先级）
	var order := [8, 7, 3, 0, 9, 6, 1, 2, 4, 5]
	for slot in order:
		if m.towers.has(slot):
			continue
		var t := "minigun"
		if fill_type == "cannon":
			t = "cannon"
		elif fill_type == "mixed":
			t = "cannon" if (slot == 8 or slot == 3) else ("tesla" if slot == 0 else "minigun")
		var cost: int = int(C.TOWERS[t]["cost"])
		if int(m.gold) >= cost:
			m._on_build_choice(t, slot)
			_log("AUDIT ACT run=%s w=%d FILL %s slot=%d cost=%d gold=%d" % [key, wave, t, slot, cost, int(m.gold)])
	# 有富余则循环升级到满级
	for slot in order:
		var tw = m.towers.get(slot)
		if tw == null:
			continue
		var c: int = int(tw.upgrade_cost())
		if c >= 0 and int(m.gold) >= c + 60:
			m._on_upgrade_requested(slot)
			_log("AUDIT ACT run=%s w=%d UP slot=%d cost=%d gold=%d" % [key, wave, slot, c, int(m.gold)])
