extends SceneTree
# V0.5.2 只读诊断：量化「目标抖动 / 摇头 / 开火时未瞄准」。
# 不修改任何游戏数值，只观测 _find_target() 与炮口角度。

const FRAMES := 360

var _proj_seen: Dictionary = {}

func _initialize() -> void:
	change_scene_to_file("res://main.tscn")
	for i in range(4):
		await process_frame
	var m = current_scene
	if m == null:
		print("DIAG FAIL no scene")
		quit(1)
		return
	m.paused = false
	m.wave_active = false
	m.gold = 99999

	# 双拆开中线 → 三条分支同时可用
	m.path_manager.reset_grid()
	m.path_manager.apply_terrain_change("clear_rubble", DetourConfig.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", DetourConfig.RUBBLE_CELLS[1])
	var north_pts: Array[Vector3] = m.path_manager.route_world_points("north")
	var mid_pts: Array[Vector3] = m.path_manager.route_world_points("mid")
	var south_pts: Array[Vector3] = m.path_manager.route_world_points("south")

	print("=== A. PROGRESS CROSS-ROUTE ===")
	print("active=%s  north=%d mid=%d south=%d  active_len=%.1f" % [
		m.path_manager.get_active_route(), north_pts.size(), mid_pts.size(),
		south_pts.size(), m.path_manager.get_path_length()])
	var probe_idx := 8
	var p_self: float = PathManager.path_progress(south_pts, probe_idx, south_pts[probe_idx])
	var p_old: float = m.path_manager.progress_at(south_pts[probe_idx], probe_idx)
	print("south idx=%d  own=%.3f  reported_by_old_progress_at=%.3f  err=%.3f" % [
		probe_idx, p_self, p_old, absf(p_self - p_old)])
	# 非单调性验证：连续推进下标，旧公式会出现下降
	print("-- old progress_at monotonic check (south route, idx 6..14) --")
	var prev := -1.0
	var drops := 0
	for i in range(6, 15):
		if i >= south_pts.size():
			break
		var v: float = m.path_manager.progress_at(south_pts[i], i)
		var mark := ""
		if prev >= 0.0 and v < prev - 0.0001:
			drops += 1
			mark = "  <-- DROP"
		print("  idx=%2d old=%.3f own=%.3f%s" % [
			i, v, PathManager.path_progress(south_pts, i, south_pts[i]), mark])
		prev = v
	print("  monotonic_drops=%d" % drops)
	# 三条分支在相同下标处的旧/新进度偏差，证明"系统性偏移"而非随机误差
	print("-- per-route bias at idx=8 (old - own) --")
	var routes := {"north": north_pts, "mid": mid_pts, "south": south_pts}
	for rk in ["north", "mid", "south"]:
		var rp: Array[Vector3] = routes[rk]
		if rp.size() <= 8:
			print("  %-5s  skip (points=%d)" % [rk, rp.size()])
			continue
		var o: float = m.path_manager.progress_at(rp[8], 8)
		var g: float = PathManager.path_progress(rp, 8, rp[8])
		print("  %-5s  points=%2d  old=%.3f  own=%.3f  bias=%+.3f" % [
			rk, rp.size(), o, g, o - g])

	# ---- B. 密集列队：中线 8 个 + 南线 4 个，全部在 P4(11,8) 射程内穿过 ----
	print("=== B. TARGET STABILITY (minigun @P4) ===")
	var pad_idx := 3
	m._on_build_choice("minigun", pad_idx)
	var tw = m.towers.get(pad_idx)
	if tw == null:
		print("DIAG FAIL no tower")
		quit(1)
		return
	print("tower range=%.2f (含高地加成)" % tw.range)

	var i0 := _find_near(mid_pts, DetourConfig.grid_to_world(10, 6, 0))
	var s0 := _find_near(south_pts, DetourConfig.grid_to_world(7, 10, 0))
	for k in range(10):
		_place(m, "mid", mid_pts, i0 + k)
	for k in range(6):
		_place(m, "south", south_pts, s0 + k)
	await process_frame
	print("alive=%d  in_range=%d" % [m.enemies.size(), _count_in_range(m, tw)])

	var last_id := 0
	var switches := 0
	var samples := 0
	var sum_err := 0.0
	var max_err := 0.0
	var bad_aim_frames := 0     # 有目标但角度误差 > 0.35rad(20°) 的帧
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
		var err: float = absf(angle_difference(tw.head.rotation.y, tw._yaw_to(t.global_position))) if tw.head != null else 0.0
		sum_err += err
		max_err = maxf(max_err, err)
		if err > 0.35:
			bad_aim_frames += 1

	print("  frames=%d  frames_with_target=%d  frames_no_target=%d" % [
		FRAMES, samples, FRAMES - samples])
	print("  target_switches(observed)=%d   tower.target_switches=%d" % [switches, tw.target_switches])
	print("  shots_fired(tower counter)=%d" % tw.shots_fired)
	print("  yaw_err avg=%.3f max=%.3f rad   bad_aim_frames=%d (%.0f%% of engaged)" % [
		sum_err / float(max(samples, 1)), max_err, bad_aim_frames,
		100.0 * float(bad_aim_frames) / float(max(samples, 1))])

	# ---- C. 同一时刻三个塔种的一致性（只报数，不改） ----
	print("=== C. STATS FIELDS (for report) ===")
	print("  tower_type=%s interval=%.2f range=%.2f" % [tw.tower_type, tw.interval, tw.range])

	# ---- D. 可复现的根因量化：旧/新两套评分下"每帧最优目标"的分歧率 ----
	# 不修改生产代码，只在同一帧对同一批在射程敌人分别用两种公式排序，
	# 统计 (1) 两者选出的目标不同的帧占比 (2) 各自连续帧间"最优目标"翻转次数。
	# 旧公式 = PathManager.progress_at(pos, path_index)（用主路线几何解释分支下标）
	# 新公式 = PathManager.path_progress_cached(自身分支, 自身累计长度, ...)
	print("=== D. OLD vs NEW TARGET SCORING (same frames, same enemies) ===")
	var old_flips := 0
	var new_flips := 0
	var diverged := 0
	var compared := 0
	var prev_old := 0
	var prev_new := 0
	var max_delta := 0.0
	# 重新铺满同样阵型（B 段已跑过 6 秒，位置会漂移，这里重建以获得干净样本）
	for e in m.enemies.duplicate():
		if is_instance_valid(e):
			e.queue_free()
	m.enemies.clear()
	await process_frame
	var i1 := _find_near(mid_pts, DetourConfig.grid_to_world(10, 6, 0))
	var s1 := _find_near(south_pts, DetourConfig.grid_to_world(7, 10, 0))
	for k in range(10):
		_place(m, "mid", mid_pts, i1 + k)
	for k in range(6):
		_place(m, "south", south_pts, s1 + k)
	await process_frame
	for f in range(FRAMES):
		await process_frame
		var best_old = null
		var best_old_p := -1.0
		var best_new = null
		var best_new_p := -1.0
		for e in m.enemies:
			if not is_instance_valid(e) or e.hp <= 0.0 or not tw._in_range(e):
				continue
			var p_legacy: float = m.path_manager.progress_at(e.global_position, e.path_index)
			var p_geo: float = PathManager.path_progress_cached(
				e.path, e._cum, e.path_index, e.global_position)
			if p_legacy > best_old_p:
				best_old_p = p_legacy
				best_old = e
			if p_geo > best_new_p:
				best_new_p = p_geo
				best_new = e
		if best_old == null or best_new == null:
			continue
		compared += 1
		var oid: int = best_old.get_instance_id()
		var nid: int = best_new.get_instance_id()
		if prev_old != 0 and oid != prev_old:
			old_flips += 1
		if prev_new != 0 and nid != prev_new:
			new_flips += 1
		prev_old = oid
		prev_new = nid
		if oid != nid:
			diverged += 1
		max_delta = maxf(max_delta, absf(best_old_p - best_new_p))
	print("  frames_compared=%d" % compared)
	print("  top_target_diverged_frames=%d (%.1f%%)  <-- 旧公式把另一只敌人当成更靠前" % [
		diverged, 100.0 * float(diverged) / float(max(compared, 1))])
	print("  best_target_flips  old=%d  new=%d" % [old_flips, new_flips])
	print("  max_progress_delta_at_top=%.3f" % max_delta)
	quit(0)

func _count_in_range(m, tw) -> int:
	var n := 0
	for e in m.enemies:
		if is_instance_valid(e) and e.hp > 0.0 and tw._in_range(e):
			n += 1
	return n

func _find_near(pts: Array[Vector3], target: Vector3) -> int:
	var best := 0
	var bd := INF
	for i in range(pts.size()):
		var d: float = pts[i].distance_to(target)
		if d < bd:
			bd = d
			best = i
	return best

func _place(m, route: String, pts: Array[Vector3], idx: int):
	if pts.is_empty():
		return null
	var e = DetourEnemy.new()
	m.add_child(e)
	e.setup("scout", pts, m.path_manager, route)
	e.path_index = clampi(idx, 0, pts.size() - 1)
	e.global_position = pts[e.path_index]
	m.enemies.append(e)
	return e
