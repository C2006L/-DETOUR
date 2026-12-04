extends SceneTree
# ============================================================
# V0.5.2 炮塔「修改前 / 修改后」对照诊断（真实窗口，非无头）
#
# 目的：为交付文档提供可复现的前后对照数据与截图。
#  - Phase A(legacy)：把塔的 _process 关掉，由本脚本按【修复前算法】驱动，逐帧复刻：
#        * 每帧重选目标（按旧 progress_at 评分，用主路线几何解释分支下标）
#        * 炮口用 lerp_angle 追当前目标
#        * 只要 cooldown<=0 就开火，不等瞄准收敛
#    该复刻依据 detour_tower.gd 修复后保留的头部注释所述旧行为，
#    仅用于产生对照证据，不进入游戏、不被 run_tests 调用。
#  - Phase B(fixed)：恢复塔自身 _process，用当前 Target Lock 状态机跑同样场景。
#
# 两阶段使用同一敌人阵型（同一分支、同一 path_index），因此可比。
# ============================================================

const C = preload("res://scripts/detour_config.gd")
const OUT := "res://docs/screenshots/v052_check/"
const FRAMES := 300

var m = null
var tw = null
var _log: Array[String] = []
var _shot_at: int = -1      # 在第 N 帧插入特写截图（0 = 不截）
var _shot_name: String = ""

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	change_scene_to_file("res://main.tscn")
	await _settle(4)
	m = current_scene
	m.prep_timer = 99999.0
	m.gold = 99999
	m.paused = false
	m.wave_active = false
	m.path_manager.reset_grid()
	# 双拆开中线，让三条分支同时可用
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])
	var north_pts: Array[Vector3] = m.path_manager.route_world_points("north")
	var mid_pts: Array[Vector3] = m.path_manager.route_world_points("mid")
	var south_pts: Array[Vector3] = m.path_manager.route_world_points("south")
	_note("routes north=%d mid=%d south=%d" % [north_pts.size(), mid_pts.size(), south_pts.size()])

	# 建机枪塔 P4(11,8)：射程覆盖中/南两线交叉段，是玩家最容易看到"摇头"的位置
	m._on_build_choice("minigun", 3)
	tw = m.towers.get(3)
	if tw == null:
		print("CMP FAIL no tower")
		quit(1)
		return
	_note("tower=%s interval=%.2f range=%.2f" % [tw.tower_type, tw.interval, tw.range])

	# 相机拉近到炮塔，前后两张截图构图一致
	var cam = m.world.main_camera
	cam.size = 11.0
	cam.global_position = tw.global_position + Vector3(7.0, 8.5, 7.0)
	cam.look_at(tw.global_position + Vector3(0, 0.6, 0))

	# ---------- Phase A: 修复前算法 ----------
	await _spawn_wave(mid_pts, south_pts, north_pts)
	await _settle(2)
	tw.set_process(false)
	tw.current_target = null
	tw.cooldown = 0.0
	_shot_at = 130
	_shot_name = "10b_legacy_before_closeup"
	var a := await _run_legacy()
	await _shot("10_legacy_before")
	_note("A(legacy) switches=%d yaw_err avg=%.3f max=%.3frad(%.0fdeg) bad_aim_frames=%d shots=%d" % [
		a["switches"], a["avg_err"], a["max_err"], rad_to_deg(a["max_err"]), a["bad"], a["shots"]])

	# ---------- Phase B: 修复后 ----------
	await _clear_enemies()
	await _spawn_wave(mid_pts, south_pts, north_pts)
	await _settle(2)
	tw.set_process(true)
	tw.current_target = null
	tw.cooldown = 0.0
	tw.shots_fired = 0
	tw.target_switches = 0
	tw.stall_fires = 0
	_shot_at = 130
	_shot_name = "11b_fixed_after_closeup"
	var b := await _run_fixed()
	await _shot("11_fixed_after")
	_note("B(fixed)  switches=%d yaw_err avg=%.3f max=%.3frad(%.0fdeg) bad_aim_frames=%d shots=%d stall_fires=%d" % [
		b["switches"], b["avg_err"], b["max_err"], rad_to_deg(b["max_err"]), b["bad"], b["shots"], tw.stall_fires])

	_note("DELTA switches %d -> %d | yaw_err_max %.3f -> %.3f rad | bad_frames %d -> %d" % [
		a["switches"], b["switches"], a["max_err"], b["max_err"], a["bad"], b["bad"]])
	_flush()
	quit(0)

# ------------------------------------------------------------
# 修复前算法复刻：每帧重选目标 + 只认冷却开火
func _run_legacy() -> Dictionary:
	var last_id := 0
	var switches := 0
	var max_err := 0.0
	var bad := 0
	var shots := 0
	var samples := 0
	var sum_err := 0.0
	var delta := 1.0 / 60.0
	for f in range(FRAMES):
		await process_frame
		tw.cooldown -= delta
		# 旧逻辑：每帧用旧公式重新挑"最靠前"的敌人
		var best = null
		var best_p := -1.0
		for e in m.enemies:
			if not is_instance_valid(e) or e.hp <= 0.0:
				continue
			if not tw._in_range(e):
				continue
			var p: float = m.path_manager.progress_at(e.global_position, e.path_index)
			if p > best_p:
				best_p = p
				best = e
		if best == null:
			continue
		samples += 1
		var bid: int = best.get_instance_id()
		if last_id != 0 and bid != last_id:
			switches += 1
		last_id = bid
		# 旧逻辑：lerp 追目标（无转速下限，改目标后容易永远追不上）
		var want: float = tw._yaw_to(best.global_position)
		tw.head.rotation.y = lerp_angle(tw.head.rotation.y, want, clampf(12.0 * delta, 0.0, 1.0))
		var err: float = absf(angle_difference(tw.head.rotation.y, want))
		max_err = maxf(max_err, err)
		sum_err += err
		if err > 0.35:
			bad += 1
		# 旧逻辑：冷却好就开火，不看是否对准（_fire 内部会瞬时摆正炮口）
		if tw.cooldown <= 0.0:
			tw._fire(best)
			shots += 1
			tw.cooldown = tw.interval
		if f == _shot_at:
			await _shot_crop(_shot_name)
	return {"switches": switches, "max_err": max_err, "bad": bad, "shots": shots,
		"samples": samples, "avg_err": sum_err / float(max(samples, 1))}

