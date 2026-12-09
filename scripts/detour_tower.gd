extends Node3D
class_name DetourTower

var tower_type: String = "minigun"
var level: int = 1
var invested: int = 0
var slot_index: int = -1

var range: float = 4.5
var damage: float = 5.0
var interval: float = 0.25
var splash: float = 0.0
var slow: float = 0.0
var slow_duration: float = 1.5
var projectile_speed: float = 24.0

var cooldown: float = 0.0
var model: Node3D
var head: Node3D
var detection: Area3D
# V0.4.5 独立拾取体：覆盖整座炮塔可见模型，专用碰撞层 8（值 128），
# 不参与敌人/子弹/物理碰撞。命中后由 meta 的 tower_ref 直接定位到本塔。
const PICK_LAYER := 8  # 位掩码值 = 1 << (8-1) = 128
var pick_area: Area3D = null
var hovered: bool = false
var main_ref: Node
var _spin: float = 0.0
# V0.5.1 地形联动：高地加成 + 视线状态
var on_high_ground: bool = false
var base_range: float = 4.5
var base_splash: float = 0.0

# V1.0 波间强化：本局叠加的运行时修正，不写回 DetourConfig 基础数值。
var run_damage_mult: float = 1.0
var run_rate_mult: float = 1.0     # <1 表示更快
var run_range_bonus: float = 0.0
var run_splash_bonus: float = 0.0
var run_slow_bonus: float = 0.0
var run_slow_duration_bonus: float = 0.0

func apply_run_mods(mods: Dictionary) -> void:
	run_damage_mult = float(mods.get("damage_mult", run_damage_mult))
	run_rate_mult = float(mods.get("rate_mult", run_rate_mult))
	run_range_bonus = float(mods.get("range_bonus", run_range_bonus))
	run_splash_bonus = float(mods.get("splash_bonus", run_splash_bonus))
	run_slow_bonus = float(mods.get("slow_bonus", run_slow_bonus))
	run_slow_duration_bonus = float(mods.get("slow_duration_bonus", run_slow_duration_bonus))
	range = base_range + run_range_bonus
	splash = base_splash + (run_splash_bonus if base_splash > 0.0 else 0.0)
	if on_high_ground and splash > 0.0:
		splash += DetourConfig.HIGH_GROUND_SPLASH_BONUS
	if detection != null:
		for c in detection.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).shape is SphereShape3D:
				((c as CollisionShape3D).shape as SphereShape3D).radius = range

# ============================================================
# V0.5.2 目标锁定（Target Lock）状态机
# 旧实现每帧调用 _find_target() 重选目标，且“开火”只看冷却不看是否已瞄准：
# 多路线敌人并存时目标反复切换 → 炮口持续摆动、开火瞬间被强制扭头。
# 现在改成：无目标才索敌 → 锁定后只要仍有效就保持 → 仅死亡/出射程/视线断才释放。
# 旋转与冷却完全解耦：冷却就绪但未进入角度容差时保持待发，进入容差才真正开火，
# 且只有成功开火才重置冷却。
# ============================================================
var current_target: DetourEnemy = null
var shots_fired: int = 0        # 累计成功开火次数（诊断/测试用，不参与战斗数值）
var target_switches: int = 0    # 锁定目标发生变更的次数（诊断/测试用）
var aim_tolerance: float = 0.12  # rad ≈ 6.9°，炮口进入此误差才开火
var aim_speed_min: float = 7.0   # rad/s，转速下限，保证一定能在有限时间内对准
var stall_limit: float = 1.0     # s，安全网：锁定却长时间无法对准则强制开火
var _stall_time: float = 0.0
var stall_fires: int = 0         # 安全网实际触发次数（正常应恒为 0）
var last_aim_error: float = 0.0  # 最近一帧的瞄准误差（测试可读）

