extends Node
# ============================================================
# V0.5.2 炮塔目标锁定（Target Lock）专项断言
# 覆盖任务书 §一.4 的全部场景，并锁定三种炮塔的特性差异不被破坏。
# 本文件只做断言，不修改游戏数值。
# ============================================================
const C = preload("res://scripts/detour_config.gd")
const PM = preload("res://scripts/path_manager.gd")

const PAD_IDX := 3          # P4 = (11,8)，机枪/重炮 4.5~6 格可覆盖中线(13,6)(13,7)与南线(11,10)
const BIG_HP := 1.0e9

var _p: int = 0
var _f: Array[String] = []
var _h = null

func run(h) -> void:
	_h = h
	await _fresh(h)
	var m = h.main
	await _tl_lock_hold(h, m)
	await _tl_target_dies(h, m)
	await _tl_target_out_of_range(h, m)
	await _tl_los_block(h, m)
	await _tl_cooldown_aim_decouple(h, m)
	await _tl_switch_keeps_cooldown(h, m)
	await _tl_projectile_binding(h, m)
	await _tl_progress_normalized(h, m)
	await _tl_tower_traits(h, m)
	await _tl_pause_and_speed(h, m)
	_summary()

# ------------------------------------------------------------
func _ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_p += 1
	else:
		_f.append(name)
	# 统一走 h.ok()，让总计数器口径一致（不再自成一个数字）
	if _h != null:
		_h.ok(cond, name, detail)
	elif cond:
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _summary() -> void:
	print("  V052 ASSERT PASS=%d FAIL=%d" % [_p, _f.size()])

func _fresh(h) -> void:
	# 前面的用例可能把 SceneTree 留在暂停态，塔是 PAUSABLE 会整体冻结；
	# 这里显式恢复正常速度与未暂停，保证炮塔 _process 真的在跑。
	if h.paused:
		await h.ensure_paused(false)
	h.change_scene_to_file("res://main.tscn")
	await h.process_frame
	await h.process_frame
	var m = h.current_scene
	h.main = m
	m.paused = false
	m.wave_active = false
	m.gold = 999999
	m.path_manager.reset_grid()
	# 双拆开中线，三条分支都可用（跨路线进度/分流场景需要）
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[0])
	m.path_manager.apply_terrain_change("clear_rubble", C.RUBBLE_CELLS[1])

func _clear(h) -> void:
	for e in h.main.enemies.duplicate():
		if is_instance_valid(e):
			h.main.enemies.erase(e)
			e.queue_free()

# 在指定路线、尽量靠近指定格的位置生成一个静止敌人（speed=0 便于隔离判定）
func _spawn_static(m, route: String, cell: Vector2i, hp: float = BIG_HP):
	var pts: Array[Vector3] = m.path_manager.route_world_points(route)
	if pts.is_empty():
		return null
	var want: Vector3 = C.grid_to_world(cell.x, cell.y, 0.0)
	var idx := 0
	var bd := INF
	for i in range(pts.size()):
		var dx: float = pts[i].x - want.x
		var dz: float = pts[i].z - want.z
		var d := sqrt(dx * dx + dz * dz)
		if d < bd:
			bd = d
			idx = i
	var e = DetourEnemy.new()
	m.add_child(e)
	e.setup("scout", pts, m.path_manager, route)
	e.move_speed = 0.0
	e.max_hp = hp
	e.hp = hp
	e.path_index = idx
	e.global_position = pts[idx]
	e.progress = e._compute_progress()
	m.enemies.append(e)
	return e

func _proj_list(m) -> Array:
	var out: Array = []
	for c in m.get_children():
		if c is Area3D and c.has_method("impact"):
			out.append(c)
	return out

