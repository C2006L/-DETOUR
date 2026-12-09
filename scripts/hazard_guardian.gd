extends Node3D
class_name HazardGuardian
# ============================================================
# V0.6.1 基地守护者 Hazard Bot
# 单一实例、纯视觉：加载 Meshy AI 原始 GLB（未重新生成模型），
# 保留 Base Color / Normal / Metallic / Roughness 四通道，
# 用青色遮罩驱动眼睛与胸口能源核心的 Emission。
#
# 模型为单一网格、无骨骼、无独立机械部件：
# 因此只做整体轻微浮动/转动 + 发光反馈，不伪造肢体动画。
# 不添加任何碰撞体/物理体，不参与寻路、射线拾取与战斗数值。
# ============================================================

# V1.1.1：切换到贴图重编码的优化副本（原 18.08 MB -> 9.19 MB，几何/材质完全一致）。
# 原始 hazard_bot.glb 保留不覆盖，可从备份或 Git 回滚。
const GLB_SCENE: PackedScene = preload("res://assets/models/hazard_bot/hazard_bot_optimized.glb")
const EMISSION_MASK: Texture2D = preload("res://assets/models/hazard_bot/emission_mask.png")
const C = preload("res://scripts/detour_config.gd")

# 模型原始高度 1.899 格；缩放到约 1.25 格，略低于核心高度，避免遮挡。
const MODEL_SCALE := 0.66
# GLB 原点位于几何中心：AABB 最低点 y = -0.951266，缩放后补偿使脚落地。
const FEET_OFFSET := 0.951266 * MODEL_SCALE
# 面向核心/相机的常驻朝向（等距相机在 +X+Z 方向）。
const BASE_YAW := PI * 0.25
# 失败渐熄与结算短曲共用 2.5s 收束点（generate_audio.py 的 apply_jingle_tail）。
const DEFEAT_FADE_S := 2.5

enum AnimState { IDLE, HIT, VICTORY, DEFEAT }

var _model: Node3D
var _mats: Array[StandardMaterial3D] = []
var _t: float = 0.0
var _state: int = AnimState.IDLE
var _state_t: float = 0.0
var _base_y: float = FEET_OFFSET
# 0.30 为实测安全值：保留原始橙黑装甲细节，仅点亮眼睛与胸口核心。
# 更高强度（如 0.85）会让贴图非发光区也被 Emission 冲白，丢失材质细节。
var _base_emission: float = 0.30
var _material_ready: bool = false

# 公开只读状态，供自动化验收查询。
var anim_state: int = AnimState.IDLE
var hit_count: int = 0
var emission_value: float = 0.0

func _ready() -> void:
	_model = GLB_SCENE.instantiate() as Node3D
	if _model == null:
		push_error("[V061] Hazard Bot GLB 实例化失败")
		return
	_model.name = "HazardBotModel"
	_model.scale = Vector3.ONE * MODEL_SCALE
	_model.rotation.y = BASE_YAW
	_model.position.y = FEET_OFFSET
	add_child(_model)
	_base_y = _model.position.y
	_setup_materials()

func _setup_materials() -> void:
	if _model == null:
		return
	var stack: Array[Node] = [_model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			for s in range(mi.mesh.get_surface_count()):
				var src := mi.mesh.surface_get_material(s) as StandardMaterial3D
				if src == null:
					continue
				# 直接修改导入材质本身：GLB 只有本守护者一个实例，
				# 无需 duplicate；避免 override 后属性变更不刷新渲染实例。
				var mat := src
				mat.emission_enabled = true
				mat.emission_texture = EMISSION_MASK
				mat.emission = Color(0.16, 0.95, 1.0)
				mat.emission_energy_multiplier = _base_emission
				if not _mats.has(mat):
					_mats.append(mat)
		for c in n.get_children():
			stack.append(c)
	_material_ready = not _mats.is_empty()
	emission_value = _base_emission

# ---------------- 外部事件接口 ----------------
func on_core_hit() -> void:
	hit_count += 1
	_state = AnimState.HIT
	_state_t = 0.0
	anim_state = _state

func set_outcome(victory: bool) -> void:
	_state = AnimState.VICTORY if victory else AnimState.DEFEAT
	_state_t = 0.0
	anim_state = _state

# ---------------- 动画 ----------------
func _process(delta: float) -> void:
	if _model == null or not _material_ready:
		return
	_t += delta
	_state_t += delta

	# 待机：极轻微上下浮动 + 机械式微幅摇摆
	var bob := sin(_t * 1.65) * 0.035
	var wobble := sin(_t * 0.85) * 0.018

	# 扫描：每 9 秒中段做一次缓慢整体扫视（无独立头部，故整体轻转）
	var scan := 0.0
	var cycle := fmod(_t, 9.0)
	if cycle >= 5.0 and cycle <= 8.0:
		scan = sin((cycle - 5.0) / 3.0 * PI) * 0.26

	var jump := 0.0
	var energy := 1.0
	var glow := Color(0.16, 0.95, 1.0)

	match _state:
		AnimState.HIT:
			if _state_t < 0.75:
				energy = 1.0 + (0.5 + 0.5 * sin(_state_t * 46.0)) * 2.4
				glow = Color(1.0, 0.34, 0.22)
			else:
				_state = AnimState.IDLE
				anim_state = _state
		AnimState.VICTORY:
			# 无骨骼：用轻跃 + 发光脉冲 + 左右转体表达庆祝，不做肢体动作。
			var decay := clampf(3.5 - _state_t, 0.0, 1.0)
			jump = absf(sin(_state_t * 3.2)) * 0.13 * decay
			energy = 1.0 + (0.5 + 0.5 * sin(_state_t * 6.5)) * 1.5
			scan = sin(_state_t * 2.1) * 0.34 * decay
		AnimState.DEFEAT:
			# 能源灯与失败短曲同在 2.5 秒内收束，机械体静止。
			var k := clampf(1.0 - _state_t / DEFEAT_FADE_S, 0.0, 1.0)
			energy = k * k
			bob = 0.0
			wobble = 0.0
			scan = 0.0

	_model.position.y = _base_y + bob + jump
	_model.rotation.y = BASE_YAW + scan + wobble
	_apply_emission(energy, glow)

func _apply_emission(energy: float, glow: Color) -> void:
	emission_value = _base_emission * energy
	for mat in _mats:
		mat.emission_energy_multiplier = emission_value
		mat.emission = glow

# ---------------- 验收辅助 ----------------
func get_model_aabb_size() -> Vector3:
	if _model == null:
		return Vector3.ZERO
	var mi: MeshInstance3D = null
	var stack: Array[Node] = [_model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			mi = n as MeshInstance3D
			break
		for c in n.get_children():
			stack.append(c)
	return mi.mesh.get_aabb().size if mi != null and mi.mesh != null else Vector3.ZERO
