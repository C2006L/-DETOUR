extends SceneTree

const BOOSTS = preload("res://scripts/detour_boosts.gd")
const C = preload("res://scripts/detour_config.gd")

var passes := 0
var failures := 0
var capture_dir := ""

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			capture_dir = arg.trim_prefix("--capture-dir=")
	if not capture_dir.is_empty():
		check(DisplayServer.get_name() != "headless" and DirAccess.make_dir_recursive_absolute(capture_dir) == OK,
			"capture is ready in an actual window")
	_check_pool()
	await _check_purchases()
	await _check_repair_and_empty_slots()
	await _check_bond(0)
	await _check_bond(12)
	unload_current_scene()
	await process_frame
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	print("BOOST BALANCE: %d PASS / %d FAIL" % [passes, failures])
	quit(1 if failures else 0)

func check(value: bool, label: String) -> void:
	if value:
		passes += 1
		print("PASS  ", label)
	else:
		failures += 1
		print("FAIL  ", label)

func _load_battle(mode: String = "standard") -> DetourMain:
	root.get_node("DetourSession").select_mode(mode)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	return current_scene as DetourMain

func _capture(name: String) -> void:
	if capture_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var result := root.get_texture().get_image().save_png(capture_dir.path_join(name + ".png"))
	check(result == OK, "saved " + name)

func _check_pool() -> void:
	var prices := {"overclock": 120, "reach": 90, "field_repair": 80, "shield": 130,
		"war_bond": 0, "heavy_splash": 110, "cryo": 90}
	check(BOOSTS.POOL.size() == prices.size() and BOOSTS.CARDS.size() == prices.size(),
		"only seven approved cards remain")
	for id: String in prices:
		check(BOOSTS.POOL.has(id) and int(BOOSTS.card(id).get("cost", -1)) == prices[id], id + " price and membership")
	var offers_valid := true
	for wave in range(1, 17):
		var first := BOOSTS.choices_for(wave)
		var second := BOOSTS.choices_for(wave)
		offers_valid = offers_valid and first == second and first.size() == 3 \
			and first[0] != first[1] and first[1] != first[2] and first[0] != first[2]
	check(offers_valid and BOOSTS.choices_for(1) != BOOSTS.choices_for(2), "rotation is deterministic, unique, and changes")
	check(BOOSTS.choices_for(1, ["reach", "field_repair", "war_bond", "heavy_splash", "cryo"]).size() == 2,
		"rotation returns fewer cards when necessary")
	check(BOOSTS.choices_for(1, BOOSTS.POOL).is_empty(), "fully filtered pool returns no cards")

func _offer(battle: DetourMain, id: String, from_wave: int = 0) -> bool:
	for completed in range(from_wave, battle.wave_limit):
		battle.wave_index = completed
		battle._offer_boosts()
		if id in battle.current_boost_choices():
			return true
	return false

func _buy(battle: DetourMain, id: String) -> void:
	check(_offer(battle, id), id + " is obtainable")
	var before := battle.gold
	var count := battle.boosts_taken
	battle._choose_boost(id)
	var credit := BOOSTS.WAR_BOND_GRANT if id == "war_bond" else 0
	check(battle.gold == before - int(BOOSTS.CARDS[id]["cost"]) + credit
		and battle.boosts_taken == count + 1 and not battle.is_boost_pending(), id + " exact purchase")

func _check_purchases() -> void:
	var battle := await _load_battle()
	check(battle.is_boost_pending() and battle.current_boost_choices().size() == 3, "three cards at normal battle entry")
	await _capture("boost_offer")
	battle.gold = 0
	battle._refresh_hud()
	var overclock_slot := battle.current_boost_choices().find("overclock")
	check(overclock_slot >= 0 and battle.ui._boost_buttons[overclock_slot].disabled, "insufficient gold disables card")
	battle._choose_boost("overclock")
	check(battle.gold == 0 and battle.boosts_taken == 0 and battle.is_boost_pending(), "unaffordable purchase is rejected")
	battle._choose_boost("rapid")
	check(battle.gold == 0 and battle.boosts_taken == 0, "removed card cannot be selected")
	battle._skip_boost()
	check(not battle.is_boost_pending() and battle.gold == 0, "skip is free")
	battle.gold = 5000
	battle._on_build_choice("cannon", 0)
	battle._on_build_choice("tesla", 3)
	var cannon: DetourTower = battle.towers[0]
	var tesla: DetourTower = battle.towers[3]
	_buy(battle, "overclock")
	battle._on_build_choice("cannon", 1)
	var new_cannon: DetourTower = battle.towers[1]
	check(is_equal_approx(cannon.run_damage_mult, 1.15) and is_equal_approx(new_cannon.run_damage_mult, 1.15),
		"existing and newly built towers receive overclock")
	battle._start_wave()
	check(is_equal_approx(cannon.run_damage_mult, 1.15), "overclock remains active in the battle")
	battle._finish_wave()
	battle.spawn_queue.clear()
	check(is_equal_approx(cannon.run_damage_mult, 1.0) and is_equal_approx(new_cannon.run_damage_mult, 1.0),
		"overclock expires for both towers")
	_buy(battle, "reach")
	var high_range := float(C.TOWERS["cannon"]["range"]) + C.HIGH_GROUND_RANGE_BONUS + 0.4
	check(is_equal_approx(cannon.range, high_range) and is_equal_approx(new_cannon.range, high_range),
		"existing high-ground range retains both bonuses")
	battle._show_tower_menu_at(cannon, Vector2(150, 150))
	battle._update_range_ring()
	check(is_instance_valid(battle.range_ring) and is_equal_approx(battle.range_ring.scale.x, cannon.range),
		"selected tower ring uses effective range")
	check(battle.range_ring.rotation.is_zero_approx(), "selected ring lies on the XZ plane")
	battle.ui.hide_menus()
	var pad_slot := 7
	var pad: Vector2i = C.BUILD_CELLS[pad_slot]
	var range_for_pad := PathManager.tower_range("cannon", pad) + 0.4
	var coverage := battle.path_manager.coverage_for("cannon", pad, battle.path_manager.get_current_cells(), range_for_pad)
	var cached: Dictionary = battle.coverage_cache["cannon"][pad_slot]
	check(cached["cells"] == coverage["cells"], "coverage cache uses the same enhanced range")
	battle.ui.select_build_type("cannon")
	battle._touch_pointer = battle.world.main_camera.unproject_position(battle.world.build_pads[pad_slot].global_position)
	battle._update_build_preview()
	check(is_instance_valid(battle.build_preview_ring) and is_equal_approx(battle.build_preview_ring.scale.x, range_for_pad)
		and battle.world.coverage_node_count() == int(coverage["count"]), "build preview, range ring and painted cells agree")
	check(battle.build_preview_ring.rotation.is_zero_approx(), "preview ring lies on the XZ plane")
	await _capture("enhanced_coverage")
	battle._on_build_choice("cannon", pad_slot)
	check(is_equal_approx(float(battle.towers[pad_slot].range), range_for_pad), "new tower matches its preview range")
	_buy(battle, "heavy_splash")
	battle._on_build_choice("cannon", 5)
	check(is_equal_approx(cannon.splash, 2.05) and is_equal_approx(float(battle.towers[5].splash), 2.05),
		"shell bonus applies to both high-ground cannons")
	_buy(battle, "cryo")
	battle._on_build_choice("tesla", 4)
	var other_tesla: DetourTower = battle.towers[4]
	check(is_equal_approx(tesla.slow + tesla.run_slow_bonus, 0.45)
		and is_equal_approx(tesla.slow_duration + tesla.run_slow_duration_bonus, 1.9)
		and is_equal_approx(tesla.run_slow_bonus, other_tesla.run_slow_bonus), "existing and new Tesla use bounded cryo")
	for id: String in ["reach", "heavy_splash", "cryo"]:
		check(not _offer(battle, id), id + " is absent after its limit")
	_buy(battle, "shield")
	check(battle.shield_charges == 1, "shield buys one charge")
	battle._start_wave()
	battle._spawn_enemy("boss")
	var before_hp := battle.core_hp
	battle._on_enemy_reached_core(battle.enemies.back())
	check(battle.core_hp == before_hp and battle.shield_charges == 0, "shield blocks one complete core hit")
	battle._spawn_enemy("scout")
	battle._on_enemy_reached_core(battle.enemies.back())
	check(battle.core_hp == before_hp - 1, "second hit damages the core")
	battle._finish_wave()
	_buy(battle, "shield")
	battle._finish_wave()
	check(battle.shield_charges == 0, "unused shield expires at wave end")
	battle._on_restart()
	await scene_changed
	battle = current_scene as DetourMain
	check(battle.boosts_taken == 0 and battle._boost_purchases.is_empty() and battle.towers.is_empty()
		and battle.income_mult == 1.0 and battle.shield_charges == 0
		and battle.boost_mods["range_bonus"] == 0.0 and battle.boost_mods["damage_mult"] == 1.0
		and battle.boost_mods["splash_bonus"] == 0.0 and battle.boost_mods["slow_bonus"] == 0.0,
		"restart clears permanent and wave-local modifiers")

