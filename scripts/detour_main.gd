extends Node3D
class_name DetourMain

const C = preload("res://scripts/detour_config.gd")
const BOOSTS = preload("res://scripts/detour_boosts.gd")

var world: DetourWorld
var path_manager: PathManager
var ui: DetourUI
# V0.6.1 基地守护者：纯视觉，单一实例，不参与战斗/寻路/拾取。
var guardian: HazardGuardian = null

var gold: int = C.START_GOLD
var core_hp: int = C.CORE_HP
var core_hp_max: int = C.CORE_HP
var wave_index: int = 0
var wave_limit: int = C.WAVES.size()
var session: Node = null
var wave_active: bool = false
var game_over: bool = false
var prep_timer: float = C.PREP_TIME
var _base_prep_time: float = C.PREP_TIME
var _spawn_gap_scale: float = 1.0

# V1.0 波间强化：运行时修正只作用于本局，跳过时保持 V0.9 原始数值。
var boost_mods: Dictionary = {}
var income_mult: float = 1.0
var _bond_waves_remaining: int = 0
var shield_charges: int = 0
var early_bonus_total: int = 0
var boosts_taken: int = 0
var _boost_ids: Array[String] = []
var _boost_purchases: Dictionary = {}
var _boost_pending: bool = false

var enemies: Array[DetourEnemy] = []
var towers: Dictionary = {}
var spawn_queue: Array[String] = []
var spawn_timer: float = 0.0

var paused: bool = false
var speed_scale: float = 1.0
var _kills: int = 0
var leaked: int = 0  # V0.4.2 经济试玩：抵达核心的敌人数量
var _elapsed: float = 0.0
var _core_pulse: float = 0.0
var _hover_rubble: Node3D = null
var range_ring: MeshInstance3D = null  # 选中炮塔时常驻显示真实射程圈
var _range_ring_mat: StandardMaterial3D = null

# 建造模式：半透明炮塔预览 + 射程环（只跟随鼠标悬停的合法平台）
var build_preview: Node3D = null
var build_preview_ring: MeshInstance3D = null
var build_preview_mat: StandardMaterial3D = null
var _preview_type: String = ""
var _preview_slot: int = -1
# V0.4.5：建造确认后的覆盖缓存，供 HUD/测试查询"确认后覆盖数据正确刷新"
var coverage_cache: Dictionary = {}
var _wall_preview_paths: Dictionary = {}

# V0.4 地形改造状态机
enum TerrainMode { NONE, WALL, DEMOLISH }
var terrain_mode: int = TerrainMode.NONE
var terrain_op_cell: Vector2i = Vector2i(-1, -1)
var terrain_op_info: Dictionary = {}
var _terrain_hover_cell: Vector2i = Vector2i(-1, -1)
# ============================================================
# V0.5.2 hovered_cell / selected_cell 分离
# 旧实现只有 _terrain_hover_cell，且每帧在地形模式下重算：
# 鼠标一旦离开废墟格，_clear_terrain_hover_visuals() 会直接隐藏确认面板，
# 玩家根本无法把鼠标移到"确认拆除"按钮上。
# 现在 selected_cell 是独立、持久的选择状态：只有确认/取消/点空地/ESC
# 才会清除，鼠标移出目标不影响它。
# ============================================================
var selected_cell: Vector2i = Vector2i(-1, -1)
# V0.4.2 GUI 采集钩子：默认 -1 关闭；仅自动化截图时强制悬停格，玩家操作不受影响
var capture_hover_cell: Vector2i = Vector2i(-1, -1)

# ============================================================
# V0.8 触屏支持
# 触屏没有"悬停"也没有"右键"，所以：
#   1) 建造/拆废墟改成两段式——第一下只出预览与覆盖环，第二下才真正生效；
#   2) 长按 0.45s 代替 ESC / 右键取消当前模式；
#   3) 手指移动超过阈值视为拖动，不当作点击。
# 桌面鼠标路径完全不变（它本来就有悬停预览，点一下即生效）。
# ============================================================
const TOUCH_LONG_PRESS := 0.45   # 长按取消阈值（秒）
const TOUCH_TAP_SLOP := 24.0     # 手指抖动容差（设计分辨率像素）
const TOUCH_MOUSE_GUARD_MS := 80 # 触屏点击后短暂吞掉模拟鼠标事件

var _touch_index: int = -1
var _touch_start_pos: Vector2 = Vector2.ZERO
# 触屏最后落点：手指抬起后仍保留，让预览/悬停停在刚才点的位置（触屏没有悬停）
var _touch_pointer: Vector2 = Vector2.INF
var _touch_hold: float = 0.0
var _touch_drag: float = 0.0
var _touch_long_fired: bool = false
var _touch_tap_guard_msec: int = 0
var _tap_stage: Dictionary = {}
var _touch_device_cache: int = -1  # -1 未探测，0 非触屏，1 触屏

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	session = get_node_or_null("/root/DetourSession")
	_apply_session_config()
	boost_mods = {
		"damage_mult": 1.0, "range_bonus": 0.0,
		"splash_bonus": 0.0, "slow_bonus": 0.0, "slow_duration_bonus": 0.0,
	}
	path_manager = PathManager.new()
	path_manager.name = "PathManager"
	add_child(path_manager)
	path_manager.path_changed.connect(func() -> void: _wall_preview_paths.clear())

	world = DetourWorld.new()
	world.name = "World"
	add_child(world)
	# 暂停时冻结核心脉动/灯光动画：渲染照常，仅动画时间停止，恢复后无跳变
	world.process_mode = Node.PROCESS_MODE_PAUSABLE
	world.build(path_manager)

	# V0.6.1：基地守护者放在核心西北侧空地 (20,6)，避开全部建造平台、
	# 敌人三路线、静态障碍与核心视线；无碰撞体，不影响射线拾取与寻路。
	guardian = HazardGuardian.new()
	guardian.name = "HazardGuardian"
	world.world_root.add_child(guardian)
	guardian.position = C.grid_to_world(20, 6, 0.24)

	ui = DetourUI.new()
	ui.name = "UI"
	ui.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui)
	ui.build_choice.connect(_on_build_choice)
	ui.upgrade_requested.connect(_on_upgrade_requested)
	ui.sell_requested.connect(_on_sell_requested)
	ui.pause_toggled.connect(_on_pause_toggled)
	ui.speed_toggled.connect(_on_speed_toggled)
	ui.wave_start_requested.connect(_on_wave_start_requested)
	ui.restart_requested.connect(_on_restart)
	ui.terrain_mode_requested.connect(_on_terrain_mode_requested)
	# V0.5.2a 双向互斥的另一半：炮塔建造模式必须把地形模式关掉
	ui.build_mode_requested.connect(_on_build_mode_requested)
	ui.terrain_confirm_requested.connect(_on_terrain_confirm_requested)
	ui.terrain_cancel_requested.connect(_on_terrain_cancel_requested)
	ui.route_toggle_requested.connect(_on_route_toggle_requested)
	ui.menu_requested.connect(_on_menu_requested)
	ui.boost_chosen.connect(_choose_boost)
	ui.boost_skipped.connect(_skip_boost)
	# V0.9 P2：开局先进入准备期氛围曲，开波时再切 battle / boss。
	_audio_music("prep")
	_offer_boosts()
	_refresh_hud()
	_recompute_coverage_cache()
	_notify_platform_ready()

# V0.7：主菜单模式只覆盖开局资源/波数/敌人强度，不改 DetourConfig 基线表。
# 无头测试直接加载 main.tscn 时 session 仍是默认 standard，断言不受影响。
func _apply_session_config() -> void:
	if session == null:
		return
	if not session.has_method("config"):
		return
	var cfg: Dictionary = session.config()
	gold = int(cfg.get("start_gold", C.START_GOLD))
	core_hp_max = int(cfg.get("core_hp", C.CORE_HP))
	core_hp = core_hp_max
	_base_prep_time = float(cfg.get("prep_time", C.PREP_TIME))
	prep_timer = _base_prep_time
	wave_limit = clampi(int(cfg.get("wave_limit", C.WAVES.size())), 1, C.WAVES.size())

func _notify_platform_ready() -> void:
	if not OS.has_feature("web"):
		return
	var platform := get_node_or_null("/root/Zaohua")
	if platform == null or not platform.has_method("game_loaded"):
		return
	await get_tree().process_frame
	if is_instance_valid(platform):
		platform.game_loaded()

func _process(delta: float) -> void:
	# V0.8 触屏长按：暂停状态下也要能长按取消，所以放在最前面
	_tick_touch_hold(delta)
	# 预览属于规划反馈：暂停时也跟随鼠标更新，便于暂停状态下规划建造
	if not game_over:
		_update_build_preview()
		_update_terrain_preview()
		_update_tower_hover()
	else:
		_clear_tower_hover()
	if game_over or paused:
		return
	_elapsed += delta
	for e in enemies:
		if is_instance_valid(e):
			e.face_camera(world.main_camera)

	if not wave_active:
		# 强化面板打开时冻结准备倒计时，避免玩家还在选卡就被自动开波。
		if not _boost_pending:
			prep_timer -= delta
			if prep_timer <= 0.0:
				_start_wave()
	else:
		_tick_spawns(delta)
		if spawn_queue.is_empty() and enemies.is_empty():
			_finish_wave()

	_refresh_hud()
	_update_rubble_hover()
	_update_range_ring()

