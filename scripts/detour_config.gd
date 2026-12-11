extends RefCounted
class_name DetourConfig

# ============================================================
# V0.5.0 新地图：裂变中枢 Reactor Split（22×16）
# 公共入口 S(0,7) → 第一分流 J1(5,7) → 三分支 → 汇流 J2(16,8) → 核心 C(21,8)
# 战斗数值（炮塔/敌人/波次/经济）延用 V0.4.4，未改动。
# ============================================================
const GRID_W := 22
const GRID_H := 16
const CELL := 1.0
const ROAD_WIDTH := 1.2
const GROUND_Y := 0.0
const ROAD_Y := 0.08

# 网格坐标 -> 世界坐标（左上为原点，X 向右，Y 向下）
static func grid_to_world(gx: float, gy: float, y: float = 0.0) -> Vector3:
	return Vector3((gx - (GRID_W - 1) * 0.5) * CELL, y, (gy - (GRID_H - 1) * 0.5) * CELL)

# ---------------- 关键节点 ----------------
const ENTRY_CELL := Vector2i(0, 7)
const JUNCTION_A := Vector2i(5, 7)   # 第一分流点
const JUNCTION_B := Vector2i(16, 8)  # 第二汇流点
const CORE_CELL := Vector2i(21, 8)

# ---------------- 公共路段（全部分支共用） ----------------
const COMMON_ENTRY_CELLS := [
	Vector2i(0, 7), Vector2i(1, 7), Vector2i(2, 7), Vector2i(3, 7), Vector2i(4, 7), Vector2i(5, 7),
]
const COMMON_EXIT_CELLS := [
	Vector2i(16, 8), Vector2i(17, 8), Vector2i(18, 8), Vector2i(19, 8), Vector2i(20, 8), Vector2i(21, 8),
]

# ---------------- 三条分支折点（四方向连通，无对角跳格） ----------------
# 北线：工业高架走廊（长直道 + 两处转弯，持续火力窗口长）
const NORTH_ROUTE := [
	Vector2i(5, 7), Vector2i(5, 6), Vector2i(5, 5), Vector2i(5, 4),
	Vector2i(6, 4), Vector2i(7, 4), Vector2i(8, 4), Vector2i(9, 4),
	Vector2i(10, 4), Vector2i(11, 4), Vector2i(12, 4), Vector2i(13, 4),
	Vector2i(14, 4), Vector2i(15, 4), Vector2i(16, 4),
	Vector2i(16, 5), Vector2i(16, 6), Vector2i(16, 7), Vector2i(16, 8),
]
# 中线：中央废墟广场（R1/R2 双拆后开放，最短、高风险高收益）
const MID_ROUTE := [
	Vector2i(5, 7), Vector2i(6, 7), Vector2i(7, 7), Vector2i(8, 7),
	Vector2i(8, 6), Vector2i(9, 6), Vector2i(10, 6), Vector2i(11, 6),
	Vector2i(12, 6), Vector2i(13, 6), Vector2i(13, 7),
	Vector2i(14, 7), Vector2i(15, 7), Vector2i(16, 7), Vector2i(16, 8),
]
# 南线：管道控制通道（中等长度 + 狭窄通道，适合减速控制）
const SOUTH_ROUTE := [
	Vector2i(5, 7), Vector2i(5, 8), Vector2i(5, 9), Vector2i(5, 10),
	Vector2i(6, 10), Vector2i(7, 10), Vector2i(8, 10), Vector2i(9, 10),
	Vector2i(10, 10), Vector2i(11, 10), Vector2i(12, 10), Vector2i(13, 10),
	Vector2i(14, 10), Vector2i(15, 10), Vector2i(16, 10),
	Vector2i(16, 9), Vector2i(16, 8),
]

# 兼容旧接口：PATH_CELLS 表示默认（北线）完整折点；实际寻路使用三分支数据。
const PATH_CELLS := [
	Vector2i(0, 7), Vector2i(5, 7), Vector2i(5, 4), Vector2i(16, 4),
	Vector2i(16, 8), Vector2i(21, 8),
]

const ROUTES := {
	"north": NORTH_ROUTE,
	"mid": MID_ROUTE,
	"south": SOUTH_ROUTE,
}
const ROUTE_NAMES := {
	"north": "北线·工业高架走廊",
	"mid": "中线·中央废墟广场",
	"south": "南线·管道控制通道",
}

