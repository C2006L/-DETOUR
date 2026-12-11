extends SceneTree
# V1.1 地形投资回报验收：路线赏金、导流奖金、拆墙返还、改道后倍率同步。
# 无头运行，不评估视觉；全程不改 DetourConfig 基础数值表。

const C = preload("res://scripts/detour_config.gd")

var _errors: Array[String] = []
var _pass := 0

func _initialize() -> void:
	await _run_all()
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(1 if _errors.size() > 0 else 0)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _report() -> void:
	print("V11 RESULT: %d PASS / %d FAIL" % [_pass, _errors.size()])
	for e in _errors:
		print("  FAILED: ", e)

func _run_all() -> void:
	print("=== DETOUR V1.1 TERRAIN BOUNTY AUDIT ===")
	# --- 配置层：风险越高回报越高 ---
	ok(float(C.ROUTE_BOUNTY["mid"]) > float(C.ROUTE_BOUNTY["south"]),
	   "mid route pays more than south")
	ok(float(C.ROUTE_BOUNTY["south"]) > float(C.ROUTE_BOUNTY["north"]),
	   "south route pays more than north")
	ok(float(C.WALL_BOUNTY_PER_WALL) > 0.0 and float(C.WALL_BOUNTY_CAP) > 0.0,
	   "wall bounty constants are positive")

	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m = current_scene
	ok(m != null, "battle scene loaded")
	if m == null:
		_report()
		return
	m.call("_skip_boost")

	# --- 路线倍率解析 ---
	ok(is_equal_approx(float(m.call("_bounty_for_route", "mid")),
	   float(C.ROUTE_BOUNTY["mid"])), "mid bounty resolves from config")
	ok(is_equal_approx(float(m.call("_bounty_for_route", "unknown")), 1.0),
	   "unknown route falls back to neutral bounty")

	# --- 墙体导流奖金：随墙数递增且有上限 ---
	ok(is_equal_approx(float(m.call("_wall_bounty_mult")), 1.0),
	   "no walls means no bounty bonus")
	m.set("gold", 1000)
	m.call("_execute_terrain", "build_wall", Vector2i(6, 4))
	ok(is_equal_approx(float(m.call("_wall_bounty_mult")),
	   1.0 + float(C.WALL_BOUNTY_PER_WALL)), "one wall adds bounty bonus",
	   "%.3f" % float(m.call("_wall_bounty_mult")))
	# 连续建墙直到上限（合法墙位取前四个；非法位不改变计数）
	var wall_cells := [Vector2i(15, 4), Vector2i(6, 10), Vector2i(15, 10)]
	for c in wall_cells:
		m.call("_execute_terrain", "build_wall", c)
	var built: int = int(m.path_manager.grid.wall_count())
	ok(built >= 2, "several tactical walls built", "%d" % built)
	ok(is_equal_approx(float(m.call("_wall_bounty_mult")),
	   minf(1.0 + float(built) * float(C.WALL_BOUNTY_PER_WALL),
	   1.0 + float(C.WALL_BOUNTY_CAP))),
	   "wall bounty matches wall count and caps", "%.3f walls=%d" % [
		   float(m.call("_wall_bounty_mult")), built])

	# --- 拆墙返还 ---
	var wall := Vector2i(6, 4)
	m._on_terrain_mode_requested("wall")
	m.capture_hover_cell = wall
	m._touch_pointer = m.world.main_camera.unproject_position(C.grid_to_world(wall.x, wall.y))
	m._update_terrain_preview()
	ok(m.ui._status_override.contains("拆除返还10金币"), "wall hover shows the 10-gold refund")
	ok(m.ui.terrain_confirm_enabled() and m.ui._terrain_detail.text.contains("拆除返还10金币"),
	   "wall confirmation panel shows the same refund")
	var gold_before: int = int(m.gold)
	m.ui.terrain_confirm_requested.emit()
	ok(not m.path_manager.grid.is_wall(wall) and int(m.gold) == gold_before + 10,
	   "removing own wall refunds gold", "%d -> %d" % [gold_before, int(m.gold)])
	m._cancel_terrain_mode()

	# --- 击杀赏金真实结算 ---
	m.set("gold", 0)
	var e = DetourEnemy.new()
	m.add_child(e)
	e.reward = 100
	e.bounty_mult = float(C.ROUTE_BOUNTY["mid"])
	var kill_wall_mult: float = float(m.call("_wall_bounty_mult"))
	m.call("_on_enemy_died", e)
	ok(int(m.gold) == int(round(100.0 * float(C.ROUTE_BOUNTY["mid"]) * kill_wall_mult)),
	   "mid kill pays route bounty with wall bonus", "%d" % int(m.gold))

	# 墙体奖金与路线倍率相乘
	m.set("gold", 0)
	var e2 = DetourEnemy.new()
	m.add_child(e2)
	e2.reward = 100
	e2.bounty_mult = 1.0
	var wall_mult: float = float(m.call("_wall_bounty_mult"))
	m.call("_on_enemy_died", e2)
	ok(int(m.gold) == int(round(100.0 * wall_mult)),
	   "wall bounty multiplies kill reward", "%d" % int(m.gold))

	# --- 改道后倍率随敌人更新 ---
	# 重开一局，开中线后给一个中线敌人，再封中线，倍率应回落到可用路线。
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.call("_skip_boost")
	m.set("gold", 1000)
	m.call("_execute_terrain", "clear_rubble", C.R1_CELL)
	m.call("_execute_terrain", "clear_rubble", C.R2_CELL)
	ok(m.path_manager.route_available("mid"), "mid route opens after double clear")
	var e3 = DetourEnemy.new()
	m.add_child(e3)
	e3.setup("scout", m.path_manager.route_world_points("mid"), m.path_manager, "mid")
	e3.bounty_mult = float(C.ROUTE_BOUNTY["mid"])
	m.enemies.append(e3)
	var mid_mult: float = float(C.ROUTE_BOUNTY["mid"])
	m.call("_execute_terrain", "build_wall", Vector2i(7, 7))
	ok(is_instance_valid(e3) and not is_equal_approx(e3.bounty_mult, mid_mult),
	   "reroute updates enemy bounty multiplier", "%.3f" % e3.bounty_mult)
	ok(is_equal_approx(e3.bounty_mult,
	   float(C.ROUTE_BOUNTY.get(e3.route_key, 1.0))),
	   "enemy bounty matches its new route", "%s %.3f" % [e3.route_key, e3.bounty_mult])

	_report()
