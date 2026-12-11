extends SceneTree

const C = preload("res://scripts/detour_config.gd")

var _passes := 0
var _failures := 0
var _capture_dir := ""

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			_capture_dir = arg.trim_prefix("--capture-dir=")
	if not _capture_dir.is_empty():
		_check(DisplayServer.get_name() != "headless", "capture uses a real window")
		_check(DirAccess.make_dir_recursive_absolute(_capture_dir) == OK, "capture directory ready")
	var prep_times := {"standard": 12.0, "siege": 10.0, "drill": 8.0}
	for mode: String in prep_times:
		await _check_preparation(mode, prep_times[mode])
	await _check_splash()
	await _check_health_bars()
	await _check_detour()
	await _check_stranded_enemy()
	await _check_core_hud()
	paused = false
	unload_current_scene()
	await process_frame
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	print("FINALIZATION PHASE 1: %d PASS / %d FAIL" % [_passes, _failures])
	quit(1 if _failures else 0)

func _check(condition: bool, label: String) -> void:
	if condition:
		_passes += 1
		print("PASS  ", label)
	else:
		_failures += 1
		print("FAIL  ", label)

func _load_battle(mode: String = "standard") -> DetourMain:
	paused = false
	root.get_node("DetourSession").select_mode(mode)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	return current_scene as DetourMain

func _capture(name: String) -> void:
	if _capture_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image.save_png(_capture_dir.path_join(name + ".png")) == OK, "saved " + name)

func _check_preparation(mode: String, seconds: float) -> void:
	var battle := await _load_battle(mode)
	_check(is_equal_approx(battle.prep_timer, seconds), mode + " starts with its own preparation time")
	await process_frame
	_check(is_equal_approx(battle.prep_timer, seconds), mode + " choice still pauses preparation")
	battle._skip_boost()
	battle.prep_timer = 0.05
	for frame in range(8):
		await process_frame
	_check(battle.wave_active and battle.wave_index == 1, mode + " automatically starts after the countdown")
	battle.spawn_queue.clear()
	await process_frame
	await process_frame
	_check(is_equal_approx(battle.prep_timer, seconds) and battle.is_boost_pending(),
		mode + " uses its own time again after wave 1")
	if not _capture_dir.is_empty():
		battle.ui._toast_until_ms = 0
		battle._refresh_hud()
		_check(battle.ui.lbl_status.text.ends_with("%ds" % int(seconds)), mode + " HUD shows its post-wave preparation time")
		await _capture("prep_" + mode)
	# Wave 2 still offers the existing +3 second card. Exercise its normal purchase path.
	battle._choose_boost("extended_prep")
	_check(is_equal_approx(float(battle.boost_mods.get("prep_bonus", 0.0)), 3.0),
		mode + " existing preparation card still applies")
	battle._on_wave_start_requested()
	_check(battle.wave_active and battle.wave_index == 2 and battle.early_bonus_total == 24,
		mode + " retains early start and its reward")
	battle.spawn_queue.clear()
	await process_frame
	await process_frame
	_check(is_equal_approx(battle.prep_timer, seconds + 3.0), mode + " wave 3 adds the card to its own base")

func _check_splash() -> void:
	var battle := await _load_battle()
	var direct := _spawn_at(battle, "scout", Vector2i(9, 4))
	var center := direct.global_position + Vector3.UP * 0.42
	var elevated := _spawn_at(battle, "scout", Vector2i(9, 4))
	elevated.global_position = center + Vector3(0.0, 6.0, 1.399)
	var outside := _spawn_at(battle, "scout", Vector2i(9, 4))
	outside.global_position = center + Vector3(1.401, 0.0, 0.0)
	var shell := DetourProjectile.new()
	battle.add_child(shell)
	shell.setup(direct, 13.0, 28.0, 1.4, battle, true)
	shell.impact(center)
	_check(is_equal_approx(direct.hp, 12.0), "shell damages its primary target once")
	_check(is_equal_approx(elevated.hp, 12.0), "shell hits just inside the XZ boundary regardless of elevation")
	_check(is_equal_approx(outside.hp, 40.0), "shell misses immediately outside the XZ boundary")
	battle = await _load_battle()
	battle._start_wave()
	battle.spawn_queue.clear()
	battle._on_build_choice("cannon", 0)
	var cannon: DetourTower = battle.towers[0]
	var first := _spawn_at(battle, "scout", Vector2i(9, 4))
	var second := _spawn_at(battle, "scout", Vector2i(8, 4))
	first.set_physics_process(false)
	second.set_physics_process(false)
	for frame in range(120):
		if first.hp < first.max_hp:
			break
		await process_frame
	_check(cannon.shots_fired == 1 and is_equal_approx(first.hp, 12.0) and is_equal_approx(second.hp, 12.0),
		"a built cannon tracks and fires one shell that damages both enemies")
	await _capture("cannon_splash")

