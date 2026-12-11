extends RefCounted
class_name DetourBoosts
# ============================================================

const WAR_BOND_GRANT := 80
const WAR_BOND_BOUNTY_SCALE := 0.80
const WAR_BOND_WAVES := 2
# 波间强化的数据和确定性轮转。购买次数和效果由 DetourMain 管理。
# ============================================================

const CARDS := {
	"overclock": {"name": "超频协议", "tag": "火力", "cost": 120,
		"desc": "下一波全塔伤害 +15%"},
	"reach": {"name": "延伸炮管", "tag": "火力", "cost": 90, "limit": 1,
		"desc": "本局全塔射程 +0.4 格 · 限 1 次"},
	"field_repair": {"name": "现场维修", "tag": "防护", "cost": 80, "limit": 2,
		"desc": "修复 2 点核心生命 · 本局限 2 次"},
	"shield": {"name": "应急力场", "tag": "防护", "cost": 130,
		"desc": "下一波抵消 1 次核心伤害"},
	"war_bond": {"name": "战争债券", "tag": "经济", "cost": 0, "limit": 1,
		"desc": "+80 金、接下来两波击杀收益 -20% · 限 1 次"},
	"heavy_splash": {"name": "增幅装药", "tag": "火力", "cost": 110, "limit": 1,
		"desc": "本局重炮溅射 +0.4 格 · 限 1 次"},
	"cryo": {"name": "低温弹头", "tag": "控场", "cost": 90, "limit": 1,
		"desc": "本局电磁减速 45% / 1.9 秒 · 限 1 次"},
}

const POOL: Array[String] = [
	"overclock", "reach", "field_repair", "war_bond", "heavy_splash", "cryo", "shield",
]

## 按波次固定轮转，跳过不可选的卡，最多补齐三个位置。
static func choices_for(wave: int, unavailable: Array[String] = []) -> Array[String]:
	var start := (maxi(0, wave - 1) * 3) % POOL.size()
	var out: Array[String] = []
	for i in range(POOL.size()):
		var id := POOL[(start + i * 3) % POOL.size()]
		if id not in unavailable:
			out.append(id)
			if out.size() == 3:
				break
	return out

static func card(id: String) -> Dictionary:
	return CARDS.get(id, {})