# 修复后：交给塔自己的 _process（Target Lock 状态机）
func _run_fixed() -> Dictionary:
	var last_id := 0
	var switches := 0
	var max_err := 0.0
	var bad := 0
	var shots := 0
	var samples := 0
	var sum_err := 0.0
	for f in range(FRAMES):
		await process_frame
		var t = tw.current_target
		if t == null:
			continue
		samples += 1
		var tid: int = t.get_instance_id()
		if last_id != 0 and tid != last_id:
			switches += 1
		last_id = tid
		var err: float = tw.last_aim_error
		max_err = maxf(max_err, err)
		sum_err += err
		if err > 0.35:
			bad += 1
		if f == _shot_at:
			await _shot_crop(_shot_name)
	shots = tw.shots_fired
	return {"switches": switches, "max_err": max_err, "bad": bad, "shots": shots,
		"samples": samples, "avg_err": sum_err / float(max(samples, 1))}

# ------------------------------------------------------------
func _clear_enemies() -> void:
	for e in m.enemies.duplicate():
		if is_instance_valid(e):
			e.queue_free()
	m.enemies.clear()
	await _settle(3)

func _spawn_wave(mid_pts: Array[Vector3], south_pts: Array[Vector3], north_pts: Array[Vector3]) -> void:
	var m0 := _find_near(mid_pts, C.grid_to_world(10, 6, 0))
	var s0 := _find_near(south_pts, C.grid_to_world(7, 10, 0))
	var n0 := _find_near(north_pts, C.grid_to_world(14, 6, 0))
	# 中/南两线密集列队，第三线留两只制造跨路线竞争
	for k in range(8):
		_place("mid", mid_pts, m0 + k)
	for k in range(5):
		_place("south", south_pts, s0 + k)
	for k in range(2):
		_place("north", north_pts, n0 + k)
	await _settle(2)

func _place(route: String, pts: Array[Vector3], idx: int) -> void:
	if pts.is_empty():
		return
	var e = DetourEnemy.new()
	m.add_child(e)
	e.setup("scout", pts, m.path_manager, route)
	e.path_index = clampi(idx, 0, pts.size() - 1)
	e.global_position = pts[e.path_index]
	m.enemies.append(e)

func _find_near(pts: Array[Vector3], target: Vector3) -> int:
	var best := 0
	var bd := INF
	for i in range(pts.size()):
		var d: float = pts[i].distance_to(target)
		if d < bd:
			bd = d
			best = i
	return best

func _settle(n: int) -> void:
	for _i in range(n):
		await process_frame
	for _i in range(2):
		await RenderingServer.frame_post_draw

func _shot(name: String) -> void:
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img:
		img.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
		_note("SHOT %s" % name)

func _shot_crop(name: String) -> void:
	# 相机取景由 world 在构建时固定，这里不改相机，改为裁剪+放大。
	# 裁剪中心取"炮塔"与"射程内敌人质心"的中点，保证特写里炮口与目标同时入画，
	# 前/后两张用同一算法，构图一致，只反映瞄准状态差异。
	await _settle(4)
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		return
	var cam = m.world.main_camera
	var sp: Vector2 = cam.unproject_position(tw.global_position + Vector3(0, 0.9, 0))
	var cen := Vector2.ZERO
	var cnt := 0
	for e in m.enemies:
		if is_instance_valid(e) and e.hp > 0.0 and tw._in_range(e):
			cen += cam.unproject_position(e.global_position + Vector3(0, 0.4, 0))
			cnt += 1
	if cnt > 0:
		cen /= float(cnt)
		sp = sp.lerp(cen, 0.5)
	var w := 720
	var h := 470
	var x := clampi(int(sp.x) - w / 2, 0, maxi(img.get_width() - w, 1))
	var y := clampi(int(sp.y) - h / 2, 0, maxi(img.get_height() - h, 1))
	var region: Image = img.get_region(Rect2i(x, y, w, h))
	region.resize(int(w * 1.45), int(h * 1.45), Image.INTERPOLATE_NEAREST)
	region.save_png(ProjectSettings.globalize_path(OUT + name + ".png"))
	# 同时记录该帧炮口朝向与目标方位，便于文档描述"炮口指哪"
	var yaw := 0.0
	if tw.head != null:
		yaw = rad_to_deg(tw.head.rotation.y)
	_note("SHOT %s  (tower=(%.0f,%.0f) in_range_enemies=%d head_yaw=%.0fdeg)" % [
		name, sp.x, sp.y, cnt, yaw])

func _note(t: String) -> void:
	_log.append(t)
	print("CMP | ", t)

func _flush() -> void:
	var f := FileAccess.open("res://tests/v052_legacy_compare_log.txt", FileAccess.WRITE)
	if f:
		for line in _log:
			f.store_line(line)
		f.close()