func setup(type: String, slot: int, ref: Node) -> void:
	# 暂停时冻结索敌/冷却/旋转；根节点 main 为 ALWAYS，子节点需显式声明 PAUSABLE
	process_mode = Node.PROCESS_MODE_PAUSABLE
	tower_type = type
	slot_index = slot
	main_ref = ref
	var cfg: Dictionary = DetourConfig.TOWERS[type]
	range = float(cfg["range"])
	base_range = range
	damage = float(cfg["damage"])
	interval = float(cfg["interval"])
	splash = float(cfg.get("splash", 0.0))
	base_splash = splash
	slow = float(cfg.get("slow", 0.0))
	slow_duration = float(cfg.get("slow_duration", 1.5))
	projectile_speed = float(cfg.get("projectile_speed", 0.0))
	invested = int(cfg["cost"])
	# V0.5.1 高地联动：地图制高点提供小幅射程与爆炸半径加成（叠加，不改基础数值）
	on_high_ground = PathManager.is_high_ground(DetourConfig.BUILD_CELLS[slot])
	if on_high_ground:
		range += DetourConfig.HIGH_GROUND_RANGE_BONUS
		if splash > 0.0:
			splash += DetourConfig.HIGH_GROUND_SPLASH_BONUS

	match type:
		"minigun": model = DetourModels.build_minigun()
		"cannon": model = DetourModels.build_cannon()
		"tesla": model = DetourModels.build_tesla()
	add_child(model)
	head = model.get_node_or_null("Head")

	detection = Area3D.new()
	detection.name = "Detection"
	detection.collision_layer = 0
	detection.collision_mask = 2
	var shape := SphereShape3D.new()
	shape.radius = range
	var col := CollisionShape3D.new()
	col.shape = shape
	detection.add_child(col)
	add_child(detection)

	_build_pick_area()

# ------------------------------------------------------------
# V0.4.5 独立拾取碰撞体：一个覆盖整座可见炮塔的 Box，放在专用碰撞层 8。
# 只被主控的射线查询（collision_mask=128）命中，不与敌人(layer2)/子弹(layer4)
# 互相检测，也不参与 move_and_slide 等物理过程。
# 尺寸按三类模型包围范围取包络，炮管前伸（-Z）也纳入，确保点顶部/炮管/装甲/底座
# 都命中同一个 Area。
# ------------------------------------------------------------
func _build_pick_area() -> void:
	pick_area = Area3D.new()
	pick_area.name = "PickArea"
	pick_area.collision_layer = 128  # 第 8 层
	pick_area.collision_mask = 0     # 不主动检测任何物理体
	pick_area.monitoring = false
	pick_area.set_meta("tower_ref", self)
	var box := BoxShape3D.new()
	# 包络：X ±0.78，Y 0.00~2.00（中心 1.00），Z ±1.05（前伸炮管含在内）
	box.size = Vector3(1.56, 2.00, 2.10)
	var shape_node := CollisionShape3D.new()
	shape_node.name = "PickShape"
	shape_node.shape = box
	shape_node.position = Vector3(0, 1.00, -0.10)
	pick_area.add_child(shape_node)
	add_child(pick_area)

# 悬停视觉反馈：轻微提亮/放大整座模型，纯视觉不改数值。
func set_hovered(value: bool) -> void:
	if hovered == value:
		return
	hovered = value
	if model == null:
		return
	var target := 1.0 + float(level - 1) * 0.07
	if value:
		target += 0.06
	model.scale = Vector3.ONE * target

func _process(delta: float) -> void:
	_spin += delta
	cooldown -= delta
	# 1) 目标保持/释放：只在目标失效时才放弃，绝不因为"别处有更优目标"而换人
	_validate_target()
	# 2) 索敌：仅在没有当前目标时进行一次选择
	if current_target == null:
		var acquired := _acquire_target()
		if acquired != null:
			current_target = acquired
			target_switches += 1
			_stall_time = 0.0
	var engaged := current_target != null
	if tower_type == "tesla":
		# 能量环转速与"是否已锁定目标"挂钩：待机慢转，交战快转
		var combat_speed := 4.2 if engaged else 0.7
		var ring: Node3D = model.get_node_or_null("SpinRing")
		if ring:
			ring.rotation.y += delta * combat_speed
		var core: MeshInstance3D = model.get_node_or_null("EnergyCore") as MeshInstance3D
		if core:
			core.rotation.y -= delta * (2.0 if engaged else 0.35)
	if current_target == null:
		last_aim_error = 0.0
		return
	# 3) 瞄准与开火解耦：先把炮口转向锁定目标（电磁塔全方位，无需转向）
	var err := 0.0
	if tower_type != "tesla" and head != null:
		err = _aim_step(delta)
	last_aim_error = err
	# 4) 冷却未就绪则继续待发（不因换目标而丢失已准备好的机会）
	if cooldown > 0.0:
		return
	if err <= aim_tolerance:
		_do_fire(current_target)
		return
	# 5) 安全网：锁定目标却持续无法进入容差（理论上 move_toward 必收敛）
	#    兜底强制开火，杜绝"无限摇头但不出弹"
	_stall_time += delta
	if _stall_time >= stall_limit:
		stall_fires += 1
		_do_fire(current_target)

# 朝锁定目标转动炮口，返回转动后的角度误差（rad）。
# 用带下限的角速度做确定性收敛，避免 lerp 在频繁改目标时永远追不上。
func _aim_step(delta: float) -> float:
	var want := _yaw_to(current_target.global_position)
	var diff := angle_difference(head.rotation.y, want)
	var speed := maxf(aim_speed_min, absf(diff) * 12.0)
	var step := speed * delta
	if absf(diff) <= step:
		head.rotation.y = want
	else:
		head.rotation.y += signf(diff) * step
	return absf(angle_difference(head.rotation.y, want))

# 释放锁定目标（仅在这些情况下发生）
func _release_target() -> void:
	current_target = null
	_stall_time = 0.0

# 目标保持条件：有效实例 + 存活 + 仍在射程 + 满足本塔攻击条件（机枪需视线）
func _validate_target() -> void:
	if current_target == null:
		return
	if not is_instance_valid(current_target):
		_release_target()
		return
	if current_target.hp <= 0.0:
		_release_target()
		return
	if not _in_range(current_target):
		_release_target()
		return
	if not _can_attack(current_target):
		_release_target()

# 本塔能否攻击该目标（与射程无关的附加条件）
func _can_attack(e: DetourEnemy) -> bool:
	# 重炮曲射、电磁场控无视视线；只有机枪直射需要视线
	if tower_type != "minigun":
		return true
	if slot_index < 0 or main_ref == null:
		return true
	var grid = main_ref.path_manager.grid
	if grid == null:
		return true
	return PathManager.has_line_of_sight(grid, DetourConfig.BUILD_CELLS[slot_index], e.global_position)

# 成功开火：计数 + 只有这里才重置冷却
func _do_fire(target: DetourEnemy) -> void:
	_fire(target)
	shots_fired += 1
	cooldown = interval * run_rate_mult / float(DetourConfig.UPGRADE_RATE_MULT[clampi(level - 1, 0, 2)])
	_stall_time = 0.0

# 兼容入口：只做校验并返回当前锁定目标，不再产生"每帧重选"的副作用。
func _find_target() -> DetourEnemy:
	_validate_target()
	return current_target

# 开火瞬间让能量核心脉冲放大并短暂增亮，给玩家明确的"这一帧真的开火了"反馈。
# 用独立 Tween 只作用于 core 的 scale，不与 _process 里持续赋值的 rotation.y 冲突。
func _pulse_tesla_core() -> void:
	var core: MeshInstance3D = model.get_node_or_null("EnergyCore") as MeshInstance3D
	if core == null:
		return
	var base := Vector3.ONE
	var tw := create_tween()
	tw.tween_property(core, "scale", base * 1.45, 0.07).set_ease(Tween.EASE_OUT)
	tw.tween_property(core, "scale", base, 0.18).set_ease(Tween.EASE_IN_OUT)

# 统一的水平面朝向计算：模型正面为 -Z，故绕 Y 的 yaw = atan2(-dx, -dz)。
# 忽略 Y（高度差），确保炮口旋转与子弹飞行都基于同一个 XZ 平面方向。
func _yaw_to(world_pos: Vector3) -> float:
	var from := head.global_position if head else global_position
	var dx := world_pos.x - from.x
	var dz := world_pos.z - from.z
	return atan2(-dx, -dz)

