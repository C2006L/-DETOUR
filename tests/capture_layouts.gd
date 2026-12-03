extends SceneTree
# ============================================================
# V0.4.1 三种战术布局真实运行截图（每图独立进程，窗口模式）
#   Godot.exe --path <proj> --script res://tests/capture_layouts.gd -- <A|B|C>
# 每张图应用真实地形改造 -> 刷新路线 -> 生成敌人沿正式路线移动 -> 采集视口。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var layout: String = args[0] if args.size() > 0 else "A"
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m = current_scene
	if m == null:
		print("SHOT FAIL scene null ", layout)
		quit(1)
		return

	m.world.set_route_visible(true)
	# 三种布局：仅利用正式地形事务接口改造，不直接写 grid 数据
	match layout:
		"A":
			m._show_toast("布局A 原始路线 · 37 格 · 无地形改造")
		"B":
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
			m.world.refresh_route_lines()
			m._show_toast("布局B 双拆捷径 · 23 格")
		"C":
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
			m.path_manager.apply_terrain_change("build_wall", Vector2i(5, 7))
			m.world.refresh_route_lines()
			m.world.add_wall(Vector2i(5, 7))
			m._show_toast("布局C 双拆+墙(5,7) · 31 格")

	# 生成敌人并让其沿【当前正式路线】实际移动，验证路径接入
	m._start_wave()
	for _i in range(150):
		await process_frame
	var len: float = m.path_manager.get_path_length()
	var enemy_n: int = m.enemies.size()
	if enemy_n > 0:
		m._show_toast("%s · 路线 %d 格 · 敌人 %d 只沿新路径行进"
			% [layout, int(len), enemy_n])

	for _i in range(6):
		await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		print("SHOT FAIL img null ", layout)
		quit(1)
		return
	var fname := "V041_layout_%s_%d.png" % [layout, int(len)]
	var err := img.save_png(ProjectSettings.globalize_path(OUT + fname))
	print("SHOT ", fname, " err=", err, " len=", len, " enemies=", enemy_n,
		" cells=", m.path_manager.get_current_cells().size())
	quit(0 if err == OK else 1)
