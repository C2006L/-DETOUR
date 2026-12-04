extends SceneTree
# ============================================================
# V0.5.1 炮塔-地形联动验收：视线遮挡 / 高地加成 / 掩体不阻挡
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const PM = preload("res://scripts/path_manager.gd")

var fails: Array[String] = []
func _ok(cond: bool, name: String, detail: String = "") -> void:
	if cond: print("  PASS  ", name, "  | ", detail)
	else: fails.append(name); print("  FAIL  ", name, "  | ", detail)

func _initialize() -> void:
	print("=== V0.5.1 TERRAIN-TOWER ===")
	await _test_high_ground()
	await _test_los()
	await _test_cover_not_block()
	print("V051 FAIL: ", fails.size())
	for f in fails: print("   - ", f)
	quit(1 if fails.size() > 0 else 0)

func _load_main() -> Node:
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	return current_scene

# 高地加成
func _test_high_ground() -> void:
	var m := await _load_main()
	m.gold = 5000
	# P0=(8,3) 是高地；找一个非高地平台放机枪对比
	m._on_build_choice("minigun", 0)   # 高地机枪
	m._on_build_choice("minigun", 7)   # 非高地机枪 (12,5)
	var t_hi = m.towers[0]
	var t_lo = m.towers[7]
	_ok(t_hi.on_high_ground and not t_lo.on_high_ground,
		"TT-1 高地/非高地平台识别正确",
		"hi=%s lo=%s" % [t_hi.on_high_ground, t_lo.on_high_ground])
	_ok(is_equal_approx(t_hi.range, 4.5 + 0.6) and is_equal_approx(t_lo.range, 4.5),
		"TT-2 高地机枪射程+0.6（基础数值未改）",
		"hi=%.2f lo=%.2f" % [t_hi.range, t_lo.range])
	# 重炮高地爆炸加成
	m._on_build_choice("cannon", 1)    # (13,3) 高地重炮
	var c_hi = m.towers[1]
	_ok(is_equal_approx(c_hi.splash, 1.4 + 0.25),
		"TT-3 高地重炮爆炸半径+0.25", "splash=%.2f" % c_hi.splash)

# 视线遮挡：高墙阻挡机枪
func _test_los() -> void:
	var m := await _load_main()
	var grid = m.path_manager.grid
	# 机枪在 (8,3)，目标在 (8,6)：中间 (8,4) 直接设为高墙（绕过白名单，构造场景）
	var wc = grid.get_cell(Vector2i(8, 4))
	wc.terrain = 6  # TerrainType.WALL
	wc.passable = false
	var los_blocked := PM.has_line_of_sight(grid, Vector2i(8, 3), C.grid_to_world(8, 6, 0))
	_ok(not los_blocked, "TT-4 完整高墙阻挡机枪视线", "los=%s" % los_blocked)
	# 无墙时视线通畅
	wc.terrain = 1  # ROAD
	wc.passable = true
	var los_clear := PM.has_line_of_sight(grid, Vector2i(8, 3), C.grid_to_world(8, 6, 0))
	_ok(los_clear, "TT-5 无墙时视线通畅", "los=%s" % los_clear)

# 低矮掩体（静态障碍）不阻挡
func _test_cover_not_block() -> void:
	var m := await _load_main()
	var grid = m.path_manager.grid
	# (9,8) 是静态障碍低矮掩体；(9,3)->(9,10) 会经过 (9,8)
	var los := PM.has_line_of_sight(grid, Vector2i(9, 2), C.grid_to_world(9, 10, 0))
	_ok(los, "TT-6 低矮掩体不完全阻挡视线", "los=%s" % los)
