extends SceneTree
# ============================================================
# V0.4 三种战术布局完整三波战斗冒烟
# 用测试注入金币布置满塔，验证 A/B/C 三种路线均能完成战斗流程。
# 只验证"战斗流程可完成"，不代表经济平衡或火力覆盖优劣结论。
# ============================================================

const C = preload("res://scripts/detour_config.gd")

var pass_count := 0
var fail_count := 0

func _initialize() -> void:
	print("=== DETOUR V0.4 LAYOUT SMOKE ===")
	for layout in ["A", "B", "C"]:
		await _run_layout(layout)
	print("LAYOUT PASS: ", pass_count, " FAIL: ", fail_count)
	quit(1 if fail_count > 0 else 0)

func _run_layout(tag: String) -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m = current_scene
	if m == null:
		fail(tag, "场景加载失败")
		return

	# 按布局做地形改造
	if tag == "B" or tag == "C":
		m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
		m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	if tag == "C":
		m.path_manager.apply_terrain_change("build_wall", Vector2i(5, 7))
	var len: float = m.path_manager.get_path_length()
	print("  [", tag, "] 路线长度 = ", len)

	# 注入金币布置满级塔（仅验证战斗流程）
	m.gold = 10000
	for slot in range(C.BUILD_CELLS.size()):
		m._on_build_choice("minigun", slot)
		for t in range(2):
			m._on_upgrade_requested(slot)

	# 跑完整波次（16 波）
	m._start_wave()
	var frames := 0
	while frames < 150000 and not m.game_over:
		await process_frame
		frames += 1
	var won: bool = m.game_over and m.core_hp > 0
	if won and m.wave_index == C.WAVES.size():
		pass_count += 1
		print("  PASS ", tag, " ", C.WAVES.size(), "波通关 frames=", frames, " core=", m.core_hp)
	else:
		fail_count += 1
		print("  FAIL ", tag, " over=", m.game_over, " wave=", m.wave_index, " core=", m.core_hp)

func fail(tag: String, msg: String) -> void:
	fail_count += 1
	print("  FAIL ", tag, " ", msg)
