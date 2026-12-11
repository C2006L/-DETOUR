extends SceneTree
# ============================================================
# V0.6.2 三种战术布局 · 16 波完整战斗冒烟
#
# A 初始：北线 + 南线开放，中线被 R1/R2 两处废墟封死
# B 双拆：R1 + R2 全拆，中线开放（最短分支）
# C 封中线：双拆后再在中线战术格 (7,7) 建墙，中线重新关闭
#
# 旧版本用 V0.4 的 (5,7) 当墙位，在 V0.5 三分支地图上不属于
# TACTICAL_WALL_CELLS，建墙静默失败；三个局跑的是同一条路线，
# 冒烟虽绿但等于没测。本版先断言布局本身成立，再跑满 16 波。
# 只验证"该布局下战斗流程可完成"，不代表经济平衡或火力覆盖优劣。
# ============================================================

const C = preload("res://scripts/detour_config.gd")

var pass_count := 0
var fail_count := 0

func _initialize() -> void:
	print("=== DETOUR V0.6.2 LAYOUT SMOKE (3 branches) ===")
	for layout in ["A", "B", "C"]:
		await _run_layout(layout)
	print("LAYOUT PASS: ", pass_count, " FAIL: ", fail_count)
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(1 if fail_count > 0 else 0)

func _run_layout(tag: String) -> void:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m = current_scene
	if m == null:
		fail(tag, "场景加载失败")
		return

	var pm = m.path_manager
	pm.reset_grid()

	# --- 构造布局并断言真的生效 ---
	var active_key := "north"
	if tag == "B" or tag == "C":
		if not pm.apply_terrain_change("clear_rubble", C.R1_CELL):
			fail(tag, "拆 R1 失败")
		if not pm.apply_terrain_change("clear_rubble", C.R2_CELL):
			fail(tag, "拆 R2 失败")
	if tag == "B":
		active_key = "mid"
	if tag == "C":
		if not pm.apply_terrain_change("build_wall", Vector2i(7, 7)):
			fail(tag, "中线建墙失败：(7,7) 不是合法战术墙位")

	if not pm.set_active_route(active_key):
		fail(tag, "无法切到活跃分支 " + active_key)

	var mid_open: bool = pm.route_available("mid")
	if tag == "A" and mid_open:
		fail(tag, "A 布局中线应关闭")
	if tag == "B" and not mid_open:
		fail(tag, "B 布局双拆后中线应开放")
	if tag == "C" and mid_open:
		fail(tag, "C 布局建墙后中线应重新关闭")

	# 打印三条分支的实际格数，证明三局地形确实不同
	var parts: Array[String] = []
	for key in ["north", "mid", "south"]:
		if pm.route_available(key):
			parts.append("%s=%d" % [key, pm.get_route_cells(key).size() - 1])
	print("  [", tag, "] active=", pm.get_active_route(),
		" len=", pm.get_path_length(), " routes=", ", ".join(parts))

	# --- 注入金币布置满级塔（仅验证战斗流程） ---
	m.gold = 10000
	for slot in range(C.BUILD_CELLS.size()):
		m._on_build_choice("minigun", slot)
		for t in range(2):
			m._on_upgrade_requested(slot)

	# --- 跑完 16 波 ---
	m._start_wave()
	var frames := 0
	while frames < 150000 and not m.game_over:
		# V1.0：自动化逐波跳过强化，保持原有波次节奏。
		if m.is_boost_pending():
			m._skip_boost()
		await process_frame
		frames += 1
	var won: bool = m.game_over and m.core_hp > 0
	if won and m.wave_index == C.WAVES.size():
		pass_count += 1
		print("  PASS ", tag, " ", C.WAVES.size(), "波通关 frames=", frames,
			" core=", m.core_hp)
	else:
		fail_count += 1
		print("  FAIL ", tag, " over=", m.game_over,
			" wave=", m.wave_index, " core=", m.core_hp)

func fail(tag: String, msg: String) -> void:
	fail_count += 1
	print("  FAIL ", tag, " ", msg)