func _check_health_bars() -> void:
	var battle := await _load_battle()
	battle._skip_boost()
	var mech := _spawn_at(battle, "mech", Vector2i(6, 4))
	var shield := _spawn_at(battle, "shield", Vector2i(11, 4))
	var boss := _spawn_at(battle, "boss", Vector2i(16, 7))
	var model_tops := {"mech": 1.68, "shield": 1.68, "boss": 2.77}
	for enemy in [mech, shield, boss]:
		enemy.set_physics_process(false)
		_check(enemy.hp_bar.position.y > float(model_tops[enemy.enemy_type]),
			enemy.enemy_type + " health bar sits above its model")
		var damage: float = enemy.max_hp * 0.25 / (1.0 - enemy.armor)
		enemy.take_damage(damage)
		_check(is_equal_approx(enemy.hp_fill.scale.x, 0.75), enemy.enemy_type + " health fill reflects damage")
	if DisplayServer.get_name() != "headless":
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		for enemy in [mech, shield, boss]:
			var center := battle.world.main_camera.unproject_position(enemy.hp_bar.global_position)
			var green := _green_pixels(frame, Vector2i(center))
			_check(green >= 5, "%s has %d visible health-bar pixels" % [enemy.enemy_type, green])
		await _capture("enemy_health_bars")

func _green_pixels(frame: Image, center: Vector2i) -> int:
	var count := 0
	for y in range(maxi(0, center.y - 6), mini(frame.get_height(), center.y + 7)):
		for x in range(maxi(0, center.x - 16), mini(frame.get_width(), center.x + 17)):
			var color := frame.get_pixel(x, y)
			if color.g > 0.55 and color.g > color.r * 1.5 and color.g > color.b * 1.5:
				count += 1
	return count

func _check_detour() -> void:
	var battle := await _load_battle()
	battle._start_wave()
	battle.spawn_queue.clear()
	var enemy := _spawn_at(battle, "scout", Vector2i(9, 4))
	enemy.global_position.x += 0.3
	var near_core := _spawn_at(battle, "scout", Vector2i(20, 8))
	near_core.global_position.x += 0.60
	var second_near_core := _spawn_at(battle, "scout", Vector2i(20, 8), "south")
	second_near_core.global_position.x += 0.55
	var old_position := enemy.global_position
	var old_progress := enemy.progress
	var old_index := near_core.path_index
	var before := battle.core_hp
	var arrivals: Array[Vector3] = []
	for unit in battle.enemies:
		unit.reached_core.connect(func(arrived: DetourEnemy) -> void: arrivals.append(arrived.global_position))
	var wall := Vector2i(15, 4)
	battle._execute_terrain("build_wall", wall)
	_check(battle.path_manager.grid.is_wall(wall), "wall commits when a live detour exists")
	_check(enemy.global_position.is_equal_approx(old_position), "reroute keeps current world position")
	_check(enemy.progress > 0.0 and enemy.progress < 1.0 and old_progress < 1.0,
		"reroute retains traversed distance and does not report finished progress")
	_check(near_core.path_index == old_index and is_instance_valid(second_near_core)
		and battle.core_hp == before and battle.enemies.size() == 3,
		"terrain commit leaves both near-core enemies in motion and applies no core damage")
	_check(_remaining_path_is_contiguous(battle, enemy), "remaining detour is passable and four-connected")
	_check(enemy.route_key == "south" and is_equal_approx(enemy.bounty_mult, float(C.ROUTE_BOUNTY["south"])),
		"detour uses the reached branch for bounty")
	await _capture("reroute_after_wall")
	for frame in range(1800):
		if battle.enemies.is_empty():
			break
		await physics_frame
	_check(battle.enemies.is_empty() and battle.leaked == 3 and battle.core_hp == before - 3,
		"all three enemies physically reach the core exactly once")
	var core_position := C.grid_to_world(C.CORE_CELL.x, C.CORE_CELL.y, C.ROAD_Y + 0.30)
	_check(arrivals.size() == 3 and arrivals.all(func(pos: Vector3) -> bool:
		return Vector2(pos.x - core_position.x, pos.z - core_position.z).length() < 0.16),
		"each arrival signal is emitted within the core waypoint tolerance")
	await _capture("reroute_after_arrival")

