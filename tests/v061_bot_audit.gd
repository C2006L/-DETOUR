extends SceneTree
# V0.6.1 Hazard Bot 接入合规性与动画测试（无头）
# 1. 资产：单一实例、GLB 几何与材质通道
# 2. 场景：不占建造平台/路线/墙位/废墟，无碰撞体
# 3. 动画：待机/扫描/受击/胜利/失败五状态可控
# 4. 性能：实例数、无物理体

const C = preload("res://scripts/detour_config.gd")

var m = null
var pass_n: int = 0
var fail_n: int = 0

func _initialize() -> void:
	print("=== V061 BOT INTEGRATION AUDIT ===")
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	m = current_scene
	m.prep_timer = 99999.0

	_check(m.guardian != null, "守护者已实例化")
	_check(m.guardian is HazardGuardian, "类型为 HazardGuardian")

	# --- 场景位置合规 ---
	var gp: Vector3 = m.guardian.global_position
	var cell := C.grid_to_world(20, 6, 0.24)
	_check(gp.distance_to(cell) < 0.05, "位于核心西北侧空地 (20,6)  dist=%.3f" % gp.distance_to(cell))
	var gcell := Vector2i(roundi(gp.x / C.CELL + (C.GRID_W - 1) * 0.5), roundi(gp.z / C.CELL + (C.GRID_H - 1) * 0.5))
	_check(not C.BUILD_CELLS.has(gcell), "不占用任何建造平台  cell=%s" % str(gcell))
	_check(not C.RUBBLE_CELLS.has(gcell), "不占用废墟格")
	_check(not C.TACTICAL_WALL_CELLS.has(gcell), "不占用建墙位")
	_check(not C.STATIC_OBSTACLE_CELLS.has(gcell), "不与静态障碍重叠")
	var all_routes: Array[Vector2i] = []
	for key in C.ROUTES.keys():
		for c in C.ROUTES[key]:
			all_routes.append(c)
	for c in C.COMMON_ENTRY_CELLS:
		all_routes.append(c)
	for c in C.COMMON_EXIT_CELLS:
		all_routes.append(c)
	_check(not all_routes.has(gcell), "不在任何敌人路线格上")

	# --- 交互隔离：无碰撞体/物理体 ---
	var bodies := _count_collision_nodes(m.guardian)
	_check(bodies == 0, "守护者子树无碰撞/物理节点  count=%d" % bodies)

	# --- 模型与材质 ---
	var aabb: Vector3 = m.guardian.get_model_aabb_size()
	_check(aabb.y > 1.5 and aabb.y < 2.2, "GLB 原始高度保留  %.3f" % aabb.y)
	var model = m.guardian.get_node_or_null("HazardBotModel")
	_check(model != null, "GLB 模型节点存在")
	_check(model.scale.x < 0.8 and model.scale.x > 0.5, "缩放合理  %.2f" % model.scale.x)
	var mats = m.guardian.get("_mats")
	_check(mats.size() >= 1, "材质数组非空  %d" % mats.size())
	var mat = mats[0]
	_check(mat.albedo_texture != null, "Base Color 贴图存在")
	_check(mat.normal_texture != null, "Normal 贴图存在")
	_check(mat.metallic_texture != null, "Metallic 贴图存在")
	_check(mat.roughness_texture != null, "Roughness 贴图存在")
	_check(mat.emission_enabled, "Emission 已启用")
	_check(mat.emission_texture != null, "Emission 遮罩已绑定")
	_check(mat.emission_energy_multiplier <= 0.5, "Emission 强度克制  %.2f" % mat.emission_energy_multiplier)

	# --- 唯一实例 ---
	var count := _count_guardians(m)
	_check(count == 1, "场景中仅一个守护者实例  count=%d" % count)

	# --- 动画状态机 ---
	_check(m.guardian.anim_state == HazardGuardian.AnimState.IDLE, "初始待机状态")
	m.guardian.on_core_hit()
	_check(m.guardian.anim_state == HazardGuardian.AnimState.HIT, "核心受击 -> HIT")
	_check(m.guardian.hit_count == 1, "受击计数  %d" % m.guardian.hit_count)
	await process_frame
	await process_frame
	var float_a: float = m.guardian.get_node("HazardBotModel").position.y
	await process_frame
	var float_b: float = m.guardian.get_node("HazardBotModel").position.y
	_check(absf(float_a - float_b) > 0.00001, "待机浮动生效  yA=%.5f yB=%.5f" % [float_a, float_b])
	m.guardian.set_outcome(true)
	_check(m.guardian.anim_state == HazardGuardian.AnimState.VICTORY, "胜利 -> VICTORY")
	m.guardian.set_outcome(false)
	_check(m.guardian.anim_state == HazardGuardian.AnimState.DEFEAT, "失败 -> DEFEAT")
	# 失败能源渐熄：多帧后 emission 下降
	m.guardian._state_t = 0.0
	await process_frame
	var e0: float = m.guardian.emission_value
	for i in range(60):
		await process_frame
	var e1: float = m.guardian.emission_value
	_check(e1 < e0, "失败能源灯渐熄  e0=%.3f e1=%.3f" % [e0, e1])
	# 与失败短曲共用 2.5s 收束点：到点后能源灯必须完全熄灭。
	m.guardian._state_t = HazardGuardian.DEFEAT_FADE_S
	await process_frame
	_check(m.guardian.emission_value < 0.001,
	   "失败渐熄 2.5s 与短曲同步  fade=%.1fs e=%.4f" %
	   [HazardGuardian.DEFEAT_FADE_S, m.guardian.emission_value])

	# --- 核心受击真实链路 ---
	m.guardian.hit_count = 0
	# 仅验证事件回调存在，不实际生成敌人（避免污染战斗状态）
	_check(m.guardian.has_method("on_core_hit"), "核心受击回调接口存在")

	print("RESULT PASS=%d FAIL=%d" % [pass_n, fail_n])
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(1 if fail_n > 0 else 0)

func _check(ok: bool, label: String) -> void:
	if ok:
		pass_n += 1
		print("PASS | " + label)
	else:
		fail_n += 1
		print("FAIL | " + label)

func _count_collision_nodes(n: Node) -> int:
	var c := 0
	if n is CollisionObject3D or n is Area3D:
		c += 1
	for ch in n.get_children():
		c += _count_collision_nodes(ch)
	return c

func _count_guardians(n: Node) -> int:
	var c := 0
	if n is HazardGuardian:
		c += 1
	for ch in n.get_children():
		c += _count_guardians(ch)
	return c
