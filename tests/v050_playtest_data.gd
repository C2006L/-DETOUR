extends SceneTree
# ============================================================
# V0.5.1 前6波正常经济试玩数据（不注入金币，不预置满塔）
# 策略：开局300金建重炮@P3(11,8)高地 + 机枪@P8(9,11)，逐波补塔。
# 记录每波结束金币/核心/击杀/漏怪，供 V0.5.1_VERTICAL_SLICE_PLAYTEST.md 使用。
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const FRAME_CAP := 200000

func _initialize() -> void:
	print("=== V0.5.1 FIRST-6-WAVES PLAYTEST ===")
	var m := await _load_main()
	# 开局：300金 → 重炮@P3(11,8) 150 + 机枪@P6(14,11)高地 100 = 250，余50
	m._on_build_choice("cannon", 3)
	m._on_build_choice("minigun", 5)
	print("OPEN gold=%d towers=%d" % [m.gold, m.towers.size()])
	# 双拆开放中线（+40金）— 正常玩法可行操作
	m._execute_terrain("clear_rubble", C.R1_CELL)
	m._execute_terrain("clear_rubble", C.R2_CELL)
	print("AFTER-CLEAR gold=%d mid=%s" % [m.gold, str(m.path_manager.route_available("mid"))])

	m._on_wave_start_requested()
	var frames := 0
	var last_wave := 0
	var last_kills := 0
	var last_leaks := 0
	while m.wave_index <= 6 and not m.game_over and frames < FRAME_CAP:
		await process_frame
		frames += 1
		# 波结束时记录
		if not m.wave_active and m.wave_index > last_wave:
			last_wave = m.wave_index
			var kills: int = m.get("_kills")
			var leaks: int = m.leaked
			print("WAVE%d gold=%d hp=%d kills=%d leaks=%d" % [
				m.wave_index, m.gold, m.core_hp, kills - last_kills, leaks - last_leaks])
			last_kills = kills
			last_leaks = leaks
			# 波间策略补塔：优先补关键位
			if m.gold >= 150 and m.wave_index == 1:
				m._on_build_choice("cannon", 1)   # 北线高地重炮
			elif m.gold >= 120 and m.wave_index == 2:
				m._on_build_choice("tesla", 10)   # 南线电磁
			elif m.gold >= 100 and m.wave_index == 3:
				m._on_build_choice("minigun", 0)  # 北线高地机枪
			# 开始下一波
			if m.wave_index < 6:
				m._on_wave_start_requested()
	print("FINAL wave=%d hp=%d gold=%d kills=%d leaks=%d over=%s" % [
		m.wave_index, m.core_hp, m.gold, m.get("_kills"), m.leaked, str(m.game_over)])
	quit(0)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene
