extends RefCounted
class_name DetourConfig

# ---------------- 地图 ----------------
const GRID_W := 20
const GRID_H := 14
const CELL := 1.0
const ROAD_WIDTH := 1.2
const GROUND_Y := 0.0
const ROAD_Y := 0.08

# 网格坐标 -> 世界坐标（左上为原点，X 向右，Y 向下）
static func grid_to_world(gx: float, gy: float, y: float = 0.0) -> Vector3:
	return Vector3((gx - (GRID_W - 1) * 0.5) * CELL, y, (gy - (GRID_H - 1) * 0.5) * CELL)

# ---------------- 路径 ----------------
const PATH_CELLS := [
	Vector2i(0, 7), Vector2i(3, 7), Vector2i(3, 3), Vector2i(8, 3),
	Vector2i(8, 10), Vector2i(13, 10), Vector2i(13, 5), Vector2i(18, 5),
	Vector2i(18, 7), Vector2i(19, 7),
]

# ---------------- 建造位 ----------------
const BUILD_CELLS := [
	Vector2i(1, 5), Vector2i(1, 10), Vector2i(5, 1), Vector2i(6, 5), Vector2i(6, 12),
	Vector2i(10, 1), Vector2i(10, 12), Vector2i(15, 3), Vector2i(15, 8), Vector2i(17, 10),
]

# ---------------- 可破坏废墟 ----------------
const RUBBLE_CELLS := [
	Vector2i(6, 7), Vector2i(11, 7), Vector2i(16, 11),
]

# ============================================================
# V0.4 动态地形改造参数（集中配置，不与战斗数值混合）
# ============================================================
# 中央横廊：仅这些格子可在对应废墟拆除后变为可通行；其余装饰地面永不开放
const CORRIDOR_LEFT_CELLS := [
	Vector2i(4, 7), Vector2i(5, 7), Vector2i(6, 7), Vector2i(7, 7),
]
const CORRIDOR_RIGHT_CELLS := [
	Vector2i(9, 7), Vector2i(10, 7), Vector2i(11, 7), Vector2i(12, 7),
]
# 第三处废墟独立小通道（拆除后不改变主路线，纯经济点）
const CORRIDOR_SIDE_CELLS := [Vector2i(16, 11)]

# 指定战术墙位：原路径直道 + 横廊格（横廊需先拆废墟开放后才能建墙）
const TACTICAL_WALL_CELLS := [
	Vector2i(3, 4), Vector2i(3, 5), Vector2i(3, 6),
	Vector2i(8, 6), Vector2i(8, 8), Vector2i(8, 9),
	Vector2i(13, 6), Vector2i(13, 8), Vector2i(13, 9),
	Vector2i(18, 6),
	Vector2i(4, 7), Vector2i(5, 7), Vector2i(7, 7),
	Vector2i(9, 7), Vector2i(10, 7), Vector2i(12, 7),
]

# 固定障碍（设施/集装箱/管道/围栏/机械/残骸/树木/岩石，不含边界墙）
const STATIC_OBSTACLE_CELLS := [
	Vector2i(2, 1), Vector2i(16, 1), Vector2i(3, 12),
	Vector2i(4, 0), Vector2i(13, 0), Vector2i(7, 13), Vector2i(14, 13),
	Vector2i(11, 1), Vector2i(6, 13), Vector2i(18, 11),
	Vector2i(9, 3), Vector2i(15, 11),
	Vector2i(7, 11), Vector2i(11, 2), Vector2i(16, 9),
	Vector2i(0, 2), Vector2i(0, 9), Vector2i(5, 13), Vector2i(11, 13),
	Vector2i(18, 1), Vector2i(19, 10), Vector2i(19, 3), Vector2i(8, 0),
	Vector2i(12, 0), Vector2i(1, 6), Vector2i(17, 6),
	Vector2i(2, 8), Vector2i(5, 10), Vector2i(12, 12), Vector2i(18, 3),
	Vector2i(10, 4), Vector2i(15, 6), Vector2i(4, 6), Vector2i(17, 8),
]

const WALL_COST := 30
const WALL_LIMIT := 4
const RUBBLE_REWARD := 20
const ENTRY_CELL := Vector2i(0, 7)
const CORE_CELL := Vector2i(19, 7)
const BLOCKED_WALL_TEXT := "无法建造：敌人通道被完全阻断"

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
		"radius": 0.48, "bar_y": 1.05, "armor": 0.0, "gap": 1.35, "boss": false,
	},
	"shield": {
		"name": "护盾机兵", "hp": 280.0, "speed": 0.95, "reward": 40, "core_damage": 2,
		"radius": 0.52, "bar_y": 1.05, "armor": 0.35, "gap": 1.60, "boss": false,
	},
	"boss": {
		"name": "攻城核心原型", "hp": 1200.0, "speed": 0.62, "reward": 180, "core_damage": 5,
		"radius": 0.78, "bar_y": 1.75, "armor": 0.25, "gap": 2.60, "boss": true,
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
	[{"type": "shield", "count": 8}, {"type": "boss", "count": 1}],
	[{"type": "swarm", "count": 18}, {"type": "shield", "count": 6}, {"type": "boss", "count": 2}],
	[{"type": "mech", "count": 12}, {"type": "swarm", "count": 16}],
	[{"type": "scout", "count": 16}, {"type": "shield", "count": 8}],
	[{"type": "swarm", "count": 16}, {"type": "shield", "count": 8}, {"type": "boss", "count": 1}],
	[{"type": "swarm", "count": 20}, {"type": "shield", "count": 10}, {"type": "boss", "count": 2}],
]
const PREP_TIME := 12.0
# 每波通关奖励：基础 40 + 波次序号 × 10（后期需要更多金币撑住塔的数量）
const WAVE_CLEAR_BONUS_BASE := 40
const WAVE_CLEAR_BONUS_STEP := 10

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