# ------------------------------------------------------------
# 悬停到可拆废墟时高亮警示标记，并在状态栏给出提示（纯视觉，不改数值）
func _update_rubble_hover() -> void:
	var ground := _screen_to_ground(_pointer_screen())
	var hit: Node3D = null
	# V0.5.2a：炮塔建造模式下不显示"可拆除废墟"高亮与提示。
	# 否则玩家在摆放炮塔时，鼠标扫过废墟会看到拆除提示，误以为两种模式同时生效。
	var build_active := ui.selected_build_type() != ""
	if ground != Vector3.INF and not build_active:
		hit = _rubble_near(ground)
	if hit != _hover_rubble:
		if is_instance_valid(_hover_rubble):
			_set_rubble_highlight(_hover_rubble, false)
		_hover_rubble = hit
		if is_instance_valid(hit):
			_set_rubble_highlight(hit, true)
	if terrain_mode == TerrainMode.NONE:
		# 非地形模式下保留旧提示；地形模式下由更详细的预览提示接管
		if is_instance_valid(hit):
			ui.set_status_override("可拆除废墟 · 点击选中（拆除 +%d 金）" % C.RUBBLE_REWARD)
		else:
			ui.clear_status_override()

func _set_rubble_highlight(node: Node3D, on: bool) -> void:
	var mark := node.get_node_or_null("Mark")
	if mark:
		mark.scale = Vector3.ONE * (1.45 if on else 1.0)
	# V0.5.2：hover 时亮黄方框整体轻微放大，俯视视角下比只放大菱形标记更醒目
	var frame := node.get_node_or_null("Frame")
	if frame:
		frame.scale = Vector3.ONE * (1.10 if on else 1.0)

# ------------------------------------------------------------
# 选中炮塔时显示真实射程圈（半透明环）。跟随 ui.selected_tower_slot：
# 打开炮塔菜单即显示，关闭或出售后自动隐藏。电磁塔借此明确 4.0 格真实范围。
func _update_range_ring() -> void:
	var show := ui.tower_menu != null and ui.tower_menu.visible and ui.selected_tower_slot >= 0
	var tw: DetourTower = null
	if show:
		tw = towers.get(ui.selected_tower_slot) as DetourTower
	if show and is_instance_valid(tw):
		if range_ring == null:
			range_ring = MeshInstance3D.new()
			range_ring.name = "RangeRing"
			var torus := TorusMesh.new()
			torus.inner_radius = 0.96
			torus.outer_radius = 1.0
			torus.rings = 48
			torus.ring_segments = 6
			range_ring.mesh = torus
			_range_ring_mat = StandardMaterial3D.new()
			_range_ring_mat.albedo_color = C.C_CYAN
			_range_ring_mat.emission_enabled = true
			_range_ring_mat.emission = C.C_CYAN
			_range_ring_mat.emission_energy_multiplier = 0.9
			range_ring.material_override = _range_ring_mat
			add_child(range_ring)
		range_ring.visible = true
		range_ring.global_position = tw.global_position + Vector3(0, 0.30, 0)
		range_ring.scale = Vector3.ONE * tw.range
	else:
		if is_instance_valid(range_ring):
			range_ring.visible = false

# ------------------------------------------------------------
func _tick_spawns(delta: float) -> void:
	if spawn_queue.is_empty():
		return
	spawn_timer -= delta
	if spawn_timer > 0.0:
		return
	var type: String = spawn_queue.pop_front()
	_spawn_enemy(type)
	spawn_timer = float(C.ENEMIES[type].get("gap", 1.0)) * _spawn_gap_scale

func _spawn_enemy(type: String) -> void:
	var enemy := DetourEnemy.new()
	add_child(enemy)
	# V0.5 分流：每个敌人按轮询选择一条当前可用分支，各走各的路线。
	# 中线只有 R1+R2 双拆后才进入候选，因此不会被最短路线独占。
	var route_key := path_manager.pick_route_for_spawn()
	var points: Array[Vector3] = path_manager.route_world_points(route_key)
	if points.is_empty():
		points = path_manager.get_points()  # 极端兜底
	enemy.setup(type, points, path_manager, route_key)
	_apply_difficulty_to_enemy(enemy)
	enemy.bounty_mult = _bounty_for_route(route_key)
	enemy.died.connect(_on_enemy_died)
	enemy.reached_core.connect(_on_enemy_reached_core)
	enemies.append(enemy)

# V1.1：路线赏金倍率。中线高风险高收益，北/南线按长度小幅补偿。
func _bounty_for_route(key: String) -> float:
	return float(C.ROUTE_BOUNTY.get(key, 1.0))

# 墙体导流奖金：已建墙把敌人赶到集中火力区，全员击杀赏金上浮（有上限）。
func _wall_bounty_mult() -> float:
	var n: int = int(path_manager.grid.wall_count())
	return 1.0 + minf(float(n) * float(C.WALL_BOUNTY_PER_WALL), float(C.WALL_BOUNTY_CAP))

func _apply_difficulty_to_enemy(enemy: DetourEnemy) -> void:
	if session == null or not session.has_method("config"):
		return
	var cfg: Dictionary = session.config()
	var hp_scale := float(cfg.get("hp_scale", 1.0))
	var opening: Array = cfg.get("opening_hp_scales", [])
	if wave_index >= 1 and wave_index <= opening.size():
		hp_scale = float(opening[wave_index - 1])
	var speed_scale := float(cfg.get("speed_scale", 1.0))
	var reward_scale := float(cfg.get("reward_scale", 1.0))
	if wave_index >= 8:
		reward_scale = float(cfg.get("late_reward_scale", reward_scale))
		speed_scale = float(cfg.get("late_speed_scale", speed_scale))
	if wave_index >= 13:
		speed_scale = float(cfg.get("final_speed_scale", speed_scale))
	if not is_equal_approx(hp_scale, 1.0):
		enemy.max_hp *= hp_scale
		enemy.hp = enemy.max_hp
	if not is_equal_approx(speed_scale, 1.0):
		enemy.move_speed *= speed_scale
	if not is_equal_approx(reward_scale, 1.0):
		enemy.reward = maxi(1, roundi(float(enemy.reward) * reward_scale))

func wave_groups(wave: int) -> Array:
	var groups: Array = C.WAVES[wave - 1]
	if session == null or not session.has_method("config"):
		return groups
	var extras: Dictionary = session.config().get("extra_enemies", {}).get(wave, {})
	if extras.is_empty():
		return groups
	groups = groups.duplicate(true)
	for group in groups:
		group["count"] += int(extras.get(group["type"], 0))
	return groups

func _start_wave() -> void:
	if wave_index >= wave_limit or game_over:
		return
	_dismiss_boost_panel()
	# V0.5：战斗期允许改道，开波仅清理未提交预览；地形工具保持可用。
	_cancel_terrain_mode()
	_discard_terrain_preview()
	_clear_tap_stage()
	wave_index += 1
	_spawn_gap_scale = float(C.CAMPAIGN_SPAWN_GAPS.get(wave_index, 1.0))
	if wave_index >= 8 and session != null and session.has_method("config"):
		_spawn_gap_scale *= float(session.config().get("late_gap_scale", 1.0))
	_audio_sfx("wave_start")
	wave_active = true
	spawn_queue.clear()
	var groups := wave_groups(wave_index)
	var max_count := 0
	for g in groups:
		max_count = maxi(max_count, int(g["count"]))
	for i in range(max_count):
		for g in groups:
			if i < int(g["count"]):
				spawn_queue.append(String(g["type"]))
	# BOSS 通常压轴。高压双 BOSS 波让其中一只带领中段部队，另一只仍压轴。
	var bosses: Array[String] = []
	for t in spawn_queue.duplicate():
		if bool(C.ENEMIES[t].get("boss", false)):
			bosses.append(t)
	var boss_count := bosses.size()
	for t in bosses:
		spawn_queue.erase(t)
	if bosses.size() > 1 and session != null and session.has_method("config"):
		var mixed_from := int(session.config().get("mixed_boss_from_wave", wave_limit + 1))
		if wave_index >= mixed_from:
			spawn_queue.insert(floori(spawn_queue.size() / 3.0), bosses.pop_front())
	spawn_queue.append_array(bosses)
	_audio_music("boss" if boss_count > 0 else "battle")
	if boss_count > 0:
		_audio_sfx("boss_warn")
		_show_toast("侦测到攻城核心信号 · 本波 BOSS ×%d" % boss_count)
	spawn_timer = 0.5

func _finish_wave() -> void:
	wave_active = false
	if wave_index >= wave_limit:
		_end_game(true)
	else:
		_clear_wave_boosts()
		prep_timer = _base_prep_time
		_audio_music("prep")
		ui.set_terrain_enabled(true)
		var bonus := C.wave_clear_reward(wave_index, wave_limit)
		gold += bonus
		_show_toast("第 %d 波结束 · 奖励 %d 金" % [wave_index, bonus])
		_offer_boosts()

func _on_wave_start_requested() -> void:
	if wave_active or game_over or wave_index >= wave_limit:
		return
	# 提前开波不再是纯亏：按剩余准备时间给金币，形成"少准备 vs 多赚钱"的取舍。
	if prep_timer > 0.5:
		var bonus := mini(roundi(prep_timer * 3.0), 24)
		gold += bonus
		early_bonus_total += bonus
		_show_toast("提前开波 · 奖励 %d 金（准备时间越短越多）" % bonus)
	_start_wave()

# ------------------------------------------------------------
# V1.0 波间强化：发牌 / 选择 / 跳过 / 效果结算。
# 抽卡按波次确定性轮转；跳过或不选时数值与 V0.9 完全一致。
# ------------------------------------------------------------
func _offer_boosts() -> void:
	if game_over or wave_index >= wave_limit or ui == null:
		return
	var unavailable: Array[String] = []
	for id in BOOSTS.POOL:
		if not _boost_available(id):
			unavailable.append(id)
	_boost_ids = BOOSTS.choices_for(wave_index + 1, unavailable)
	var cards: Array = []
	for id in _boost_ids:
		cards.append(BOOSTS.card(id))
	ui.show_boost_cards(cards, gold)
	_boost_pending = true

