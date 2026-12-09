extends SceneTree
# V1.0 波间强化验收：抽卡确定性、金币消费、跳过、提前开波奖励、
# 效果结算与塔运行状态同步。无头运行，不评估视觉。

const BOOSTS = preload("res://scripts/detour_boosts.gd")

var _errors: Array[String] = []
var _pass := 0

func _initialize() -> void:
	await _run_all()
	quit(1 if _errors.size() > 0 else 0)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _run_all() -> void:
	print("=== DETOUR V1.0 BOOST AUDIT ===")
	var w1 := BOOSTS.choices_for(1)
	var w2 := BOOSTS.choices_for(2)
	ok(w1.size() == 3 and w2.size() == 3, "each wave offers three cards")
	var uniq: Dictionary = {}
	for id in w1:
		uniq[id] = true
	ok(uniq.size() == 3, "cards in one offer are distinct", "%s" % [w1])
	ok(BOOSTS.choices_for(1) == w1 and w1 != w2, "offer is deterministic and rotates")
	for id in w1:
		ok(BOOSTS.card(id).has("cost") and BOOSTS.card(id).has("desc"),
		   "card %s is well formed" % id)

	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var m := current_scene
	ok(m != null, "battle scene loaded")
	if m == null:
		_report()
		return

	ok(m.is_boost_pending(), "boost offer opens at run start")
	ok(m.ui.boost_panel_visible(), "boost panel visible while choosing")
	var gold0 := int(m.gold)
	m.call("_skip_boost")
	ok(not m.is_boost_pending() and not m.ui.boost_panel_visible(),
	   "skip closes the offer")
	ok(int(m.gold) == gold0, "skip costs no gold", "%d" % m.gold)
	ok(int(m.boosts_taken) == 0, "skip applies no boost")

	# 金币不足：卡仍展示但不能消费，状态不变。
	m.set("gold", 0)
	m.call("_offer_boosts")
	var offered: Array[String] = m.current_boost_choices()
	m.call("_choose_boost", offered[0])
	ok(int(m.gold) == 0 and int(m.boosts_taken) == 0,
	   "unaffordable card is rejected")
	m.call("_skip_boost")

	# 非本轮发牌的卡不能被选择。
	m.set("gold", 1000)
	m.call("_offer_boosts")
	var before := int(m.gold)
	m.call("_choose_boost", "cryo" if not m.current_boost_choices().has("cryo") else "rapid")
	ok(int(m.gold) == before, "unoffered card cannot be chosen")

	# 选卡：扣钱、计数、效果写入、面板关闭。
	m.call("_choose_boost", "overclock" if m.current_boost_choices().has("overclock") else m.current_boost_choices()[0])
	ok(int(m.boosts_taken) == 1, "chosen card recorded")
	ok(int(m.gold) < before, "chosen card consumes gold", "%d -> %d" % [before, m.gold])
	ok(not m.is_boost_pending(), "choice closes the offer")
	ok(float(m.boost_mods.get("damage_mult", 1.0)) > 1.0,
	   "damage boost applied", "%.3f" % float(m.boost_mods.get("damage_mult", 1.0)))

	# 新塔继承运行时修正。
	m.set("gold", 2000)
	m.call("_on_build_choice", "minigun", 0)
	var t = m.towers.get(0)
	ok(t != null, "tower built after boost")
	if t != null:
		ok(is_equal_approx(float(t.run_damage_mult),
		   float(m.boost_mods.get("damage_mult", 1.0))),
		   "new tower inherits run modifiers", "%.3f" % float(t.run_damage_mult))

	# 提前开波奖励：按剩余准备时间给金币，普通 _start_wave 不给。
	if m.is_boost_pending():
		m.call("_skip_boost")
	m.set("prep_timer", 8.0)
	var g_before := int(m.gold)
	m.call("_on_wave_start_requested")
	var gained := int(m.gold) - g_before
	ok(gained > 0 and gained <= 24, "early wave grants capped gold", "+%d" % gained)
	ok(int(m.early_bonus_total) == gained, "early bonus tracked")
	ok(int(m.wave_index) == 1, "early wave actually started")
	var g2 := int(m.gold)
	m.set("wave_index", 1)
	m.call("_start_wave")
	ok(int(m.gold) == g2, "direct wave start grants no bonus")

	# 波末：发下一轮牌，并继承准备时间加成。
	m.call("_apply_boost", "extended_prep")
	m.set("wave_active", true)
	m.call("_finish_wave")
	ok(m.is_boost_pending(), "new offer appears after wave clear")
	ok(m.ui.boost_panel_visible(), "panel reopens after wave clear")
	ok(m.prep_timer >= 12.0 + 3.0 - 0.01,
	   "prep extension applies to next wave", "%.1fs" % m.prep_timer)

	# 防护与经济效果。
	m.set("shield_charges", 0)
	m.call("_apply_boost", "shield")
	ok(int(m.shield_charges) == 2, "shield charges granted")
	var im := float(m.income_mult)
	m.call("_apply_boost", "bounty")
	ok(float(m.income_mult) > im, "income boost applied", "%.2f" % m.income_mult)

	_report()

func _report() -> void:
	print("--- SUMMARY ---")
	print("PASS: %d" % _pass)
	print("FAIL: %d" % _errors.size())
	print("=== END ===")
