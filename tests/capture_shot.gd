extends SceneTree
# ============================================================
# 单张 V0.4 真实运行截图采集（每图独立进程，避免视口纹理滞后）
# 用法（窗口模式，非 headless）：
#   Godot.exe --path <项目> --script res://tests/capture_shot.gd -- <shot_name>
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var name: String = args[0] if args.size() > 0 else "01_original_route"
	# 可选第二个参数：输出子目录（默认 docs/screenshots/），便于临时校验不影响既有交付图
	var out_dir := OUT
	if args.size() > 1:
		out_dir = String(args[1])
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m = current_scene
	if m == null:
		print("SHOT FAIL scene null ", name)
		quit(1)
		return
	_apply_state(name, m)
	for _i in range(8):
		await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		print("SHOT FAIL img null ", name)
		quit(1)
		return
	var err := img.save_png(ProjectSettings.globalize_path(out_dir + name + ".png"))
	print("SHOT ", name, " err=", err, " len=", m.path_manager.get_path_length(),
		" mode=", m.terrain_mode, " panel=", m.ui.terrain_panel_visible())
	quit(0 if err == OK else 1)

func _apply_state(name: String, m) -> void:
	m.world.set_route_visible(true)
	# V1.0：默认跳过强化面板，避免历史截图被新 UI 遮挡；专设 10_boost_offer 采集。
	if name != "10_boost_offer" and m.is_boost_pending():
		m._skip_boost()
	match name:
		"10_boost_offer":
			m._show_toast("波间强化 · 三选一")
		"01_original_route":
			m._show_toast("原始路线 · 37 格 · 按 R 显示/隐藏路线")
		"02_demolish_preview":
			# 通过真实预览接口设置，防止 _process 每帧按鼠标位置覆盖
			m.terrain_mode = m.TerrainMode.DEMOLISH
			m.ui.set_terrain_mode("demolish")
			m.terrain_op_cell = C.RUBBLE_CELLS[0]
			m.terrain_op_info = m.path_manager.preview_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m._hover_rubble = m.world.rubble_nodes[0]
			m.world.draw_predicted_route(m.terrain_op_info["path"])
			m.ui.show_terrain_panel("clear_rubble", C.RUBBLE_CELLS[0], m.terrain_op_info, m.gold, 0)
			m._show_toast("拆除废墟预览 · 预计 37→29 格 · +20 金")
			# 冻结主控每帧预览覆盖：暂停模拟（预览属于规划反馈仍会更新），
			# 直接把鼠标锁定在废墟屏幕坐标
			var wp := C.grid_to_world(C.RUBBLE_CELLS[0].x, C.RUBBLE_CELLS[0].y, 0.3)
			var scr: Vector2 = m.world.main_camera.unproject_position(wp)
			m.get_viewport().warp_mouse(scr)
		"03_after_demolish":
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
			m.world.refresh_route_lines()
			m._show_toast("双废墟已拆除 · 新路线 23 格")
		"04_wall_preview":
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
			m.world.refresh_route_lines()
			var info = m.path_manager.preview_terrain_change("build_wall", Vector2i(5, 7))
			m.terrain_mode = m.TerrainMode.WALL
			m.ui.set_terrain_mode("wall")
			m.terrain_op_info = info
			m.world.show_wall_preview(Vector2i(5, 7), true)
			m.world.draw_predicted_route(info["path"])
			m.ui.show_terrain_panel("build_wall", Vector2i(5, 7), info, m.gold, 0)
			m._show_toast("建墙预览 · 预计 23→31 格 · -30 金")
			var wp := C.grid_to_world(5, 7, 0.3)
			var scr: Vector2 = m.world.main_camera.unproject_position(wp)
			m.get_viewport().warp_mouse(scr)
		"05_blocked_warning":
			var info = m.path_manager.preview_terrain_change("build_wall", Vector2i(3, 6))
			m.terrain_mode = m.TerrainMode.WALL
			m.ui.set_terrain_mode("wall")
			m.terrain_op_info = info
			m.world.show_wall_preview(Vector2i(3, 6), false)
			m.ui.show_terrain_panel("build_wall", Vector2i(3, 6), info, m.gold, 0)
			m._show_toast(String(info["reason"]))
			var wp := C.grid_to_world(3, 6, 0.3)
			var scr: Vector2 = m.world.main_camera.unproject_position(wp)
			m.get_viewport().warp_mouse(scr)
		"06_battle_after_terrain":
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
			m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
			m.path_manager.apply_terrain_change("build_wall", Vector2i(5, 7))
			m.world.refresh_route_lines()
			m.world.add_wall(Vector2i(5, 7))
			m.gold = 10000
			for slot in range(C.BUILD_CELLS.size()):
				m._on_build_choice("minigun", slot)
			m._start_wave()
			for i in range(200):
				await process_frame
			m._show_toast("地形改造后战斗 · 新路线 31 格")