func current_boost_choices() -> Array[String]:
	return _boost_ids.duplicate()

func is_boost_pending() -> bool:
	return _boost_pending

func _dismiss_boost_panel() -> void:
	if ui != null:
		ui.hide_boost_cards()
	_boost_pending = false
	_boost_ids = []

func _skip_boost() -> void:
	if not _boost_pending:
		return
	_dismiss_boost_panel()
	_show_toast("已跳过本波强化")

func _choose_boost(id: String) -> void:
	if not _boost_pending or not _boost_ids.has(id) or not _boost_available(id):
		return
	var card: Dictionary = BOOSTS.card(id)
	var cost := int(card.get("cost", 0))
	if gold < cost:
		_audio_sfx("error")
		_show_toast("金币不足 · 需要 %d 金" % cost)
		return
	gold -= cost
	boosts_taken += 1
	_boost_purchases[id] = int(_boost_purchases.get(id, 0)) + 1
	_apply_boost(id)
	_dismiss_boost_panel()
	var receipt := "+80 金 · 接下来两波击杀收益 -20%" if id == "war_bond" else "-%d 金" % cost
	_show_toast("已启用「%s」 · %s" % [String(card.get("name", id)), receipt])
	_refresh_hud()

func _boost_available(id: String) -> bool:
	var limit := int(BOOSTS.card(id).get("limit", 0))
	return (limit == 0 or int(_boost_purchases.get(id, 0)) < limit) \
		and (id != "field_repair" or core_hp < core_hp_max)

func _apply_boost(id: String) -> void:
	match id:
		"overclock":
			boost_mods["damage_mult"] = 1.15
		"reach":
			boost_mods["range_bonus"] = 0.4
			_recompute_coverage_cache()
		"field_repair":
			core_hp = mini(core_hp + 2, core_hp_max)
		"shield":
			shield_charges = 1
		"war_bond":
			gold += BOOSTS.WAR_BOND_GRANT
			income_mult = BOOSTS.WAR_BOND_BOUNTY_SCALE
			_bond_waves_remaining = BOOSTS.WAR_BOND_WAVES
		"heavy_splash":
			boost_mods["splash_bonus"] = 0.4
		"cryo":
			boost_mods["slow_bonus"] = 0.1
			boost_mods["slow_duration_bonus"] = 0.4
	_apply_run_mods_to_towers()

func _clear_wave_boosts() -> void:
	_bond_waves_remaining = 0 if game_over else maxi(0, _bond_waves_remaining - 1)
	if _bond_waves_remaining == 0:
		income_mult = 1.0
	shield_charges = 0
	if float(boost_mods["damage_mult"]) != 1.0:
		boost_mods["damage_mult"] = 1.0
		_apply_run_mods_to_towers()

func _apply_run_mods_to_towers() -> void:
	for slot in towers:
		var t: DetourTower = towers[slot]
		if is_instance_valid(t):
			t.apply_run_mods(boost_mods)

# ------------------------------------------------------------
func _on_enemy_died(enemy: DetourEnemy) -> void:
	var bounty := enemy.bounty_mult * income_mult * _wall_bounty_mult() * C.wave_bounty_scale(wave_index, wave_limit)
	gold += maxi(1, roundi(float(enemy.reward) * bounty))
	_kills += 1
	_audio_sfx("enemy_die", 0.08)
	spawn_explosion(enemy.global_position, enemy.enemy_type == "mech" or enemy.is_boss)
	enemies.erase(enemy)
	enemy.queue_free()

func _on_enemy_reached_core(enemy: DetourEnemy) -> void:
	if shield_charges > 0:
		shield_charges -= 1
		_show_toast("应急力场抵消核心伤害 · 剩余 %d 次" % shield_charges)
		leaked += 1
		enemies.erase(enemy)
		enemy.queue_free()
		return
	core_hp -= enemy.core_damage
	_audio_sfx("core_hit")
	leaked += 1
	_core_pulse = 0.5
	if guardian != null and is_instance_valid(guardian):
		guardian.on_core_hit()
	spawn_explosion(enemy.global_position, false)
	enemies.erase(enemy)
	enemy.queue_free()
	if core_hp <= 0:
		core_hp = 0
		_end_game(false)

# ------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_audio_toggle_mute()
		return
	# V0.8 触屏：点按/长按由 ScreenTouch 统一处理，避免与模拟鼠标重复执行
	if event is InputEventScreenTouch:
		_handle_screen_touch(event)
		return
	if event is InputEventScreenDrag:
		if event.index == _touch_index:
			_touch_drag = maxf(_touch_drag, event.position.distance_to(_touch_start_pos))
			_touch_pointer = event.position
		return
	if event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		# 真鼠标接管：清掉触屏落点，否则预览会一直卡在上一次触摸的位置
		_touch_pointer = Vector2.INF
	if game_over:
		return
	if event is InputEventMouseButton and event.pressed:
		# 浏览器/手机上鼠标事件是从触摸模拟出来的，真正的逻辑走上面的 ScreenTouch
		if event.device == InputEvent.DEVICE_ID_EMULATION or _touch_index >= 0:
			return
		if Time.get_ticks_msec() < _touch_tap_guard_msec:
			return
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_cancel_terrain_mode()
			_cancel_build_mode()
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		# 用事件自带坐标，而不是视口鼠标位置：自动化注入与高 DPI 缩放下两者可能不一致
		var screen: Vector2 = event.position
		# V0.4.2: HUD/底栏/面板独占鼠标，点击不得穿透到地图
		if ui.is_point_over_ui(screen):
			return
		ui.hide_menus()
		var ground := _screen_to_ground(screen)
		if ground == Vector3.INF:
			return
		if terrain_mode != TerrainMode.NONE:
			_handle_terrain_click(ground)
			return
		_handle_world_click(ground, screen)
	if event is InputEventKey and event.pressed and not event.echo:
		# 数字键 1/2/3 与点击底部炮塔卡等价（进入对应建造模式）
		if event.keycode == KEY_1:
			ui.select_build_type("minigun")
			return
		elif event.keycode == KEY_2:
			ui.select_build_type("cannon")
			return
		elif event.keycode == KEY_3:
			ui.select_build_type("tesla")
			return
		elif event.keycode == KEY_ESCAPE:
			_cancel_terrain_mode()
			_cancel_build_mode()
			ui.hide_menus()
			return
		elif event.keycode == KEY_W:
			_on_terrain_mode_requested("wall")
			return
		elif event.keycode == KEY_D:
			_on_terrain_mode_requested("demolish")
			return
		elif event.keycode == KEY_R:
			_on_route_toggle_requested()
			return
		elif event.keycode == KEY_SPACE:
			ui._on_pause()

# ============================================================
# V0.8 触屏输入
# ============================================================
## 统一指针坐标：桌面=鼠标；触屏=手指按下位置，抬起后沿用最后落点。
## 所有"跟随指针"的预览与拾取都走这里，避免触屏时依赖浏览器模拟鼠标的时序。
func _pointer_screen() -> Vector2:
	if _touch_index >= 0:
		return _touch_pointer
	if _touch_pointer != Vector2.INF:
		return _touch_pointer
	return get_viewport().get_mouse_position()

## 指针是否压在需要独占输入的 UI 上
func _pointer_over_ui() -> bool:
	if ui == null:
		return false
	return ui.is_point_over_ui(_pointer_screen())

func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		if _touch_index >= 0:
			return  # 多指场景只跟踪第一根手指，后续手指忽略
		_touch_index = event.index
		_touch_start_pos = event.position
		_touch_pointer = event.position
		_touch_hold = 0.0
		_touch_drag = 0.0
		_touch_long_fired = false
		return
	if event.index != _touch_index:
		return
	var cancelled := _touch_long_fired or _touch_drag > TOUCH_TAP_SLOP
	_touch_pointer = event.position
	_touch_index = -1
	_touch_hold = 0.0
	_touch_long_fired = false
	if cancelled:
		return  # 长按已消费这次触摸，或判定为拖动
	_touch_tap_guard_msec = Time.get_ticks_msec() + TOUCH_MOUSE_GUARD_MS
	_handle_tap_at(event.position)

func _tick_touch_hold(delta: float) -> void:
	if _touch_index < 0 or _touch_long_fired:
		return
	_touch_hold += delta
	if _touch_hold >= TOUCH_LONG_PRESS:
		_touch_long_fired = true
		_on_touch_long_press()

func _on_touch_long_press() -> void:
	if game_over or _touch_drag > TOUCH_TAP_SLOP:
		return
	if ui == null or ui.is_point_over_ui(_touch_start_pos):
		return  # 长按按钮/面板不当作取消手势
	var had_mode := terrain_mode != TerrainMode.NONE or ui.selected_build_type() != ""
	_cancel_terrain_mode()
	_cancel_build_mode()
	ui.hide_menus()
	_clear_tap_stage()
	if had_mode:
		_show_toast("已退出当前模式 · 长按可随时取消")

## 触屏点击入口：与鼠标左键同路由，但建造/拆废墟需要二次确认。
func _handle_tap_at(screen: Vector2) -> void:
	if game_over:
		return
	if ui == null or ui.is_point_over_ui(screen):
		return
	ui.hide_menus()
	var ground := _screen_to_ground(screen)
	if ground == Vector3.INF:
		return
	if terrain_mode != TerrainMode.NONE:
		_handle_terrain_click(ground, true)
		return
	_handle_touch_world_tap(ground, screen)

