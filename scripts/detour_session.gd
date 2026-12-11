extends Node
## V0.7 会话设置：由主菜单写入，战斗场景读取；不修改 DetourConfig 的原始平衡表。
## 用 autoload 而不是 static 全局，避免无头测试与正式游戏之间残留状态。

signal mode_changed(mode: String)

const MODE_STANDARD := "standard"
const MODE_DRILL := "drill"
const MODE_SIEGE := "siege"

const MODES: Dictionary = {
	MODE_STANDARD: {
		"name": "标准防线",
		"tag": "STANDARD",
		"desc": "16 波完整流程，初始 300 金，适合首次通关。",
		"start_gold": 300,
		"core_hp": 10,
		"wave_limit": 16,
		"prep_time": 12.0,
		"hp_scale": 1.0,
		"speed_scale": 1.0,
		"reward_scale": 1.0,
	},
	MODE_DRILL: {
		"name": "速战演练",
		"tag": "DRILL",
		"desc": "前 8 波，初始 420 金，准备 8 秒，适合试塔。",
		"start_gold": 420,
		"core_hp": 10,
		"wave_limit": 8,
		"prep_time": 8.0,
		"hp_scale": 1.0,
		"speed_scale": 1.0,
		"reward_scale": 1.0,
	},
	MODE_SIEGE: {
		"name": "高压围攻",
		"tag": "SIEGE",
		"desc": "16 波，初始 260 金。后期敌人行军更快，装甲与蜂群密集混编。",
		"start_gold": 260,
		"core_hp": 8,
		"wave_limit": 16,
		"prep_time": 10.0,
		"hp_scale": 1.25,
		"opening_hp_scales": [1.08, 1.12, 1.18],
		"late_gap_scale": 0.70,
		"late_reward_scale": 0.82,
		"late_speed_scale": 1.28,
		"final_speed_scale": 1.42,
		"mixed_boss_from_wave": 12,
		"extra_enemies": {
			8: {"swarm": 8, "shield": 3},
			11: {"swarm": 10, "shield": 4},
			13: {"swarm": 10, "shield": 4},
			15: {"swarm": 12, "shield": 4},
			16: {"swarm": 12, "shield": 4, "mech": 2},
		},
		"speed_scale": 1.0,
		"reward_scale": 1.15,
	},
}

var mode: String = MODE_STANDARD
var best_wave: Dictionary = {}
var last_result: Dictionary = {}

func _ready() -> void:
	_load_records()

func select_mode(value: String) -> void:
	if not MODES.has(value):
		return
	mode = value
	mode_changed.emit(mode)

func config() -> Dictionary:
	return config_for(mode)

func config_for(value: String) -> Dictionary:
	return MODES.get(value, MODES[MODE_STANDARD])

func display_name() -> String:
	return String(config().get("name", "标准防线"))

func wave_limit() -> int:
	return int(config().get("wave_limit", 16))

func record_result(victory: bool, wave: int, kills: int) -> void:
	var key := mode
	var old: int = int(best_wave.get(key, 0))
	if wave > old:
		best_wave[key] = wave
	last_result = {"mode": key, "victory": victory, "wave": wave, "kills": kills}
	_save_records()

func best_for(value: String) -> int:
	return int(best_wave.get(value, 0))

func _save_records() -> void:
	var f := ConfigFile.new()
	for k in best_wave:
		f.set_value("best", k, int(best_wave[k]))
	f.save("user://detour_records.cfg")

func _load_records() -> void:
	var f := ConfigFile.new()
	if f.load("user://detour_records.cfg") != OK:
		return
	if not f.has_section("best"):
		return
	for k in f.get_section_keys("best"):
		best_wave[k] = int(f.get_value("best", k, 0))