# 地图铺在 XZ 平面，Y 是高度。索敌/范围判定一律用 XZ 平面距离，
# 避免把 3D 球体或 Z 轴当成平面造成误判；半径与数值保持 C.TOWERS 原样。
func _in_range(e: DetourEnemy) -> bool:
	var dx := e.global_position.x - global_position.x
	var dz := e.global_position.z - global_position.z
	return dx * dx + dz * dz <= range * range

# 索敌：只在没有当前目标时调用。优先级＝进度最靠近核心者。
# V0.5.2 修复：progress 现由敌人按【自己那条路线】的几何归一化计算，
# 三条不同长度的分支之间才真正可比（旧版用主路线几何解释别路下标，
# 实测会把南线 idx8 的 0.31 报成 0.50，导致锁定顺序抖动）。
func _acquire_target() -> DetourEnemy:
	if main_ref == null:
		return null
	var best: DetourEnemy = null
	var best_progress := -1.0
	for e in main_ref.enemies:
		if not is_instance_valid(e) or e.hp <= 0.0:
			continue
		if not _in_range(e):
			continue
		if not _can_attack(e):
			continue
		if e.progress > best_progress:
			best = e
			best_progress = e.progress
	return best

func _fire(target: DetourEnemy) -> void:
	if tower_type == "tesla":
		# 电磁塔为范围伤害，同样按 XZ 平面判定命中，不依赖 3D 重叠体
		# 遍历快照：伤害致命会经 died 信号移除 enemies 元素，直接遍历会漏掉相邻敌人
		for e in main_ref.enemies.duplicate():
			if is_instance_valid(e) and e.hp > 0.0 and _in_range(e):
				e.apply_slow(slow + run_slow_bonus, slow_duration + run_slow_duration_bonus)
				e.take_damage(damage * run_damage_mult * float(DetourConfig.UPGRADE_DAMAGE_MULT[level - 1]))
		main_ref.spawn_tesla_effect(global_position, range)
		_pulse_tesla_core()
		return
	# 开火瞬间把炮口精确对准目标（跳过 lerp 中间态），使炮口节点朝向、
	# 炮口生成点与子弹速度方向指向同一目标方向
	if head:
		head.rotation.y = _yaw_to(target.global_position)
		head.force_update_transform()
	var scene := preload("res://scripts/detour_projectile.gd")
	var origin := global_position + Vector3(0, 0.85, 0)
	if tower_type == "minigun":
		var m1: Node3D = head.get_node_or_null("MuzzleL") if head else null
		var m2: Node3D = head.get_node_or_null("MuzzleR") if head else null
		if m1 and m2:
			origin = (m1.global_position + m2.global_position) * 0.5
		elif head:
			origin = head.global_position
	elif tower_type == "cannon":
		var barrel: Node3D = head.get_node_or_null("MuzzleRing") if head else null
		if barrel:
			origin = barrel.global_position
	var proj := Area3D.new()
	proj.set_script(scene)
	main_ref.add_child(proj)
	proj.global_position = origin
	proj.setup(target, projectile_speed,
		damage * run_damage_mult * float(DetourConfig.UPGRADE_DAMAGE_MULT[level - 1]),
		splash, main_ref, tower_type == "cannon")
	main_ref.spawn_muzzle_flash(origin, tower_type)

func upgrade_cost() -> int:
	if level >= 3:
		return -1
	return int(DetourConfig.UPGRADE_COSTS[level - 1])

func upgrade() -> bool:
	if level >= 3:
		return false
	# 先取当前等级的升级费用再加级：加级后 upgrade_cost() 返回的是下一级价格
	var cost := upgrade_cost()
	level += 1
	invested += cost
	# 升级放大与悬停放大叠加，避免二者互相覆盖（V0.4.5）
	model.scale = Vector3.ONE * (1.0 + float(level - 1) * 0.07 + (0.06 if hovered else 0.0))
	if level == 3:
		var badge := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.16, 0.16, 0.16)
		badge.mesh = bm
		badge.material_override = VoxelFactory.get_mat(DetourConfig.C_YELLOW, 1.8)
		badge.position = Vector3(0, 1.35, 0)
		model.add_child(badge)
	return true

func sell_value() -> int:
	return int(float(invested) * DetourConfig.SELL_RATIO)