func _handle_touch_world_tap(ground: Vector3, screen: Vector2) -> void:
	if terrain_mode != TerrainMode.NONE:
		return
	var build_type := ui.selected_build_type()
	# V0.9：与鼠标路径共用同一目标解析，平台优先，杜绝串选。
	var target := _resolve_click_target(ground, screen)
	var target_slot: int = int(target.get("slot", -1))
	var picked: DetourTower = target.get("tower") as DetourTower
	if build_type != "":
		if target_slot >= 0:
			if towers.has(target_slot):
				_clear_tap_stage()
				_show_toast("平台已被占用 · 已打开升级/出售面板")
				_show_tower_menu_at(towers[target_slot], screen)
				ui.clear_build_selection()
				_hide_build_preview()
				return
			var cost := int(C.TOWERS[build_type]["cost"])
			if gold < cost:
				_show_toast("金币不足 · %s 需要 %d 金" % [C.TOWERS[build_type]["name"], cost])
				return
			# 两段式：第一下只确认预览位置，第二下同一平台才真正扣钱建造
			if not _tap_stage_matches("build", target_slot, Vector2i.ZERO):
				_stage_tap("build", target_slot, Vector2i.ZERO)
				_update_build_preview()
				_show_toast("已预览 %s · 再点一次确认建造（%d 金）"
					% [C.TOWERS[build_type]["name"], cost])
				return
			_clear_tap_stage()
			_on_build_choice(build_type, target_slot)
			return
		if picked != null:
			_clear_tap_stage()
			_show_tower_menu_at(picked, screen)
			ui.clear_build_selection()
			_hide_build_preview()
			return
		_show_toast("请点选青蓝色建造平台 · 长按取消")
		return

	var tower: DetourTower = null
	if target_slot >= 0:
		if towers.has(target_slot):
			tower = towers[target_slot]
	else:
		tower = picked
	if tower != null:
		_clear_tap_stage()
		_show_tower_menu_at(tower, screen)
		return
	var rubble := _rubble_near(ground)
	if rubble != null:
		var cell := _world_to_cell(rubble.global_position)
		if path_manager.grid.can_clear_rubble(cell):
			if not _tap_stage_matches("rubble", -1, cell):
				_stage_tap("rubble", -1, cell)
				_show_toast("拆除废墟 · 再点一次确认（+%d 金）" % C.RUBBLE_REWARD)
				return
			_clear_tap_stage()
			_execute_terrain("clear_rubble", cell)
		else:
			_try_clear_rubble(rubble)
		return
	var pad_slot := _pad_near(ground)
	if pad_slot >= 0:
		_clear_tap_stage()
		ui.show_build_menu(screen, pad_slot)

func _stage_tap(kind: String, slot: int, cell: Vector2i) -> void:
	_tap_stage = {"kind": kind, "slot": slot, "cell": cell}

func _tap_stage_matches(kind: String, slot: int, cell: Vector2i) -> bool:
	if _tap_stage.is_empty():
		return false
	if String(_tap_stage.get("kind", "")) != kind:
		return false
	if int(_tap_stage.get("slot", -2)) != slot:
		return false
	return Vector2i(_tap_stage.get("cell", Vector2i(-9, -9))) == cell

func _clear_tap_stage() -> void:
	if not _tap_stage.is_empty():
		_tap_stage = {}

func _is_touch_device() -> bool:
	if _touch_device_cache < 0:
		_touch_device_cache = 1 if DisplayServer.is_touchscreen_available() else 0
	return _touch_device_cache == 1

## 取消提示文案：触屏设备上没有 ESC / 右键
func _cancel_hint() -> String:
	return "长按取消" if _is_touch_device() else "ESC / 右键取消"

# ============================================================
# V0.4.5 炮塔拾取：用独立碰撞层 8 的射线检测，命中拾取体后经 meta 回到塔。
# 射线从相机沿鼠标方向发出，命中整座可见模型（含炮管/顶部/装甲），
# 因此不再要求精确点击底座。最近命中优先，天然避免邻近塔误选。
# ============================================================
const PICK_COLLISION_MASK := 128  # 与 DetourTower.PICK_LAYER 对应

func _ray_pick_tower(screen: Vector2) -> DetourTower:
	var cam := world.main_camera
	if cam == null:
		return null
	var space := get_world_3d().direct_space_state
	if space == null:
		return null
	var from := cam.project_ray_origin(screen)
	var dir := cam.project_ray_normal(screen)
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * 200.0)
	query.collision_mask = PICK_COLLISION_MASK
	query.collide_with_bodies = false
	query.collide_with_areas = true
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return null
	var collider: Object = hit.get("collider")
	if collider is Area3D:
		var area := collider as Area3D
		if area.has_meta("tower_ref"):
			var tw = area.get_meta("tower_ref")
			if tw is DetourTower and is_instance_valid(tw):
				return tw
	return null

## V0.9 点击目标统一解析：部署点优先（与建造预览的 _pad_near 同源），
## 屏幕射线只在光标不落在任何平台时才兜底。
## 等距视角下塔的立体模型会遮住后方平台的屏幕位置：若点击仍以射线为第一依据，
## 就会出现「悬停平台 A 有预览、点下去却弹出相邻平台 B 的升级面板」的串选。
## 统一到本函数后：预览 / 悬停高亮 / 点击弹出的面板三者严格对应同一平台。
func _resolve_click_target(ground: Vector3, screen: Vector2) -> Dictionary:
	var slot := _pad_near(ground)
	if slot >= 0:
		return {"kind": "pad", "slot": slot, "tower": towers.get(slot)}
	var picked := _ray_pick_tower(screen)
	if picked != null:
		return {"kind": "tower", "slot": picked.slot_index, "tower": picked}
	return {"kind": "none", "slot": -1, "tower": null}

func _update_tower_hover() -> void:
	var over_ui := _pointer_over_ui()
	var picked: DetourTower = null
	if not over_ui and terrain_mode == TerrainMode.NONE and ui.selected_build_type() == "":
		var ground := _screen_to_ground(_pointer_screen())
		if ground != Vector3.INF:
			var target := _resolve_click_target(ground, _pointer_screen())
			picked = target.get("tower") as DetourTower
	for t in towers.values():
		var tw := t as DetourTower
		if is_instance_valid(tw):
			tw.set_hovered(tw == picked)

func _clear_tower_hover() -> void:
	for t in towers.values():
		var tw := t as DetourTower
		if is_instance_valid(tw):
			tw.set_hovered(false)

# 世界点击路由：建造模式下优先直接建造；未选择时保留原平台弹出菜单。
func _handle_world_click(ground: Vector3, screen: Vector2) -> void:
	if game_over:
		return
	# V0.5.2a：互斥保证本函数只在地形模式为 NONE 时被调用。
	# 这里再拦一道：万一有空模式残留，宁可吞掉这次点击，也不要在建墙模式里盖出一座塔。
	if terrain_mode != TerrainMode.NONE:
		return
	var build_type := ui.selected_build_type()
	# V0.9：目标判定统一走 _resolve_click_target（平台优先），与预览/悬停同源。
	var target := _resolve_click_target(ground, screen)
	var target_slot: int = int(target.get("slot", -1))
	var picked: DetourTower = target.get("tower") as DetourTower
	if build_type != "":
		# 建造模式：光标落在平台上时以该平台为唯一依据（含已建塔 → 打开它的面板）。
		# 只有光标不在任何平台、射线又恰好命中某座塔的立体部位时，才当作"点塔选中"。
		if target_slot >= 0:
			if towers.has(target_slot):
				_show_toast("平台已被占用 · 已打开升级/出售面板")
				_show_tower_menu_at(towers[target_slot], screen)
				ui.clear_build_selection()
				_hide_build_preview()
				return
			var cost := int(C.TOWERS[build_type]["cost"])
			if gold < cost:
				_show_toast("金币不足 · %s 需要 %d 金" % [C.TOWERS[build_type]["name"], cost])
				return
			_on_build_choice(build_type, target_slot)
			return
		if picked != null:
			# 光标不在平台上但命中塔模型（点炮管/顶部）→ 选中该塔并退出建造模式
			_show_tower_menu_at(picked, screen)
			ui.clear_build_selection()
			_hide_build_preview()
			return
		_show_toast("请选择青蓝色建造平台 · " + _cancel_hint())
		return

	# 非建造模式：平台优先决定选中的塔；平台为空则回退射线（兼容点炮管/顶部）。
	var tower: DetourTower = null
	if target_slot >= 0:
		if towers.has(target_slot):
			tower = towers[target_slot]
	else:
		tower = picked
	if tower != null:
		_show_tower_menu_at(tower, screen)
		return
	var rubble := _rubble_near(ground)
	if rubble != null:
		# 未选择地形工具时保留原有"点击废墟直接拆除"交互
		var cell := _world_to_cell(rubble.global_position)
		if path_manager.grid.can_clear_rubble(cell):
			_execute_terrain("clear_rubble", cell)
		else:
			_try_clear_rubble(rubble)
		return
	var pad_slot := _pad_near(ground)
	if pad_slot >= 0:
		ui.show_build_menu(screen, pad_slot)

func _show_tower_menu_at(tower: DetourTower, screen: Vector2) -> void:
	# V0.9 防御：面板 slot 必须以 tower 自身为准，禁止沿用上一次残留的 slot。
	# 升级/出售按钮 emit 的是 ui.selected_tower_slot，主控据此索引 towers[slot]；
	# 只要这里传入的 slot 与 tower 一致，就不会出现"面板显示 A、升级打到 B"。
	if not is_instance_valid(tower):
		return
	var role: String = String(C.TOWERS[tower.tower_type].get("role", ""))
	ui.show_tower_menu(screen, tower.slot_index,
		"%s  Lv.%d%s" % [C.TOWERS[tower.tower_type]["name"], tower.level,
			" · " + role if role != "" else ""],
		"升级  %d 金" % tower.upgrade_cost() if tower.upgrade_cost() > 0 else "已满级",
		"出售  +%d 金" % tower.sell_value())