# ---------------- 建造位：6 固定战略平台 + 6 自由建造区 ----------------
const FIXED_PADS := [
	Vector2i(8, 3), Vector2i(13, 3), Vector2i(10, 5),
	Vector2i(11, 8), Vector2i(9, 11), Vector2i(14, 11),
]
const FREE_PADS := [
	Vector2i(7, 6), Vector2i(12, 5), Vector2i(9, 7),
	Vector2i(12, 9), Vector2i(7, 9), Vector2i(15, 9),
]
const BUILD_CELLS := [
	Vector2i(8, 3), Vector2i(13, 3), Vector2i(10, 5),
	Vector2i(11, 8), Vector2i(9, 11), Vector2i(14, 11),
	Vector2i(7, 6), Vector2i(12, 5), Vector2i(9, 7),
	Vector2i(12, 9), Vector2i(7, 9), Vector2i(15, 9),
]

# ---------------- 可拆除障碍 ----------------
# R1(8,7)/R2(13,7)：中线必经转折点，双拆才开放中线
# R3(7,5)/R4(14,9)：战术障碍，拆除后开放附近炮塔部署/视野，不改变敌人路线
const R1_CELL := Vector2i(8, 7)
const R2_CELL := Vector2i(13, 7)
const R3_CELL := Vector2i(7, 5)
const R4_CELL := Vector2i(14, 9)
const RUBBLE_CELLS := [
	Vector2i(8, 7), Vector2i(13, 7), Vector2i(7, 5), Vector2i(14, 9),
]

# 中线被两处废墟隔断时的格集合：只有 R1+R2 双拆才整体开放
const MID_GATE_CELLS := [Vector2i(8, 7), Vector2i(13, 7)]

# 兼容 V0.4 的横廊常量：映射到新地图中线专属段，供视觉铺装与历史审计脚本使用
const CORRIDOR_LEFT_CELLS := [
	Vector2i(6, 7), Vector2i(7, 7), Vector2i(8, 7),
	Vector2i(8, 6), Vector2i(9, 6), Vector2i(10, 6), Vector2i(11, 6),
]
const CORRIDOR_RIGHT_CELLS := [
	Vector2i(12, 6), Vector2i(13, 6), Vector2i(13, 7),
	Vector2i(14, 7), Vector2i(15, 7),
]
const CORRIDOR_SIDE_CELLS := []  # V0.5 无第三处独立通道废墟

# ---------------- 战略建墙位（6 个，分布在三条分支的关键直道上） ----------------
const TACTICAL_WALL_CELLS := [
	Vector2i(6, 4), Vector2i(15, 4),  # 北线 W1/W2
	Vector2i(7, 7), Vector2i(12, 6),  # 中线 W3/W4
	Vector2i(6, 10), Vector2i(15, 10), # 南线 W5/W6
]

# 固定障碍（避开全部路线/平台/墙位/废墟/入口核心）
const STATIC_OBSTACLE_CELLS := [
	Vector2i(1, 1), Vector2i(1, 9), Vector2i(2, 2), Vector2i(2, 10),
	Vector2i(3, 3), Vector2i(3, 11), Vector2i(4, 4), Vector2i(4, 12),
	Vector2i(5, 12), Vector2i(6, 6), Vector2i(7, 1), Vector2i(7, 14),
	Vector2i(8, 12), Vector2i(9, 8), Vector2i(10, 3), Vector2i(10, 14),
	Vector2i(11, 11), Vector2i(12, 7), Vector2i(13, 2), Vector2i(13, 14),
	Vector2i(14, 12), Vector2i(15, 6), Vector2i(16, 2), Vector2i(17, 2),
	Vector2i(17, 10), Vector2i(18, 3), Vector2i(18, 11), Vector2i(19, 4),
	Vector2i(19, 12), Vector2i(20, 5),
]

const WALL_COST := 30
const WALL_LIMIT := 4
const RUBBLE_REWARD := 20
const BLOCKED_WALL_TEXT := "无法建造：敌人通道被完全阻断"

# ============================================================
# V1.1 地形投资回报：把"主动改道"从负收益翻正
# 落地 MID_ROUTE 注释里早就承诺但从未实现的"高风险高收益"。
# 全部是运行时叠加修正，不改 ENEMIES/TOWERS/WAVES 基础数值表。
# ============================================================
# 各分支击杀赏金倍率：中线短而险 → 高回报；北线长直道 → 小幅补偿。
const ROUTE_BOUNTY := {"north": 1.08, "mid": 1.55, "south": 1.20}
# 战术墙导流奖金：每面已建墙给全体击杀额外赏金（敌人被赶到集中火力区）。
const WALL_BOUNTY_PER_WALL := 0.08
const WALL_BOUNTY_CAP := 0.24
# 拆自建墙返还：降低"开中线发现太险再封回"的试错成本。
const WALL_REFUND := 10

# ============================================================
# V0.5.1 炮塔与地形联动参数
# 注意：不修改 TOWERS 表的基础数值；以下为运行时叠加的地形效果。
# ============================================================
# 高地平台：占据制高点，提供小幅射程/爆炸半径优势（真实加成，非视觉）
# P1(8,3)/P2(13,3) 俯瞰北线长直道；P4(11,8) 俯瞰中线广场；P6(14,11) 俯瞰南线
const HIGH_GROUND_PADS := [
	Vector2i(8, 3), Vector2i(13, 3), Vector2i(11, 8), Vector2i(14, 11),
]
const HIGH_GROUND_RANGE_BONUS := 0.6      # 高地机枪/塔射程 +0.6 格
const HIGH_GROUND_SPLASH_BONUS := 0.25    # 高地重炮爆炸半径 +0.25 格
# 视线遮挡：完整高墙（玩家战术墙）阻挡机枪直射；低矮掩体不阻挡
const LOS_BLOCK_TACTICAL_WALL := true
const LOS_BLOCK_STATIC_OBSTACLE := false  # 低矮掩体不完全阻挡

# ---------------- 炮塔 ----------------
const TOWERS := {
	"minigun": {
		"name": "机枪塔", "cost": 100, "range": 4.5, "damage": 5.0,
		"interval": 0.25, "projectile_speed": 24.0, "splash": 0.0, "slow": 0.0,
		"color": "orange", "role": "高速单体",
	},
	"cannon": {
		"name": "重炮塔", "cost": 150, "range": 6.0, "damage": 28.0,
		"interval": 2.0, "projectile_speed": 13.0, "splash": 1.4, "slow": 0.0,
		"color": "cannon", "role": "范围爆炸",
	},
	"tesla": {
		"name": "电磁塔", "cost": 120, "range": 4.0, "damage": 3.0,
		"interval": 0.8, "projectile_speed": 0.0, "splash": 0.0, "slow": 0.35,
		"slow_duration": 1.5, "color": "cyan", "role": "减速控场",
	},
}

const UPGRADE_COSTS := [90, 150]
const UPGRADE_DAMAGE_MULT := [1.0, 1.45, 2.0]
const UPGRADE_RATE_MULT := [1.0, 1.20, 1.45]
const SELL_RATIO := 0.6

# ---------------- 敌人 ----------------
# armor：伤害减免比例（0.35 = 只吃 65% 伤害），让"高频小伤害"塔在后期变弱
# gap：出兵间隔（秒），从波次编成里挪到敌人配置，避免主逻辑写死类型分支
const ENEMIES := {
	"scout": {
		"name": "侦察机械虫", "hp": 40.0, "speed": 2.4, "reward": 10, "core_damage": 1,
		"radius": 0.32, "bar_y": 0.78, "armor": 0.0, "gap": 0.72, "boss": false,
	},
	"swarm": {
		"name": "蜂群无人机", "hp": 20.0, "speed": 3.4, "reward": 6, "core_damage": 1,
		"radius": 0.26, "bar_y": 0.68, "armor": 0.0, "gap": 0.42, "boss": false,
	},
	"mech": {
		"name": "重装机甲", "hp": 150.0, "speed": 1.1, "reward": 25, "core_damage": 2,
		"radius": 0.48, "bar_y": 1.80, "armor": 0.0, "gap": 1.35, "boss": false,
	},
	"shield": {
		"name": "护盾机兵", "hp": 280.0, "speed": 0.95, "reward": 40, "core_damage": 2,
		"radius": 0.52, "bar_y": 1.80, "armor": 0.35, "gap": 1.60, "boss": false,
	},
	"boss": {
		"name": "攻城核心原型", "hp": 1200.0, "speed": 0.62, "reward": 180, "core_damage": 5,
		"radius": 0.78, "bar_y": 2.95, "armor": 0.25, "gap": 2.60, "boss": true,
	},
}