func _remaining_path_is_contiguous(battle: DetourMain, enemy: DetourEnemy) -> bool:
	var previous := battle._world_to_cell(enemy.global_position)
	for i in range(enemy.path_index, enemy.path.size()):
		var cell := battle._world_to_cell(enemy.path[i])
		var step := cell - previous
		if absi(step.x) + absi(step.y) > 1 or not battle.path_manager.grid.is_passable(cell):
			return false
		previous = cell
	return previous == C.CORE_CELL

func _check_stranded_enemy() -> void:
	var battle := await _load_battle()
	var enemy := _spawn_at(battle, "scout", Vector2i(9, 4))
	var before := battle.gold
	var old_path := enemy.path.duplicate()
	var behind := Vector2i(6, 4)
	var preview := battle._preview_wall(behind)
	_check(bool(preview["route_connected"]) and bool(preview["ok"]), "wall preview allows a safe live path")
	battle._execute_terrain("build_wall", behind)
	_check(battle.path_manager.grid.is_wall(behind) and enemy.path == old_path,
		"wall behind the enemy preserves its remaining path")
	var ahead := Vector2i(15, 4)
	preview = battle._preview_wall(ahead)
	_check(bool(preview["route_connected"]) and not bool(preview["ok"]),
		"wall preview separates a connected map from a trapped enemy")
	battle.ui.show_terrain_panel("build_wall", ahead, preview, battle.gold, 1)
	_check(not battle.ui.terrain_confirm_enabled() and battle.ui._terrain_detail.text.contains("全局路线：连通")
		and battle.ui._terrain_detail.text.contains("困住场上敌人"), "wall panel separates the two checks and disables confirmation")
	await _capture("wall_live_enemy_blocked")
	battle._execute_terrain("build_wall", ahead)
	_check(not battle.path_manager.grid.is_wall(ahead) and battle.gold == before - C.WALL_COST
		and enemy.path == old_path, "wall that would trap a live enemy is rejected without charge")
	preview = battle._preview_wall(Vector2i(6, 10))
	_check(not bool(preview["route_connected"]) and not bool(preview["ok"])
		and preview["live_access"] == "未检查", "a globally disconnected wall is rejected before live-path checks")

func _check_core_hud() -> void:
	for mode: String in ["standard", "siege", "drill"]:
		var battle := await _load_battle(mode)
		var expected := 8 if mode == "siege" else 10
		_check(battle.ui.lbl_core.text == "%d / %d" % [expected, expected]
			and is_equal_approx(battle.ui._core_bar.ratio, 1.0)
			and is_equal_approx(battle.world._core_health_ratio, 1.0), mode + " starts with a full mode-specific core")
		battle.core_hp -= 2
		battle._refresh_hud()
		var ratio := float(expected - 2) / float(expected)
		_check(battle.ui.lbl_core.text == "%d / %d" % [expected - 2, expected]
			and is_equal_approx(battle.ui._core_bar.ratio, ratio)
			and is_equal_approx(battle.world._core_health_ratio, ratio), mode + " HUD and core lighting reflect damage")
		if mode == "siege":
			await _capture("siege_core_6_of_8")

func _spawn_at(battle: DetourMain, type: String, cell: Vector2i, route: String = "north") -> DetourEnemy:
	var enemy := DetourEnemy.new()
	battle.add_child(enemy)
	enemy.setup(type, battle.path_manager.route_world_points(route), battle.path_manager, route)
	enemy.global_position = C.grid_to_world(cell.x, cell.y, C.ROAD_Y + 0.30)
	enemy.path_index = enemy.path.find(enemy.global_position) + 1
	enemy.progress = enemy._compute_progress()
	enemy.bounty_mult = float(C.ROUTE_BOUNTY[route])
	enemy.died.connect(battle._on_enemy_died)
	enemy.reached_core.connect(battle._on_enemy_reached_core)
	battle.enemies.append(enemy)
	return enemy