func _check_repair_and_empty_slots() -> void:
	for mode: String in ["standard", "siege", "drill"]:
		var battle := await _load_battle(mode)
		battle.gold = 2000
		check(not _offer(battle, "field_repair"), mode + " full core filters repair")
		battle.core_hp -= 1
		_buy(battle, "field_repair")
		check(battle.core_hp == battle.core_hp_max and (mode != "siege" or battle.core_hp == 8),
			mode + " repair respects core maximum")
		battle.core_hp -= 3
		_buy(battle, "field_repair")
		check(battle.core_hp == battle.core_hp_max - 1 and not _offer(battle, "field_repair"),
			mode + " second repair applies two points and exhausts the card")
	var battle := await _load_battle()
	battle.gold = 2000
	for id: String in ["reach", "war_bond", "heavy_splash", "cryo"]:
		_buy(battle, id)
	battle._offer_boosts()
	check(battle.current_boost_choices().size() == 2 and battle.ui._boost_buttons[2].disabled
		and not battle.ui._boost_skip.disabled, "two offers leave one disabled slot and skip stays available")
	await _capture("boost_empty_slot")
	var count := battle.boosts_taken
	battle.ui._on_boost_card(2)
	check(battle.boosts_taken == count and battle.is_boost_pending(), "empty slot cannot spend")
	battle.ui._boost_skip.pressed.emit()
	check(not battle.is_boost_pending(), "skip works with two offers")

func _check_bond(from_wave: int) -> void:
	var battle := await _load_battle()
	check(_offer(battle, "war_bond", from_wave), "war bond offered from wave %d" % (from_wave + 1))
	var before := battle.gold
	battle._choose_boost("war_bond")
	check(battle.gold == before + 80 and is_equal_approx(battle.income_mult, 0.80)
		and battle._bond_waves_remaining == 2, "bond pays 80 upfront and sets two penalized waves")
	for offset in range(2):
		battle._start_wave()
		battle._spawn_enemy("boss")
		var enemy: DetourEnemy = battle.enemies.back()
		var base := enemy.reward * enemy.bounty_mult * C.wave_bounty_scale(battle.wave_index, battle.wave_limit)
		var before_kill := battle.gold
		enemy.take_damage(100000)
		check(battle.gold - before_kill == roundi(base * 0.80) and roundi(base * 0.80) < roundi(base),
			"bond discounts actual kill payout on offset %d" % offset)
		var before_clear := battle.gold
		battle._finish_wave()
		check(battle.gold - before_clear == C.wave_clear_reward(battle.wave_index, battle.wave_limit),
			"bond leaves the fixed reward intact on offset %d" % offset)
		check(battle._bond_waves_remaining == 1 - offset
			and is_equal_approx(battle.income_mult, 0.80 if offset == 0 else 1.0),
			"bond advances or expires on offset %d" % offset)
	check(not _offer(battle, "war_bond"), "bond unavailable after one use")