# ---------------- 波次 ----------------
# 16 波：1-3 教学（侦察虫/机甲）→ 4-7 蜂群与护盾机兵混编 → 8-12 强攻/BOSS
#        → 13-15 重甲车轮战 → 16 双 BOSS 终局
const WAVES := [
	[{"type": "scout", "count": 8}],
	[{"type": "scout", "count": 8}, {"type": "mech", "count": 2}],
	[{"type": "scout", "count": 10}, {"type": "mech", "count": 4}],
	[{"type": "scout", "count": 8}, {"type": "swarm", "count": 10}],
	[{"type": "swarm", "count": 8}, {"type": "mech", "count": 6}],
	[{"type": "scout", "count": 12}, {"type": "shield", "count": 4}],
	[{"type": "swarm", "count": 12}, {"type": "mech", "count": 8}, {"type": "shield", "count": 2}],
	[{"type": "swarm", "count": 14}, {"type": "shield", "count": 4}, {"type": "boss", "count": 1}],
	[{"type": "scout", "count": 14}, {"type": "mech", "count": 8}, {"type": "shield", "count": 4}],
	[{"type": "swarm", "count": 16}, {"type": "shield", "count": 6}],
	[{"type": "swarm", "count": 6}, {"type": "shield", "count": 8}, {"type": "boss", "count": 1}],
	[{"type": "swarm", "count": 20}, {"type": "shield", "count": 8}, {"type": "boss", "count": 2}],
	[{"type": "mech", "count": 12}, {"type": "swarm", "count": 22}, {"type": "shield", "count": 4}],
	[{"type": "scout", "count": 12}, {"type": "swarm", "count": 14}, {"type": "shield", "count": 10}],
	[{"type": "swarm", "count": 20}, {"type": "shield", "count": 10}, {"type": "boss", "count": 1}],
	[{"type": "swarm", "count": 24}, {"type": "shield", "count": 12}, {"type": "mech", "count": 4}, {"type": "boss", "count": 2}],
]
const PREP_TIME := 12.0
# 演练与完整战役的前五波继续使用基准奖励。
const WAVE_CLEAR_BONUS_BASE := 40
const WAVE_CLEAR_BONUS_STEP := 10
# 波次 -> [击杀赏金倍率, 固定清波奖励]。
const CAMPAIGN_REWARDS := {
	6: [0.80, 80], 7: [0.65, 65], 8: [0.55, 55], 9: [0.47, 45], 10: [0.45, 35],
	11: [0.41, 25], 12: [0.38, 20], 13: [0.35, 15], 14: [0.34, 10], 15: [0.32, 5],
	16: [0.32, 0],
}
const CAMPAIGN_SPAWN_GAPS := {10: 0.92, 11: 0.90, 12: 0.84, 13: 0.76, 14: 0.80, 15: 0.76, 16: 0.72}

static func wave_bounty_scale(wave: int, wave_limit: int) -> float:
	return float(CAMPAIGN_REWARDS[wave][0]) if wave_limit == WAVES.size() and CAMPAIGN_REWARDS.has(wave) else 1.0

static func wave_clear_reward(wave: int, wave_limit: int) -> int:
	if wave >= wave_limit:
		return 0
	if wave_limit == WAVES.size() and CAMPAIGN_REWARDS.has(wave):
		return int(CAMPAIGN_REWARDS[wave][1])
	return WAVE_CLEAR_BONUS_BASE + WAVE_CLEAR_BONUS_STEP * wave

# ---------------- 资源 ----------------
const START_GOLD := 300
const CORE_HP := 10

# ---------------- 配色 ----------------
const C_INDUSTRIAL := Color(0.30, 0.33, 0.36)
const C_INDUSTRIAL_DARK := Color(0.16, 0.18, 0.21)
const C_INDUSTRIAL_LIGHT := Color(0.48, 0.51, 0.54)
const C_ORANGE := Color(0.95, 0.48, 0.12)
const C_ORANGE_DARK := Color(0.62, 0.26, 0.08)
const C_CYAN := Color(0.16, 0.85, 0.92)
const C_CYAN_DARK := Color(0.05, 0.38, 0.48)
const C_GREEN := Color(0.42, 0.62, 0.26)
const C_YELLOW := Color(0.98, 0.78, 0.20)
const C_RED := Color(0.88, 0.16, 0.14)
const C_ROAD := Color(0.34, 0.35, 0.37)
const C_GROUND := Color(0.28, 0.29, 0.30)
const C_STONE := Color(0.44, 0.43, 0.41)
const C_AUTUMN := Color(0.92, 0.55, 0.10)