# ------------------------------------------------------------
# 建造预览：半透明炮塔本体 + 与真实射程一致的半透明环
# ------------------------------------------------------------
func _cancel_build_mode() -> void:
	_clear_tap_stage()
	if ui.selected_build_type() == "":
		ui.hide_menus()
		return
	ui.clear_build_selection()
	_hide_build_preview()
	_show_toast("已取消建造")

func _hide_build_preview() -> void:
	if is_instance_valid(build_preview):
		build_preview.queue_free()
	build_preview = null
	build_preview_ring = null
	build_preview_mat = null
	_preview_type = ""
	_preview_slot = -1
	if is_instance_valid(world):
		world.clear_coverage()
	if is_instance_valid(ui):
		ui.hide_build_info()

func _rebuild_build_preview(type: String) -> void:
	_hide_build_preview()
	var ghost: Node3D
	match type:
		"minigun": ghost = DetourModels.build_minigun()
		"cannon": ghost = DetourModels.build_cannon()
		"tesla": ghost = DetourModels.build_tesla()
		_: return
	ghost.name = "BuildPreview"
	build_preview_mat = StandardMaterial3D.new()
	build_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	build_preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	build_preview_mat.albedo_color = Color(C.C_CYAN.r, C.C_CYAN.g, C.C_CYAN.b, 0.34)
	for mi in ghost.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = mi as MeshInstance3D
		mesh.material_override = build_preview_mat
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring := MeshInstance3D.new()
	ring.name = "RangeRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.96
	torus.outer_radius = 1.0
	torus.rings = 48
	torus.ring_segments = 6
	ring.mesh = torus
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.albedo_color = Color(C.C_CYAN.r, C.C_CYAN.g, C.C_CYAN.b, 0.55)
	rm.emission_enabled = true
	rm.emission = C.C_CYAN
	rm.emission_energy_multiplier = 0.5
	ring.material_override = rm
	ring.position.y = 0.16
	ghost.add_child(ring)
	build_preview_ring = ring
	add_child(ghost)
	build_preview = ghost
	_preview_type = type

func _update_build_preview() -> void:
	# V0.5.2a 防御性互斥：地形模式下绝不允许出现炮塔幽灵模型/射程环/覆盖高亮。
	# 正常流程下 _on_build_mode_requested 已把地形模式关掉，这里是第二道闸门，
	# 防止任何遗漏的入口（脚本调用、测试钩子、未来新增 UI）造成两种预览叠加。
	if terrain_mode != TerrainMode.NONE:
		if is_instance_valid(build_preview) or _preview_type != "":
			_hide_build_preview()
		return
	var type := ui.selected_build_type()
	if type == "" or not C.TOWERS.has(type):
		_hide_build_preview()
		return
	var ground := _screen_to_ground(_pointer_screen())
	if ground == Vector3.INF:
		_hide_build_preview()
		return
	var slot := _pad_near(ground)
	if slot < 0 or towers.has(slot):
		_hide_build_preview()
		return
	if type != _preview_type:
		_rebuild_build_preview(type)
	if not is_instance_valid(build_preview):
		return
	var pad: Node3D = world.build_pads[slot]
	build_preview.visible = true
	build_preview.global_position = pad.global_position + Vector3(0, 0.14, 0)
	var cfg: Dictionary = C.TOWERS[type]
	var pad_cell: Vector2i = C.BUILD_CELLS[slot]
	var on_high := PathManager.is_high_ground(pad_cell)
	# V0.5.3 修复：预览射程环/覆盖/面板数值统一用【实际生效射程】。
	# 旧版这三处都用表内基础射程，而高地平台建塔后 range 会 +0.6，
	# 导致面板同时显示"真实射程 4.5"和"高地制高点：射程 +0.6"，自相矛盾。
	var eff_range := PathManager.tower_range(type, pad_cell) + float(boost_mods["range_bonus"])
	var affordable := gold >= int(cfg["cost"])
	var tint: Color = C.C_CYAN if affordable else C.C_RED
	if build_preview_mat != null:
		build_preview_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.34)
	if is_instance_valid(build_preview_ring):
		build_preview_ring.scale = Vector3.ONE * eff_range
		var rm := build_preview_ring.material_override as StandardMaterial3D
		if rm != null:
			rm.albedo_color = Color(tint.r, tint.g, tint.b, 0.55)
			rm.emission = tint
	_preview_slot = slot

	# V0.4.5：用正式路线 + 真实塔位 + XZ 平面距离 + 各塔真实射程计算覆盖。
	# 不修改任何寻路/数值；高亮仅视觉，覆盖不足/零覆盖如实提示，不禁止建造。
	var cov := path_manager.coverage_for(type, pad_cell, path_manager.get_current_cells(), eff_range)
	var covered: int = int(cov["count"])
	var total: int = int(cov["total"])
	world.show_coverage(cov["cells"], tint)
	# V0.5.1 战术价值提示：高地平台标注加成；活跃分支标注路线定位
	var tactical := ""
	if on_high:
		tactical = "◆ 高地制高点：射程 +%.1f" % C.HIGH_GROUND_RANGE_BONUS
		if type == "cannon":
			tactical += " · 爆炸 +%.2f" % C.HIGH_GROUND_SPLASH_BONUS
	ui.show_build_info(String(cfg["name"]), eff_range, covered, total,
		pad_cell, covered == 0, tactical)

# ============================================================
# V0.4 地形改造：预览 → 校验 → 确认状态机
# ============================================================
static func _world_to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(
		roundi(pos.x / C.CELL + (C.GRID_W - 1) * 0.5),
		roundi(pos.z / C.CELL + (C.GRID_H - 1) * 0.5))

func _terrain_editable() -> bool:
	# 战斗期允许地形改造，建墙前会为受阻敌人检查可行的接入路径。
	return not game_over

func _on_terrain_mode_requested(mode: String) -> void:
	if game_over:
		return
	if terrain_mode != TerrainMode.NONE and _mode_name(terrain_mode) == mode:
		_cancel_terrain_mode()
		return
	if not ui.terrain_enabled:
		_show_toast("地形工具已锁定")
		return
	_cancel_build_mode()
	terrain_mode = TerrainMode.WALL if mode == "wall" else TerrainMode.DEMOLISH
	ui.set_terrain_mode(mode)
	# V0.5.2a：WALL ↔ DEMOLISH 互相切换时必须清掉上一个模式遗留的状态。
	# 之前只重置 terrain_op_cell，selected_cell / _terrain_hover_cell 会残留，
	# 导致从拆除切到建墙再切回来时，面板还锁定在旧格子上。
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	selected_cell = Vector2i(-1, -1)
	_terrain_hover_cell = Vector2i(-1, -1)
	ui.hide_terrain_panel()
	ui.clear_status_override()
	world.clear_predicted_route()
	world.hide_wall_preview()
	world.hide_rubble_outline()
	world.hide_hover_cell()
	_clear_tap_stage()
	# V0.8 触屏没有悬停，提示改成"点选 + 再点确认"
	if _is_touch_device():
		_show_toast("建墙模式 · 点选战术格预览，再点确认 · 长按取消" if mode == "wall"
			else "拆除模式 · 点选废墟查看预览，再点确认 · 长按取消")
	else:
		_show_toast("建墙模式 · 悬停战术格预览，W/ESC/右键取消" if mode == "wall"
			else "拆除模式 · 悬停废墟查看预览，D/ESC/右键取消")

# V0.5.2a 反向互斥：玩家通过卡片或数字键 1/2/3 进入炮塔建造模式。
# 此时必须把建墙/拆废墟整体退出（含选中格、预览、面板、状态栏），
# 否则 _unhandled_input 里 terrain_mode != NONE 的分支会抢走点击，
# 表现为"点了平台却在执行地形操作、炮塔摆不上去"。
# 注意：本函数不得回调 ui.select_build_type()，否则会与 build_mode_requested 形成递归。
func _on_build_mode_requested(type: String) -> void:
	if game_over:
		# 结算后 UI 已锁，理论上不会走到这里；保险起见直接撤销选择
		ui.clear_build_selection()
		return
	if terrain_mode != TerrainMode.NONE:
		_cancel_terrain_mode()
		var tn: String = String(C.TOWERS[type]["name"]) if C.TOWERS.has(type) else "炮塔"
		_show_toast("已切换到%s建造 · 地形模式已退出" % tn)
	# 强制丢弃旧炮塔预览，下一帧按新 type 重建，避免残留另一种塔的幽灵模型
	_hide_build_preview()
	# V0.8 换了塔种，触屏两段式确认必须作废，否则第二下会直接建成另一种塔
	_clear_tap_stage()

static func _mode_name(mode: int) -> String:
	return "wall" if mode == TerrainMode.WALL else "demolish"

func _cancel_terrain_mode() -> void:
	_clear_tap_stage()
	if terrain_mode == TerrainMode.NONE:
		return
	terrain_mode = TerrainMode.NONE
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	_terrain_hover_cell = Vector2i(-1, -1)
	selected_cell = Vector2i(-1, -1)
	ui.set_terrain_mode("")
	ui.hide_terrain_panel()
	ui.clear_status_override()
	world.clear_predicted_route()
	world.hide_wall_preview()
	world.hide_rubble_outline()
	world.hide_hover_cell()

# 取消未提交预览（开始波次/结束/重开时调用）
func _discard_terrain_preview() -> void:
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	_terrain_hover_cell = Vector2i(-1, -1)
	selected_cell = Vector2i(-1, -1)
	ui.hide_terrain_panel()
	ui.clear_status_override()
	world.clear_predicted_route()
	world.hide_wall_preview()
	world.hide_rubble_outline()
	world.hide_hover_cell()

func _clear_terrain_hover_visuals() -> void:
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	world.hide_wall_preview()
	world.hide_rubble_outline()
	world.hide_hover_cell()
	world.clear_predicted_route()
	ui.hide_terrain_panel()
	ui.clear_status_override()

