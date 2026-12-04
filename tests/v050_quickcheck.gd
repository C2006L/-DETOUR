extends SceneTree
# V0.5 阶段一快速检查：三路线初始状态、双拆开放、建墙封分支
const C = preload("res://scripts/detour_config.gd")

func _initialize() -> void:
	var pm = preload("res://scripts/path_manager.gd").new()
	pm.name = "PM"
	root.add_child(pm)
	pm.reset_grid()
	_print("初始", pm)
	# 单拆 R1
	pm.apply_terrain_change("clear_rubble", C.R1_CELL)
	_print("单拆R1", pm)
	# 双拆
	pm.apply_terrain_change("clear_rubble", C.R2_CELL)
	_print("双拆R1+R2", pm)
	# 建墙封北线 W1(6,4)
	var info = pm.preview_terrain_change("build_wall", Vector2i(6, 4))
	print("封北线W1预览: ok=", info["ok"], " closed=", info["closed_routes"], " opened=", info["opened_route"])
	pm.apply_terrain_change("build_wall", Vector2i(6, 4))
	_print("北线建墙后", pm)
	# 尝试封中线两处 W3(7,7) W4(12,6)
	pm.reset_grid()
	pm.apply_terrain_change("clear_rubble", C.R1_CELL)
	pm.apply_terrain_change("clear_rubble", C.R2_CELL)
	pm.apply_terrain_change("build_wall", Vector2i(7, 7))
	pm.apply_terrain_change("build_wall", Vector2i(12, 6))
	_print("封中线两处后", pm)
	var i3 = pm.preview_terrain_change("build_wall", Vector2i(6, 4))
	print("再封北线W1: ok=", i3["ok"], " reason=", i3["reason"])
	quit(0)

func _print(tag: String, pm) -> void:
	var routes = pm.route_paths
	var keys = []
	for k in C.ROUTES:
		if routes.has(k):
			var cells = routes[k]
			keys.append("%s=%d段" % [k, cells.size() - 1])
		else:
			keys.append("%s=关闭" % k)
	print("[%s] %s | active=%s points=%d" % [tag, " ".join(keys), pm.get_active_route(), pm.point_count()])
