extends SceneTree
# ============================================================
# V0.5.1 炮塔效果对比：三种塔在各自主场路线的实战击杀对比
# 同一波(第4波 蜂群+侦察)，单一塔种满级，对比击杀数/漏怪数。
# 仅验证战术差异，非经济平衡。
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const FRAME_CAP := 60000

func _initialize() -> void:
	print("=== V0.5.1 TOWER COMPARISON ===")
	# 北线主场：机枪 @ P6(7,6)? 用俯瞰北线的 P1(8,3)
	await _run_case("minigun", 0, 3, "北线机枪")
	await _run_case("cannon", 1, 3, "北线重炮")
	await _run_case("cannon", 3, 3, "中线重炮")
	await _run_case("minigun", 3, 3, "中线机枪")
	await _run_case("tesla", 5, 3, "南线电磁")
	await _run_case("minigun", 5, 3, "南线机枪")
	quit(0)

func _run_case(type: String, slot: int, level: int, label: String) -> void:
	var m := await _load_main()
	m.gold = 5000
	# 强制敌人走指定路线的主场：通过封其他两条分支实现
	var route: String = "north"
	if label.contains("中线"): route = "mid"
	elif label.contains("南线"): route = "south"
	# 封死非主场分支（双拆让中线可封）
	m._execute_terrain("clear_rubble", C.R1_CELL)
	m._execute_terrain("clear_rubble", C.R2_CELL)
	for r in ["north","mid","south"]:
		if r == route: continue
		var wall_cell := _wall_for(r)
		if wall_cell != Vector2i(-1,-1):
			m._execute_terrain("build_wall", wall_cell)
	m.path_manager.set_active_route(route)
	# 建单塔并升满
	m._on_build_choice(type, slot)
	for _i in range(level - 1):
		m._on_upgrade_requested(slot)
	m.wave_index = 3  # 第4波
	m._start_wave()
	var frames := 0
	while m.wave_active and frames < FRAME_CAP and not m.game_over:
		await process_frame
		frames += 1
	var kills: int = m.get("_kills")
	print("CASE %-10s route=%-5s kills=%d leaks=%d hp=%d frames=%d" % [
		label, route, kills, m.leaked, m.core_hp, frames])

func _wall_for(route: String) -> Vector2i:
	match route:
		"north": return Vector2i(6, 4)
		"mid": return Vector2i(7, 7)
		"south": return Vector2i(6, 10)
	return Vector2i(-1, -1)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene
