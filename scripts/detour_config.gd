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
#  动态改道地形（V0.4）
#  寻路只读「可通行性」；拆废墟开门 / 建墙封路都只改地形数据，
#  视觉层订阅变更事件，三条链路互不耦合。
# ============================================================
enum CellType { GROUND, ROAD, PAD, OBSTACLE, RUBBLE, WALL, ENTRY, CORE }

const ENTRY_CELL := Vector2i(0, 7)
const GOAL_CELL := Vector2i(19, 7)

# 横廊「横向捷径」：只开放 y = 7 一线，避免寻路直接对角穿越整张地图
const CORRIDOR_CELLS := [
	Vector2i(4, 7), Vector2i(5, 7), Vector2i(7, 7),
	Vector2i(9, 7), Vector2i(10, 7), Vector2i(12, 7),
]
# 横廊上的两处废墟：拆除后才并入可通行区域（(16,11) 是纯经济点，不要放进来）
const CORRIDOR_DOOR_CELLS := [
	Vector2i(6, 7), Vector2i(11, 7),
]

# 候选墙体位置：均为当前路线上的直道非拐点格，封堵后仍可靠横廊绕行
const TACTICAL_WALL_CELLS := [
	Vector2i(3, 4), Vector2i(3, 5), Vector2i(3, 6),
	Vector2i(8, 6), Vector2i(8, 8), Vector2i(8, 9),
	Vector2i(13, 6), Vector2i(13, 8), Vector2i(13, 9),
	Vector2i(18, 6),
]
# 横廊格同样允许封堵（拆开废墟后再封一段，可把敌人推回长路线）
const CORRIDOR_WALL_CELLS := [
	Vector2i(4, 7), Vector2i(5, 7), Vector2i(7, 7),
	Vector2i(9, 7), Vector2i(10, 7), Vector2i(12, 7),
]

const WALL_COST := 30
const WALL_LIMIT := 4
const RUBBLE_REWARD := 20

# 原始路线展开成逐格序列（38 格）。PATH_CELLS 是折点，这里缓存展开结果。
static var _path_full_cache: Array[Vector2i] = []

static func path_full_cells() -> Array[Vector2i]:
	if _path_full_cache.is_empty():
		for i in range(PATH_CELLS.size() - 1):
			var a: Vector2i = PATH_CELLS[i]
			var b: Vector2i = PATH_CELLS[i + 1]
			var step := Vector2i(signi(b.x - a.x), signi(b.y - a.y))
			# 段起点只在第一次加入：折点会被相邻两段共用，不能重复计入
			if not _path_full_cache.has(a):
				_path_full_cache.append(a)
			var c := a
			while c != b:
				c += step
				_path_full_cache.append(c)
	return _path_full_cache

static func is_original_road(cell: Vector2i) -> bool:
	return path_full_cells().has(cell)

static func is_corridor(cell: Vector2i) -> bool:
	return CORRIDOR_CELLS.has(cell) or CORRIDOR_DOOR_CELLS.has(cell)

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
# armor：伤害减免比例（0.35 = 只吃 65% 伤害），用来让"高频小伤害"塔在后期变弱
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
