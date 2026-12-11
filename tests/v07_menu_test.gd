extends SceneTree
# V0.7 主界面冒烟：加载菜单 → 模式切换 → 进入战斗 → 校验模式参数 → 结算返回入口。
# 用 Godot 无头直接跑，不修改游戏源码。

var _errors: Array[String] = []
var _pass := 0

func _initialize() -> void:
	await _run_all()
	var code := 1 if _errors.size() > 0 else 0
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(code)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _run_all() -> void:
	print("=== DETOUR V0.7 MAIN MENU SMOKE ===")
	var session := root.get_node_or_null("DetourSession")
	ok(session != null, "DetourSession autoload loaded")
	if session == null:
		_report()
		return

	var menu: Node = null
	var menu_pack := load("res://ui/main_menu.tscn") as PackedScene
	ok(menu_pack != null, "main_menu.tscn loads as PackedScene")
	if menu_pack == null:
		_report()
		return
	menu = menu_pack.instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame
	ok(menu.has_method("selected_mode"), "menu script attached")
	ok(menu.get("world") != null, "menu background world built")
	ok(menu.get("guardian") != null, "menu guardian visual present")
	ok(menu.get("ui") != null, "menu CanvasLayer present")

	menu.call("_on_pick", "drill")
	ok(String(menu.call("selected_mode")) == "drill", "mode 2 selects drill")
	ok(String(session.mode) == "drill", "menu writes session mode")

	menu.call("_on_pick", "siege")
	ok(String(session.mode) == "siege", "mode 3 selects siege")
	var cfg: Dictionary = session.config()
	ok(is_equal_approx(float(cfg.get("hp_scale", 0.0)), 1.25), "siege hp scale is 1.25")
	ok(int(cfg.get("start_gold", 0)) == 260, "siege start gold is 260")

	session.select_mode("standard")
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var main := current_scene
	ok(main != null, "main.tscn enters from menu")
	if main != null:
		ok(main.get("wave_limit") == 16, "standard wave limit stays 16")
		ok(main.get("gold") == 300, "standard gold stays 300")
		ok(main.get("core_hp") == 10, "standard core hp stays 10")
		ok(main.ui != null and main.ui.has_signal("menu_requested"), "result panel has return-to-menu signal")

	session.select_mode("siege")
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var siege := current_scene
	if siege != null:
		ok(siege.get("gold") == 260, "siege mode applies start gold")
		ok(siege.get("core_hp") == 8, "siege mode applies core hp")
		ok(float(siege.get("prep_timer")) >= 9.5 and float(siege.get("prep_timer")) <= 10.0, "siege mode applies prep time")
		siege.call("_spawn_enemy", "scout")
		await process_frame
		if siege.enemies.size() > 0:
			var e = siege.enemies[siege.enemies.size() - 1]
			ok(is_equal_approx(e.max_hp, 40.0 * 1.25), "siege enemy hp scaled")
			ok(e.reward == 12, "siege enemy reward scaled")
		else:
			ok(false, "siege enemy spawned")
		siege.call("_start_wave")
		siege.call("_spawn_enemy", "scout")
		ok(is_equal_approx(float(siege.enemies.back().max_hp), 43.2), "siege opens at 108% health")
		siege.wave_index = 7
		siege.call("_start_wave")
		ok(siege.spawn_queue.size() == 30 and siege.spawn_queue.back() == "boss"
			and is_equal_approx(float(siege._spawn_gap_scale), 0.70), "siege wave 8 adds escorts and compresses gaps")
		siege.call("_spawn_enemy", "scout")
		ok(is_equal_approx(float(siege.enemies.back().move_speed), 2.4 * 1.28)
			and siege.enemies.back().reward == 8, "siege wave 8 increases pace without inflating the budget")
		siege.wave_index = 11
		siege.call("_start_wave")
		ok(siege.spawn_queue.count("boss") == 2 and siege.spawn_queue.back() == "boss"
			and siege.spawn_queue.find("boss") < siege.spawn_queue.size() - 2,
			"siege mixes one boss into wave 12 and keeps one at the end")
		siege.wave_index = 12
		siege.call("_start_wave")
		siege.call("_spawn_enemy", "scout")
		ok(is_equal_approx(float(siege.enemies.back().move_speed), 2.4 * 1.42),
			"siege final stage uses its own pace")
	else:
		ok(false, "siege main scene loaded")

	session.select_mode("standard")
	var config = preload("res://scripts/detour_config.gd")
	ok(config.wave_clear_reward(5, 16) == 90 and is_equal_approx(config.wave_bounty_scale(5, 16), 1.0),
		"standard opening rewards remain unchanged")
	ok(config.wave_clear_reward(12, 16) == 20 and is_equal_approx(config.wave_bounty_scale(12, 16), 0.38),
		"standard wave 12 applies the final campaign budget")
	ok(config.wave_clear_reward(7, 8) == 110 and is_equal_approx(config.wave_bounty_scale(7, 8), 1.0)
		and config.wave_clear_reward(8, 8) == 0, "drill and final rewards retain their original behavior")
	_report()

func _report() -> void:
	print("--- SUMMARY ---")
	print("PASS: ", _pass)
	print("FAIL: ", _errors.size())
	for e in _errors:
		print("   - ", e)
	print("=== END ===")