func _update_terrain_preview() -> void:
	if terrain_mode == TerrainMode.NONE:
		return
	if game_over:
		_cancel_terrain_mode()
		return
	var ground := _screen_to_ground(_pointer_screen())
	if ground == Vector3.INF:
		# 已选中对象时不清除：鼠标移到面板/UI 上方不应吞掉选择状态
		if not _has_selection():
			_clear_terrain_hover_visuals()
		return
	var cell := _world_to_cell(ground)
	if capture_hover_cell.x >= 0:
		cell = capture_hover_cell
	if not path_manager.grid.in_bounds(cell):
		if not _has_selection():
			_clear_terrain_hover_visuals()
		return
	_terrain_hover_cell = cell
	var wall_n: int = int(path_manager.grid.wall_count())

	if terrain_mode == TerrainMode.WALL:
		var op := "remove_wall" if path_manager.grid.is_wall(cell) else "build_wall"
		var info := _preview_wall(cell) if op == "build_wall" else path_manager.preview_terrain_change(op, cell)
		terrain_op_cell = cell
		terrain_op_info = info
		world.hide_rubble_outline()
		if op == "remove_wall":
			world.hide_wall_preview()
			world.clear_predicted_route()
			world.show_hover_cell(cell, C.C_CYAN)
			ui.show_terrain_panel(op, cell, info, gold, wall_n)
			ui.set_status_override("自建墙 (%d,%d) · 拆除返还%d金币" % [cell.x, cell.y, C.WALL_REFUND])
		else:
			var ok := bool(info["ok"])
			var state := "invalid"
			var tint: Color = C.C_RED
			if ok:
				if absf(float(info["delta"])) < 0.01:
					state = "noop"
					tint = C.C_YELLOW
				else:
					state = "change"
					tint = Color(0.16, 0.92, 0.72)
			world.show_wall_preview(cell, state, _wall_along_x(cell))
			world.show_hover_cell(cell, tint)
			world.draw_predicted_route(info["path"] if bool(info["route_connected"]) else [])
			ui.show_terrain_panel(op, cell, info, gold, wall_n)
			var now_len: int = int(path_manager.get_path_length())
			var new_len: int = int(info["length"]) if ok else now_len
			var change: int = int(info["delta"]) if ok else 0
			var state_text := "非法 · %s" % String(info["reason"]) if not ok else (
				"合法但路线不变" if state == "noop" else "合法 · 会改道")
			var window_hint := ""
			if ok and change < -0.01:
				window_hint = " · ⚠ 防守窗口减少"
			ui.set_status_override("建墙 (%d,%d) · %s · 路线 %d→%d (%+d 段 = %+d 格)%s" % [
				cell.x, cell.y, state_text, now_len, new_len, change, change, window_hint])

	elif terrain_mode == TerrainMode.DEMOLISH:
		# ---- 已选中：面板/轮廓锁定在 selected_cell，鼠标移出目标不消失 ----
		if _has_selection():
			if not path_manager.grid.can_clear_rubble(selected_cell):
				# 选中对象已被拆除或状态失效 → 结束选择
				_cancel_terrain_selection()
				return
			var sinfo := path_manager.preview_terrain_change("clear_rubble", selected_cell)
			# V0.5.2：面板除了数值，还必须用一句话讲清"拆了会发生什么"——
			# R1/R2 要说明双拆才开中线，R3/R4 要说明只开放部署空间不改路线。
			sinfo["strategic_hint"] = _rubble_strategic_hint(selected_cell, sinfo)
			terrain_op_cell = selected_cell
			terrain_op_info = sinfo
			world.hide_wall_preview()
			world.show_rubble_outline(selected_cell)
			world.show_hover_cell(selected_cell, C.C_ORANGE)
			world.draw_predicted_route(sinfo["path"])
			ui.show_terrain_panel("clear_rubble", selected_cell, sinfo, gold, wall_n)
			var sd: int = int(sinfo["delta"])
			var shint := " · ⚠ 防守窗口减少" if sd < 0 else ""
			ui.set_status_override(
				"已选中废墟 (%d,%d) · 回收 +%d 金 · 路线 %d→%d (%+d 段 = %+d 格)%s · 点击面板确认或取消" % [
					selected_cell.x, selected_cell.y, C.RUBBLE_REWARD,
					int(path_manager.get_path_length()), int(sinfo["length"]), sd, sd, shint])
			return
		# ---- 未选中：只做悬停高亮 + 路线预测，不弹确认面板 ----
		if path_manager.grid.can_clear_rubble(cell):
			var info := path_manager.preview_terrain_change("clear_rubble", cell)
			world.hide_wall_preview()
			world.show_rubble_outline(cell)
			world.show_hover_cell(cell, C.C_ORANGE)
			world.draw_predicted_route(info["path"])
			ui.set_status_override("可拆除废墟 (%d,%d) · 点击选中后弹出拆除面板" % [cell.x, cell.y])
		else:
			world.hide_rubble_outline()
			world.hide_wall_preview()
			world.hide_hover_cell()
			world.clear_predicted_route()
			ui.clear_status_override()

# V0.5.2 废墟拆除的"战略说明"：一句话告诉玩家这次拆除会带来什么。
# R1/R2：中线需双拆才开放，未开时明确指出还差哪一处（面板固定显示，不依赖悬停）。
# R3/R4：只开放该格炮塔部署空间，不改变敌人路线，必须写明以免误解。
func _rubble_strategic_hint(cell: Vector2i, info: Dictionary) -> String:
	if String(info.get("opened_route", "")) != "":
		return ""  # 已有"✦ 开放新路线"提示，不重复
	if C.MID_GATE_CELLS.has(cell):
		for v in C.MID_GATE_CELLS:
			if v != cell and path_manager.grid.can_clear_rubble(v):
				return "中线需双拆 · 尚缺另一处废墟 (%d,%d)" % [v.x, v.y]
		return "中线已开放"
	if C.RUBBLE_CELLS.has(cell):
		return "战术障碍 · 拆除后开放该格炮塔部署空间，不改变敌人路线"
	return ""

## confirm_required=true 时（触屏）建墙要先预览、再点同一格才真正扣钱。
func _handle_terrain_click(ground: Vector3, confirm_required: bool = false) -> void:
	if not _terrain_editable():
		_show_toast("当前无法改造地形")
		return
	var cell := _world_to_cell(ground)
	if not path_manager.grid.in_bounds(cell):
		return
	if terrain_mode == TerrainMode.WALL:
		if path_manager.grid.is_wall(cell):
			_execute_terrain("remove_wall", cell)
			return
		var info := _preview_wall(cell)
		if not bool(info["ok"]):
			var reason := String(info["reason"])
			ui.set_status_override("非法 · " + reason)
			_show_toast(reason)
			return
		# 触屏没有悬停，第一下先让预测路线出来，第二下才扣 30 金
		if confirm_required and not _tap_stage_matches("wall", -1, cell):
			_stage_tap("wall", -1, cell)
			_update_terrain_preview()
			ui.set_status_override("建墙 ◆%d · 再点一次确认 · 长按取消" % C.WALL_COST)
			_show_toast("建墙 ◆%d · 再点一次确认" % C.WALL_COST)
			return
		_clear_tap_stage()
		# 金币与上限校验统一在 _execute_terrain 内完成，避免不同入口两套规则
		_execute_terrain("build_wall", cell)
	elif terrain_mode == TerrainMode.DEMOLISH:
		if path_manager.grid.can_clear_rubble(cell):
			_select_rubble(cell)
		elif _has_selection():
			# 点击空白地面 → 取消选择（仍留在拆除模式）
			_cancel_terrain_selection()
			_show_toast("已取消选择 · 继续点击其他废墟")
		else:
			_show_toast("请点击可拆除废墟")

# V0.5.2：选中一处可拆废墟。selected_cell 为持久状态，面板固定在屏幕右上角，
# 鼠标离开废墟或移到面板上都不会清除选择。
func _select_rubble(cell: Vector2i) -> void:
	selected_cell = cell
	terrain_op_cell = cell
	terrain_op_info = path_manager.preview_terrain_change("clear_rubble", cell)
	world.hide_wall_preview()
	world.show_rubble_outline(cell)
	world.show_hover_cell(cell, C.C_ORANGE)
	ui.show_terrain_panel("clear_rubble", cell, terrain_op_info, gold,
		path_manager.grid.wall_count())
	_show_toast("已选中废墟 (%d,%d) · 点击面板确认拆除，或 ESC / 点空地取消" % [cell.x, cell.y])

# V0.5.2：结束选择（不退出拆除模式）
func _cancel_terrain_selection() -> void:
	selected_cell = Vector2i(-1, -1)
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	ui.hide_terrain_panel()
	ui.clear_status_override()
	world.hide_rubble_outline()
	world.hide_wall_preview()
	world.hide_hover_cell()
	world.clear_predicted_route()

func _has_selection() -> bool:
	return selected_cell.x >= 0

# 确认按钮对拆除与建墙两种模式都有效；只有校验通过的预览可被确认
func _on_terrain_confirm_requested() -> void:
	if terrain_mode == TerrainMode.NONE or terrain_op_cell == Vector2i(-1, -1):
		return
	if not _terrain_editable():
		_show_toast("当前无法改造地形")
		return
	if terrain_op_info.is_empty() or not bool(terrain_op_info.get("ok", false)):
		_show_toast(String(terrain_op_info.get("reason", "当前操作不可确认")))
		return
	var op := "clear_rubble"
	if terrain_mode == TerrainMode.WALL:
		op = "remove_wall" if path_manager.grid.is_wall(terrain_op_cell) else "build_wall"
	_execute_terrain(op, terrain_op_cell)

