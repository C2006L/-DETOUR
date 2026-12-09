extends RefCounted
class_name DetourBoosts
# ============================================================
# V1.0 波间强化：每波准备期给三选一，金币作为消费出口。
# 纯数据 + 确定性抽卡，不持有运行时状态；效果由 detour_main.gd 结算。
# 默认不选择（跳过）时所有数值与 V0.9 完全一致。
# ============================================================

const CARDS := {
	"overclock": {"name": "超频协议", "tag": "火力", "cost": 120,
		"desc": "全部炮塔伤害 +15%，可叠加"},
	"rapid": {"name": "快速装填", "tag": "火力", "cost": 110,
		"desc": "全部炮塔射速 +12%，可叠加"},
	"reach": {"name": "延伸炮管", "tag": "火力", "cost": 90,
		"desc": "全部炮塔射程 +0.4 格，可叠加"},
	"bounty": {"name": "悬赏协议", "tag": "经济", "cost": 100,
		"desc": "击杀收益 +25%，可叠加"},
	"field_repair": {"name": "现场维修", "tag": "防护", "cost": 80,
		"desc": "立即修复核心 2 点，不超过上限"},
	"shield": {"name": "应急力场", "tag": "防护", "cost": 130,
		"desc": "接下来 2 次核心受击完全免疫"},
	"extended_prep": {"name": "延长准备", "tag": "节奏", "cost": 60,
		"desc": "之后每波准备时间 +3 秒，可叠加"},
	"war_bond": {"name": "战争债券", "tag": "经济", "cost": 0,
		"desc": "立即获得 80 金，但本局击杀收益 -10%"},
	"heavy_splash": {"name": "增幅装药", "tag": "火力", "cost": 110,
		"desc": "重炮爆炸半径 +0.4 格，可叠加"},
	"cryo": {"name": "低温弹头", "tag": "控场", "cost": 90,
		"desc": "电磁塔减速 +0.1、持续 +0.4 秒，可叠加"},
}

const POOL: Array[String] = [
	"overclock", "rapid", "reach", "bounty", "field_repair",
	"shield", "extended_prep", "war_bond", "heavy_splash", "cryo",
]

## 每波 3 张，按波次做固定轮转：可复现、无随机种子、便于自动化测试。
static func choices_for(wave: int) -> Array[String]:
	var start := (maxi(0, wave - 1) * 3) % POOL.size()
	var out: Array[String] = []
	for offset in [0, 3, 6]:
		out.append(POOL[(start + offset) % POOL.size()])
	return out

static func card(id: String) -> Dictionary:
	return CARDS.get(id, {})