# ------------------------------------------------------------
# TL-01 有效目标持续存在时保持锁定，不因"别处更优"而换人
func _tl_lock_hold(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	# (13,7) 比 (13,6) 更靠近核心，应优先被锁定
	_spawn_static(m, "mid", Vector2i(13, 6))
	var near_core = _spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(3)
	var first = tw.current_target
	await h.step(120)
	_ok(first != null and is_instance_valid(tw.current_target) and tw.current_target == first,
		"V052-TL01 有效目标持续存在时保持锁定不换人",
		"first=%s now=%s switches=%d" % [_id(first), _id(tw.current_target), tw.target_switches])
	_ok(tw.target_switches == 1, "V052-TL01b 全程仅首次索敌产生 1 次锁定",
		"switches=%d" % tw.target_switches)
	_ok(near_core != null and first == near_core, "V052-TL01c 首次锁定选择最靠近核心者",
		"picked=%s expected=%s" % [_id(first), _id(near_core)])
	await _clear(h)

func _id(n) -> String:
	if n == null or not is_instance_valid(n):
		return "none"
	return str(n.get_instance_id() % 100000)

# TL-02 目标死亡后释放并锁定新目标
func _tl_target_dies(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	var a = _spawn_static(m, "mid", Vector2i(13, 6))
	var b = _spawn_static(m, "mid", Vector2i(13, 7))   # 先锁定 b（更靠近核心）
	await h.step(3)
	var locked = tw.current_target
	_ok(locked == b, "V052-TL02a 前置：先锁定 b", "locked=%s" % _id(locked))
	b.hp = 1.0
	b.take_damage(99999.0)   # 触发 died → main 移除并 queue_free
	await h.step(4)
	_ok(tw.current_target == a, "V052-TL02b 原目标死亡后锁定新目标",
		"now=%s expect=%s" % [_id(tw.current_target), _id(a)])
	await _clear(h)

# TL-03 目标离开射程后释放
func _tl_target_out_of_range(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	var a = _spawn_static(m, "mid", Vector2i(13, 6))
	var b = _spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(3)
	var locked = tw.current_target
	_ok(locked == b, "V052-TL03a 前置：先锁定 b")
	# 把 b 移到地图远端（超出任何射程）
	b.global_position = C.grid_to_world(0, 0, 0.0)
	await h.step(4)
	_ok(tw.current_target == a, "V052-TL03b 原目标离开射程后释放并改锁 a",
		"now=%s expect=%s" % [_id(tw.current_target), _id(a)])
	await _clear(h)

# TL-04/05 机枪视线被高墙阻断 → 释放；重炮同一场景不受影响
func _tl_los_block(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	var mid_e = _spawn_static(m, "mid", Vector2i(13, 6))
	var south_e = _spawn_static(m, "south", Vector2i(11, 10))
	await h.step(3)
	_ok(tw.current_target == mid_e, "V052-TL04a 前置：机枪先锁定中线的敌人",
		"locked=%s" % _id(tw.current_target))
	# 在 (11,8)→(13,6) 的视线路径上放一堵高墙（绕过墙位白名单，构造场景）
	var grid = m.path_manager.grid
	var wc = grid.get_cell(Vector2i(12, 7))
	wc.terrain = 6   # TerrainType.WALL
	wc.passable = false
	await h.step(3)
	_ok(tw.current_target != mid_e and tw.current_target == south_e,
		"V052-TL04b 机枪视线被高墙阻断后释放并改锁可见目标",
		"now=%s mid=%s south=%s" % [_id(tw.current_target), _id(mid_e), _id(south_e)])
	# 重炮曲射：同样高墙，仍应锁定中线目标（不受视线约束）
	await _fresh(h)
	m = h.main
	m._on_build_choice("cannon", PAD_IDX)
	var ct = m.towers.get(PAD_IDX)
	var mid_e2 = _spawn_static(m, "mid", Vector2i(13, 6))
	_spawn_static(m, "south", Vector2i(11, 10))
	var grid2 = m.path_manager.grid
	var wc2 = grid2.get_cell(Vector2i(12, 7))
	wc2.terrain = 6
	wc2.passable = false
	await h.step(4)
	_ok(ct.current_target == mid_e2, "V052-TL05 重炮曲射不受高墙视线限制，仍锁定中线目标",
		"locked=%s expect=%s" % [_id(ct.current_target), _id(mid_e2)])
	await _clear(h)

# TL-06 冷却与瞄准解耦：未对准不开火，对准后开火
func _tl_cooldown_aim_decouple(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	_spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(3)
	if tw.current_target == null:
		_ok(false, "V052-TL06 前置：未锁定目标")
		return
	# 把炮口强行转到背离目标 ≈160°，并把冷却清空
	tw.head.rotation.y = tw._yaw_to(tw.current_target.global_position) + PI * 0.9
	tw.cooldown = 0.0
	var s0: int = tw.shots_fired
	await h.step(1)
	_ok(tw.shots_fired == s0, "V052-TL06a 冷却就绪但炮口未进入容差时不开火",
		"err=%.3f shots=%d" % [tw.last_aim_error, tw.shots_fired])
	await h.step(40)
	_ok(tw.shots_fired > s0, "V052-TL06b 炮口进入角度容差后正常开火",
		"err=%.3f shots=%d→%d" % [tw.last_aim_error, s0, tw.shots_fired])
	_ok(tw.stall_fires == 0, "V052-TL06c 未依赖安全网兜底（stall_fires=0）",
		"stall_fires=%d" % tw.stall_fires)
	await _clear(h)

# TL-07 切换目标不重置冷却
func _tl_switch_keeps_cooldown(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	var a = _spawn_static(m, "mid", Vector2i(13, 6))
	var b = _spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(3)
	tw.cooldown = 1.5          # 人为设定长冷却
	b.hp = 1.0
	b.take_damage(99999.0)     # 强制释放并换目标
	await h.step(3)
	_ok(tw.current_target == a and tw.cooldown > 1.0,
		"V052-TL07 换目标不重置冷却（未被强行改成 interval）",
		"cd=%.2f target=%s" % [tw.cooldown, _id(tw.current_target)])
	await _clear(h)

# TL-08 子弹绑定发射时的目标，不被后续索敌改动
func _tl_projectile_binding(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	var a = _spawn_static(m, "mid", Vector2i(13, 6))
	var b = _spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(3)
	# 手工发射一枚慢速子弹，明确绑定 a
	var proj = DetourProjectile.new()
	m.add_child(proj)
	proj.global_position = tw.global_position + Vector3(0, 0.9, 0)
	proj.setup(a, 0.6, 1.0, 0.0, m, false)   # 速度 0.6 保证存活多帧
	await h.step(2)
	var bound = proj.target
	# 让炮塔改锁 b，并持续若干帧
	tw.current_target = b
	await h.step(10)
	_ok(is_instance_valid(proj) and proj.target == bound and bound == a,
		"V052-TL08 已发射子弹的目标不被炮塔后续索敌改动",
		"bound=%s now=%s tower=%s" % [_id(bound), _id(proj.target), _id(tw.current_target)])
	if is_instance_valid(proj):
		proj.queue_free()
	await _clear(h)

# TL-09 跨路线进度按自身分支几何归一化
func _tl_progress_normalized(h, m) -> void:
	await _fresh(h)
	m = h.main
	var south_pts: Array[Vector3] = m.path_manager.route_world_points("south")
	var mid_pts: Array[Vector3] = m.path_manager.route_world_points("mid")
	_ok(not south_pts.is_empty() and not mid_pts.is_empty(),
		"V052-TL09a 三分支路线均可用", "south=%d mid=%d" % [south_pts.size(), mid_pts.size()])
	var e_s = _spawn_static(m, "south", Vector2i(11, 10))
	var epath: Array[Vector3] = e_s.path
	var own_expect: float = PM.path_progress(epath, int(e_s.path_index), e_s.global_position)
	var old_style: float = m.path_manager.progress_at(e_s.global_position, int(e_s.path_index))
	_ok(absf(e_s.progress - own_expect) < 0.001,
		"V052-TL09b 敌人进度等于自身分支几何计算的进度",
		"reported=%.3f own=%.3f" % [e_s.progress, own_expect])
	_ok(absf(e_s.progress - old_style) > 0.02,
		"V052-TL09c 旧的主路线口径会给出明显不同的（错误的）进度",
		"new=%.3f old=%.3f" % [e_s.progress, old_style])
	# 同比例位置的两条路线，进度应接近（跨路线可比）
	var e_m = _spawn_static(m, "mid", Vector2i(13, 6))
	_ok(e_s.progress > 0.1 and e_s.progress < 0.9 and e_m.progress > 0.1 and e_m.progress < 0.9,
		"V052-TL09d 两条路线进度都在合理区间（未因长度不同被压到 0/1）",
		"south=%.3f mid=%.3f" % [e_s.progress, e_m.progress])
	await _clear(h)

# TL-10 三种炮塔特性与发射节奏未被统一逻辑破坏
func _tl_tower_traits(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	m._on_build_choice("cannon", 4)   # P5 (9,11)
	m._on_build_choice("tesla", 9)    # F4 (12,9)
	var t_mini = m.towers.get(PAD_IDX)
	var t_cann = m.towers.get(4)
	var t_tesla = m.towers.get(9)
	_ok(is_equal_approx(t_mini.interval, 0.25) and is_equal_approx(t_cann.interval, 2.0)
		and is_equal_approx(t_tesla.interval, 0.8),
		"V052-TL10a 三塔攻击间隔保持配置值 0.25/2.0/0.8（未调射速掩盖问题）",
		"%.2f/%.2f/%.2f" % [t_mini.interval, t_cann.interval, t_tesla.interval])
	# 放若干敌人让三塔都有目标
	_spawn_static(m, "mid", Vector2i(13, 6))
	_spawn_static(m, "mid", Vector2i(13, 7))
	_spawn_static(m, "south", Vector2i(11, 10))
	_spawn_static(m, "south", Vector2i(9, 10))
	await h.step(300)   # 5 秒窗口，样本更稳
	_ok(t_mini.shots_fired >= 8, "V052-TL10b 机枪高频连续输出（5 秒 ≥8 发）",
		"shots=%d" % t_mini.shots_fired)
	_ok(t_cann.shots_fired >= 1 and t_cann.shots_fired <= 4,
		"V052-TL10c 重炮低频高伤害（5 秒 1~4 发）", "shots=%d" % t_cann.shots_fired)
	_ok(t_tesla.shots_fired >= 3, "V052-TL10d 电磁塔持续范围控制（5 秒 ≥3 次）",
		"shots=%d" % t_tesla.shots_fired)
	# 三塔节奏关系：机枪 > 电磁 > 重炮，证明统一锁定逻辑没有抹平特性差异
	_ok(t_mini.shots_fired > t_tesla.shots_fired and t_tesla.shots_fired > t_cann.shots_fired,
		"V052-TL10d2 发射节奏保持 机枪 > 电磁 > 重炮",
		"mini=%d tesla=%d cann=%d" % [t_mini.shots_fired, t_tesla.shots_fired, t_cann.shots_fired])
	# 电磁塔不依赖炮口朝向
	_ok(t_tesla.stall_fires == 0 and t_mini.stall_fires == 0,
		"V052-TL10e 机枪/电磁均未触发安全网兜底",
		"mini=%d tesla=%d" % [t_mini.stall_fires, t_tesla.stall_fires])
	# 升级后仍正常开火
	var before: int = t_mini.shots_fired
	_ok(t_mini.upgrade(), "V052-TL10f 机枪升级成功")
	await h.step(60)
	_ok(t_mini.shots_fired > before, "V052-TL10g 升级后攻击正常",
		"shots=%d→%d" % [before, t_mini.shots_fired])
	await _clear(h)

# TL-11 暂停冻结 / 倍速正常
func _tl_pause_and_speed(h, m) -> void:
	await _fresh(h)
	m = h.main
	m._on_build_choice("minigun", PAD_IDX)
	var tw = m.towers.get(PAD_IDX)
	_spawn_static(m, "mid", Vector2i(13, 7))
	await h.step(20)
	h.ensure_paused(true)
	var s_pause: int = tw.shots_fired
	var cd_pause: float = tw.cooldown
	await h.step(30)
	_ok(tw.shots_fired == s_pause and is_equal_approx(tw.cooldown, cd_pause),
		"V052-TL11 暂停期间不发射、冷却不推进",
		"shots=%d→%d cd=%.2f→%.2f" % [s_pause, tw.shots_fired, cd_pause, tw.cooldown])
	h.ensure_paused(false)
	# 倍速下仍正常开火
	if m.ui.speed_scale() <= 1.0:
		m.ui._on_speed()
	var s_fast: int = tw.shots_fired
	await h.step(60)
	_ok(tw.shots_fired > s_fast, "V052-TL12 倍速状态下攻击正常",
		"speed=%.1f shots=%d→%d" % [m.ui.speed_scale(), s_fast, tw.shots_fired])
	if m.ui.speed_scale() > 1.0:
		m.ui._on_speed()
	await _clear(h)