func _execute_terrain(op: String, cell: Vector2i) -> void:
	if not _terrain_editable():
		_show_toast("当前无法改造地形")
		return
	var detours: Dictionary = {}
	if op == "build_wall":
		if gold < C.WALL_COST:
			_show_toast("金币不足 · 建墙需要 %d 金" % C.WALL_COST)
			return
		if path_manager.grid.wall_count() >= C.WALL_LIMIT:
			_show_toast("墙体已达上限 %d/%d" % [C.WALL_LIMIT, C.WALL_LIMIT])
			return
		var blocked := _plan_enemy_detours(cell, detours)
		if not blocked.is_empty():
			_show_toast(blocked)
			return
	var mid_open_before := path_manager.route_available("mid")
	if not path_manager.apply_terrain_change(op, cell):
		var reason := String(path_manager.preview_terrain_change(op, cell).get("reason", "操作失败"))
		_show_toast(reason)
		return
	var opened_mid := op == "clear_rubble" and not mid_open_before and path_manager.route_available("mid")
	match op:
		"build_wall":
			gold -= C.WALL_COST
			world.add_wall(cell, _wall_along_x(cell))
			spawn_build_effect(C.grid_to_world(cell.x, cell.y, 0.4))
			var bonus_pct := int(roundf((_wall_bounty_mult() - 1.0) * 100.0))
			_show_toast("战术墙 -%d 金 · 击杀赏金 +%d%%" % [C.WALL_COST, bonus_pct])
		"remove_wall":
			world.remove_wall(cell)
			gold += C.WALL_REFUND
			spawn_explosion(C.grid_to_world(cell.x, cell.y, 0.3), false)
			_show_toast("已拆墙 · 返还%d金币" % C.WALL_REFUND)
		"clear_rubble":
			gold += C.RUBBLE_REWARD
			var node := _rubble_near(C.grid_to_world(cell.x, cell.y, 0.2))
			if node != null:
				_try_clear_rubble_visual(node)
			else:
				spawn_demolish_effect(C.grid_to_world(cell.x, cell.y, 0.35))
			var mid_pct := int(roundf((float(C.ROUTE_BOUNTY["mid"]) - 1.0) * 100.0))
			_show_toast("废墟拆除 +%d 金%s" % [C.RUBBLE_REWARD,
				" · 中线开放 · 击杀赏金 +%d%%" % mid_pct if opened_mid else ""])
	_audio_sfx("terrain")
	world.refresh_corridor_roads()
	world.refresh_route_lines()
	world.clear_predicted_route()
	world.hide_wall_preview()
	world.hide_rubble_outline()
	world.hide_hover_cell()
	terrain_op_cell = Vector2i(-1, -1)
	terrain_op_info = {}
	selected_cell = Vector2i(-1, -1)
	ui.hide_terrain_panel()
	ui.clear_status_override()
	_refresh_hud()
	_recompute_coverage_cache()
	for enemy: DetourEnemy in detours:
		var points: Array[Vector3] = detours[enemy]
		enemy.reroute(points)
		enemy.route_key = path_manager.route_for_detour(points)
		enemy.bounty_mult = _bounty_for_route(enemy.route_key)

func _preview_wall(cell: Vector2i) -> Dictionary:
	var info := path_manager.preview_terrain_change("build_wall", cell)
	info["route_connected"] = bool(info["ok"])
	if not bool(info["ok"]):
		info["live_access"] = "未检查"
		return info
	var blocked := _plan_enemy_detours(cell, {}, _wall_preview_paths)
	info["live_access"] = "可安全通行" if blocked.is_empty() else blocked
	if not blocked.is_empty():
		info["ok"] = false
		info["reason"] = blocked
	return info

# 预览可复用同一地形下从同一格出发的路径；正式提交重新检查实时状态。
func _plan_enemy_detours(wall: Vector2i, detours: Dictionary, path_cache: Dictionary = {}) -> String:
	var wall_position := C.grid_to_world(wall.x, wall.y)
	for e in enemies:
		if not is_instance_valid(e) or e.hp <= 0.0:
			continue
		var start := _world_to_cell(e.global_position)
		var offset := e.global_position - wall_position
		if start == wall or Vector2(offset.x, offset.z).length_squared() < 0.55 * 0.55:
			return "该格有敌人通过"
		for i in range(e.path_index, e.path.size()):
			if _world_to_cell(e.path[i]) != wall:
				continue
			var key := Vector4i(wall.x, wall.y, start.x, start.y)
			if not path_cache.has(key):
				path_cache[key] = path_manager.compute_dynamic_path(start, C.CORE_CELL, wall)
			var points: Array[Vector3] = path_cache[key]
			if points.is_empty():
				return "建墙会困住场上敌人"
			detours[e] = points
			break
	return ""

# V0.4.5：确认地形改动后，按新正式路线重算全部平台×三种塔的覆盖缓存。
func _recompute_coverage_cache() -> void:
	var path: Array = path_manager.get_current_cells()
	coverage_cache.clear()
	for t in C.TOWERS:
		coverage_cache[t] = path_manager.coverage_all(String(t), path, float(boost_mods["range_bonus"]))
	# 若此时正处于建造预览，强制下一帧按新路线刷新覆盖显示
	if ui.selected_build_type() != "":
		_preview_type = ""

# 敌人通过该格的轴向：左右邻格可通行 = 沿 X 通过 → 墙体需横跨 Z（旋转 90°）
func _wall_along_x(cell: Vector2i) -> bool:
	var g = path_manager.grid
	var l: bool = g.in_bounds(cell + Vector2i(-1, 0)) and g.is_passable(cell + Vector2i(-1, 0))
	var r: bool = g.in_bounds(cell + Vector2i(1, 0)) and g.is_passable(cell + Vector2i(1, 0))
	var u: bool = g.in_bounds(cell + Vector2i(0, -1)) and g.is_passable(cell + Vector2i(0, -1))
	var d: bool = g.in_bounds(cell + Vector2i(0, 1)) and g.is_passable(cell + Vector2i(0, 1))
	if (l or r) and not (u or d):
		return true
	if (u or d) and not (l or r):
		return false
	return l and r

func _on_terrain_cancel_requested() -> void:
	_cancel_terrain_mode()
	_show_toast("已取消地形操作")

func _on_route_toggle_requested() -> void:
	world.set_route_visible(not world.is_route_visible())
	ui.set_route_visible(world.is_route_visible())
	_show_toast("路线显示 · %s" % ("开启" if world.is_route_visible() else "关闭"))

func _screen_to_ground(screen: Vector2) -> Vector3:
	var cam := world.main_camera
	if cam == null:
		return Vector3.INF
	var from := cam.project_ray_origin(screen)
	var dir := cam.project_ray_normal(screen)
	var plane := Plane(Vector3.UP, 0.30)
	var hit = plane.intersects_ray(from, dir)
	if hit == null:
		return Vector3.INF
	return hit

func _pad_near(pos: Vector3) -> int:
	var best := -1
	var best_d := 0.72
	for pad in world.build_pads:
		var d := pad.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = int(pad.get_meta("slot_index"))
	return best

func _tower_near(pos: Vector3) -> DetourTower:
	for t in towers.values():
		var tw := t as DetourTower
		if tw.global_position.distance_to(pos) < 0.62:
			return tw
	return null

func _rubble_near(pos: Vector3) -> Node3D:
	for r in world.rubble_nodes:
		# 已拆除的节点会在 Tween 完成后释放，数组里可能残留失效引用；
		# 跳过它们，避免访问 global_position 抛错中断整个输入处理链
		if not is_instance_valid(r):
			continue
		if r.has_meta("clearing"):
			continue
		if r.global_position.distance_to(pos) < 0.70:
			return r
	return null

func _on_build_choice(type: String, slot: int) -> void:
	if game_over or slot < 0 or slot >= world.build_pads.size() or not C.TOWERS.has(type):
		return
	if towers.has(slot):
		_audio_sfx("error")
		_show_toast("平台已被占用")
		return
	var cfg: Dictionary = C.TOWERS[type]
	var cost := int(cfg["cost"])
	if gold < cost:
		_audio_sfx("error")
		_show_toast("金币不足")
		return
	gold -= cost
	var tower := DetourTower.new()
	tower.name = "Tower_%s_%d" % [type, slot]
	add_child(tower)
	var pad: Node3D = world.build_pads[slot]
	tower.global_position = pad.global_position + Vector3(0, 0.14, 0)
	tower.setup(type, slot, self)
	tower.apply_run_mods(boost_mods)
	towers[slot] = tower
	var pad_cell: Vector2i = C.BUILD_CELLS[slot]
	path_manager.grid.set_tower_occupancy(pad_cell, true)
	spawn_build_effect(tower.global_position)
	_audio_sfx("build")
	_refresh_hud()

func _on_upgrade_requested(slot: int) -> void:
	if game_over or not towers.has(slot):
		return
	var tower: DetourTower = towers[slot]
	var cost := tower.upgrade_cost()
	if cost < 0:
		_audio_sfx("error")
		_show_toast("已满级")
		return
	if gold < cost:
		_audio_sfx("error")
		_show_toast("金币不足")
		return
	gold -= cost
	tower.upgrade()
	_audio_sfx("upgrade")
	spawn_build_effect(tower.global_position)
	_refresh_hud()

func _on_sell_requested(slot: int) -> void:
	if game_over or not towers.has(slot):
		return
	var tower: DetourTower = towers[slot]
	gold += tower.sell_value()
	spawn_explosion(tower.global_position, false)
	towers.erase(slot)
	path_manager.grid.set_tower_occupancy(C.BUILD_CELLS[slot], false)
	tower.queue_free()
	_audio_sfx("sell")
	_refresh_hud()

func _try_clear_rubble(node: Node3D) -> void:
	# 兼容旧调用（测试脚本/旧入口）：直接执行，但同样走统一的地形数据链
	if game_over or not is_instance_valid(node) or node.has_meta("clearing"):
		return
	var cell := _world_to_cell(node.global_position)
	if path_manager.grid.can_clear_rubble(cell) and _terrain_editable():
		_execute_terrain("clear_rubble", cell)
		return
	_try_clear_rubble_visual(node)

# 仅做节点视觉移除（数据/金币由 _execute_terrain 统一处理）
func _try_clear_rubble_visual(node: Node3D) -> void:
	if not is_instance_valid(node) or node.has_meta("clearing"):
		return
	node.set_meta("clearing", true)
	world.rubble_nodes.erase(node)
	if _hover_rubble == node:
		_hover_rubble = null
	spawn_demolish_effect(node.global_position + Vector3(0, 0.16, 0))
	var tw := create_tween()
	tw.tween_property(node, "scale", Vector3.ZERO, 0.35).set_ease(Tween.EASE_IN)
	tw.tween_callback(node.queue_free)

# ------------------------------------------------------------
func spawn_muzzle_flash(pos: Vector3, type: String) -> void:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.16 if type == "minigun" else 0.24
	mesh.height = mesh.radius * 2.0
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_color = C.C_ORANGE if type == "cannon" else C.C_CYAN
	m.emission_enabled = true
	m.emission = m.albedo_color
	m.emission_energy_multiplier = 3.0
	mi.material_override = m
	add_child(mi)
	mi.global_position = pos
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * 1.9, 0.09)
	tw.parallel().tween_property(m, "emission_energy_multiplier", 0.0, 0.09)
	tw.tween_callback(mi.queue_free)

func spawn_hit_effect(pos: Vector3, big: bool) -> void:
	_spawn_sparks(pos, C.C_ORANGE if big else C.C_CYAN, 5 if big else 3, 0.22)

# V0.4.2 废墟拆除专用效果：少量体素碎片 + 低矮尘土，不遮挡地图辨识
func spawn_demolish_effect(pos: Vector3) -> void:
	var debris_colors := [
		Color(0.42, 0.40, 0.36), Color(0.50, 0.44, 0.37),
		Color(0.30, 0.29, 0.28), Color(0.62, 0.30, 0.12),
	]
	for i in range(8):
		var mi := MeshInstance3D.new()
		mi.name = "RubbleDebris"
		var bm := BoxMesh.new()
		var sz := 0.07 + float(i % 3) * 0.025
		bm.size = Vector3(sz, sz * 0.7, sz * 0.85)
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.albedo_color = debris_colors[i % debris_colors.size()]
		mi.material_override = m
		add_child(mi)
		mi.global_position = pos + Vector3(
			(float(i % 4) - 1.5) * 0.10, 0.05 + float(i % 3) * 0.06,
			(float(i) / 4.0 - 0.5) * 0.16)
		var a := TAU * float(i) / 8.0
		var dest := pos + Vector3(cos(a) * (0.45 + float(i % 3) * 0.12), -0.10,
			sin(a) * (0.45 + float(i % 3) * 0.12))
		var tw := create_tween()
		tw.tween_property(mi, "global_position", dest, 0.42).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(mi, "scale", Vector3.ZERO, 0.42)
		tw.tween_callback(mi.queue_free)
	for i in range(4):
		var mi := MeshInstance3D.new()
		mi.name = "RubbleDust"
		var bm := BoxMesh.new()
		bm.size = Vector3(0.22, 0.18, 0.22)
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(0.52, 0.47, 0.40, 0.30)
		mi.material_override = m
		add_child(mi)
		mi.global_position = pos + Vector3((float(i) - 1.5) * 0.14, 0.05, (float(i % 2) - 0.5) * 0.14)
		var tw := create_tween()
		tw.tween_property(mi, "global_position", mi.global_position + Vector3(
			(float(i) - 1.5) * 0.18, 0.34, 0.0), 0.55)
		tw.parallel().tween_property(m, "albedo_color:a", 0.0, 0.55)
		tw.parallel().tween_property(mi, "scale", Vector3.ONE * 1.5, 0.55)
		tw.tween_callback(mi.queue_free)

func spawn_explosion(pos: Vector3, big: bool) -> void:
	var color: Color = C.C_ORANGE if big else C.C_YELLOW
	_spawn_sparks(pos, color, 12 if big else 7, 0.45)
	var mi := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.35 if big else 0.22
	sph.height = sph.radius * 2.0
	mi.mesh = sph
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 3.0
	mi.material_override = m
	add_child(mi)
	mi.global_position = pos
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * (3.2 if big else 2.0), 0.26)
	tw.parallel().tween_property(m, "emission_energy_multiplier", 0.0, 0.26)
	tw.tween_callback(mi.queue_free)

func _spawn_sparks(pos: Vector3, color: Color, count: int, lifetime: float) -> void:
	for i in range(count):
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.10, 0.10, 0.10)
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = 2.0
		mi.material_override = m
		add_child(mi)
		mi.global_position = pos
		var a := TAU * float(i) / float(count)
		var dest := pos + Vector3(cos(a) * (0.6 + float(i % 3) * 0.2),
			0.4 + float(i % 4) * 0.18, sin(a) * (0.6 + float(i % 3) * 0.2))
		var tw := create_tween()
		tw.tween_property(mi, "global_position", dest, lifetime)
		tw.parallel().tween_property(mi, "scale", Vector3.ZERO, lifetime)
		tw.tween_callback(mi.queue_free)

func spawn_tesla_effect(pos: Vector3, radius: float) -> void:
	var mi := MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.20
	ring.outer_radius = 0.28
	ring.rings = 12
	ring.ring_segments = 24
	mi.mesh = ring
	var m := StandardMaterial3D.new()
	m.albedo_color = C.C_CYAN
	m.emission_enabled = true
	m.emission = C.C_CYAN
	m.emission_energy_multiplier = 2.5
	mi.material_override = m
	mi.rotation.x = PI * 0.5
	add_child(mi)
	mi.global_position = pos + Vector3(0, 0.6, 0)
	var tw := create_tween()
	# 视觉对齐：TorusMesh 外缘半径 = 0.28，放大 radius/0.28 倍后外缘≈radius，
	# 使开火特效环与电磁塔 4.0 格真实 AOE 判定范围一致（原来只到 1.79 格）
	var target_scale := radius / 0.28
	tw.tween_property(mi, "scale", Vector3.ONE * target_scale, 0.30)
	tw.parallel().tween_property(m, "emission_energy_multiplier", 0.0, 0.30)
	tw.tween_callback(mi.queue_free)

func spawn_build_effect(pos: Vector3) -> void:
	_spawn_sparks(pos + Vector3(0, 0.3, 0), C.C_YELLOW, 8, 0.35)

func explode_at(pos: Vector3, radius: float, damage: float) -> void:
	# 遍历快照：take_damage 致命时会经 died 信号从 enemies 中移除该敌人，
	# 直接遍历原数组会跳过紧邻的下一个敌人，导致范围内部分敌人漏伤/漏金币。
	var radius_squared := radius * radius
	for e in enemies.duplicate():
		if not is_instance_valid(e):
			continue
		var offset: Vector3 = e.global_position - pos
		if Vector2(offset.x, offset.z).length_squared() <= radius_squared:
			e.take_damage(damage)
	spawn_explosion(pos, true)

# ------------------------------------------------------------
func _on_pause_toggled() -> void:
	paused = !paused
	get_tree().paused = paused

func _on_speed_toggled() -> void:
	speed_scale = ui.speed_scale()
	Engine.time_scale = speed_scale

func _refresh_hud() -> void:
	var status := ""
	if game_over:
		status = "已结束"
	elif wave_active:
		status = "进攻中 · 剩余 %d" % (enemies.size() + spawn_queue.size())
	else:
		status = "准备中 %ds" % maxi(0, int(prep_timer))
	if boosts_taken > 0:
		status += " · 强化 ×%d" % boosts_taken
	ui.update_hud(gold, core_hp, wave_index, wave_limit, status, core_hp_max)
	ui.set_current_path_length(path_manager.get_path_length())
	ui.set_wall_count(path_manager.grid.wall_count(), C.WALL_LIMIT)
	world.set_core_health_ratio(float(core_hp) / float(core_hp_max))

func _audio_music(key: String) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("play_music"):
		a.play_music(key)

func _audio_sfx(key: String, jitter: float = 0.0) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("play_sfx"):
		a.play_sfx(key, jitter)

func _audio_jingle(key: String) -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("play_jingle"):
		a.play_jingle(key)

func _audio_toggle_mute() -> void:
	var a := get_node_or_null("/root/AudioDirector")
	if a != null and a.has_method("toggle_mute"):
		var muted: bool = a.toggle_mute()
		_show_toast("音频已静音（M 恢复）" if muted else "音频已开启")

func _show_toast(text: String) -> void:
	ui.show_toast(text)

func _end_game(victory: bool) -> void:
	game_over = true
	_clear_wave_boosts()
	_audio_jingle("victory" if victory else "defeat")
	if guardian != null and is_instance_valid(guardian):
		guardian.set_outcome(victory)
	wave_active = false
	ui.build_input_enabled = false
	ui.clear_build_selection()
	_hide_build_preview()
	ui.set_terrain_enabled(false)
	_cancel_terrain_mode()
	_discard_terrain_preview()
	Engine.time_scale = 1.0
	get_tree().paused = false
	var wave_label := "完成波次" if victory else "失败波次"
	ui.show_result(victory, "%s %d / %d  ·  击毁 %d 个敌人  ·  剩余金币 %d"
		% [wave_label, wave_index, wave_limit, _kills, gold])
	if session != null and session.has_method("record_result"):
		session.record_result(victory, wave_index, _kills)
	_refresh_hud()

func _on_restart() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false
	get_tree().reload_current_scene()

func _on_menu_requested() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")
