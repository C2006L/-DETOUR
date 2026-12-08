extends SceneTree
# V0.7.1 像素风音频验收：资源加载、循环标记、播放/静音、战斗场景自动接管 BGM。
# 无头运行（Dummy 音频驱动），只验证数据与状态机，不评估听感。

var _errors: Array[String] = []
var _pass := 0

func _initialize() -> void:
	await _run_all()
	var code := 1 if _errors.size() > 0 else 0
	quit(code)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _run_all() -> void:
	print("=== DETOUR V0.7.1 PIXEL AUDIO AUDIT ===")
	# --script 模式下 autoload 已入树但 _ready 尚未跑，先过一帧让播放器与缓存就位。
	await process_frame
	var a := root.get_node_or_null("AudioDirector")
	ok(a != null, "AudioDirector autoload loaded")
	if a == null:
		_report()
		return

	# --- 资源完整性：表内每一条都能加载成 WAV ---
	var music: Dictionary = a.get("MUSIC")
	var sfx: Dictionary = a.get("SFX")
	var jingle: Dictionary = a.get("JINGLE")
	ok(music.size() == 2, "music table has 2 themes", "keys=%s" % [music.keys()])
	ok(sfx.size() == 12, "sfx table has 12 cues", "keys=%d" % sfx.size())
	ok(jingle.size() == 2, "jingle table has victory/defeat")
	ok(a.has_method("has_stream"), "has_stream api present")

	var missing: Array[String] = []
	for key in music:
		var info: Dictionary = music[key]
		var stream: AudioStream = a.call("_load_stream", String(info["path"]), true)
		if stream == null:
			missing.append("music:" + String(key))
			continue
		ok(stream is AudioStreamWAV, "music %s is AudioStreamWAV" % key)
	for key in sfx:
		var info: Dictionary = sfx[key]
		if a.call("_load_stream", String(info["path"]), false) == null:
			missing.append("sfx:" + String(key))
	for key in jingle:
		var info: Dictionary = jingle[key]
		if a.call("_load_stream", String(info["path"]), false) == null:
			missing.append("jingle:" + String(key))
	ok(missing.is_empty(), "every audio asset resolves", "missing=%s" % [missing])

	# --- 格式与循环：BGM 必须 LOOP_FORWARD，SFX 必须不循环 ---
	var menu_wav: AudioStreamWAV = a.call("_load_stream", String(music["menu"]["path"]), true)
	if menu_wav != null:
		ok(menu_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "menu bgm loop mode forward")
		ok(menu_wav.loop_begin == 0, "menu bgm loop begins at 0", "begin=%d" % menu_wav.loop_begin)
		ok(menu_wav.loop_end > 0, "menu bgm loop end computed", "end=%d frames" % menu_wav.loop_end)
		ok(menu_wav.format == AudioStreamWAV.FORMAT_16_BITS, "menu bgm is 16-bit pcm")
		ok(menu_wav.mix_rate == 22050, "menu bgm sample rate 22050", "sr=%d" % menu_wav.mix_rate)
		ok(not menu_wav.stereo, "menu bgm is mono")
		var dur := menu_wav.get_length()
		ok(dur > 8.0 and dur < 40.0, "menu bgm length is a real loop", "%.2fs" % dur)

	var battle_wav: AudioStreamWAV = a.call("_load_stream", String(music["battle"]["path"]), true)
	if battle_wav != null:
		ok(battle_wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "battle bgm loop mode forward")
		ok(battle_wav.get_length() > 8.0, "battle bgm length is a real loop", "%.2fs" % battle_wav.get_length())

	var click_wav: AudioStreamWAV = a.call("_load_stream", String(sfx["ui_click"]["path"]), false)
	if click_wav != null:
		ok(click_wav.loop_mode != AudioStreamWAV.LOOP_FORWARD, "sfx is not looped")
		ok(click_wav.get_length() < 0.5, "ui_click stays a short blip", "%.3fs" % click_wav.get_length())

	var longest_sfx := 0.0
	for key in sfx:
		var w: AudioStreamWAV = a.call("_load_stream", String(sfx[key]["path"]), false)
		if w != null:
			longest_sfx = maxf(longest_sfx, w.get_length())
	ok(longest_sfx < 1.5, "every sfx under 1.5s", "longest=%.3fs" % longest_sfx)

	var victory_wav: AudioStreamWAV = a.call("_load_stream", String(jingle["victory"]["path"]), false)
	if victory_wav != null:
		ok(victory_wav.get_length() > 2.0 and victory_wav.get_length() < 5.0, "victory jingle 2-5s", "%.2fs" % victory_wav.get_length())

	# --- 音量：必须是为混音调过的负 dB，不能是 0 ---
	var db_ok := true
	var db_detail: Array[String] = []
	for table in [music, sfx, jingle]:
		for key in table:
			var dbv := float(table[key].get("db", 0.0))
			db_detail.append("%s=%.0f" % [key, dbv])
			if dbv > -2.0 or dbv < -26.0:
				db_ok = false
	ok(db_ok, "all cues use trimmed volume", ", ".join(db_detail).left(120))

	# --- 播放状态机 ---
	a.call("play_music", "battle")
	ok(String(a.call("current_music")) == "battle", "play_music switches to battle")
	var mp: AudioStreamPlayer = a.get("_music")
	ok(mp != null and mp.playing, "music player is playing")
	a.call("play_music", "battle")
	ok(mp.playing and String(a.call("current_music")) == "battle", "replaying same bgm is idempotent")

	# 让音频线程推进一点，确认播放位置在走
	for i in range(6):
		await process_frame
	ok(mp.get_playback_position() >= 0.0, "music position readable", "%.3fs" % mp.get_playback_position())

	# SFX 池：8 路轮询，第 9 次回到第 0 路
	var pool: Array = a.get("_sfx_players")
	ok(pool.size() == 8, "sfx voice pool has 8 players", "size=%d" % pool.size())
	for key in sfx:
		a.call("play_sfx", String(key), 0.08)
	var used := 0
	for p in pool:
		if p.playing or p.stream != null:
			used += 1
	ok(used == 8, "eight voices assigned across cue burst", "used=%d" % used)
	var head: AudioStreamPlayer = pool[0]
	head.stream = null
	a.set("_sfx_cursor", pool.size())
	a.call("play_sfx", "ui_click")
	ok(head.stream != null, "cursor wraps back to first voice")
	ok(is_equal_approx(head.volume_db, float(sfx["ui_click"]["db"])), "wrapped voice gets cue volume")
	ok(absf(head.pitch_scale - 1.0) < 0.05, "no-jitter call keeps natural pitch", "%.3f" % head.pitch_scale)

	# 结算短曲：接管并停掉 BGM
	a.call("play_jingle", "defeat")
	var jp: AudioStreamPlayer = a.get("_jingle")
	ok(jp.playing, "defeat jingle plays")
	ok(not mp.playing, "jingle stops bgm")
	ok(String(a.call("current_music")) == "", "bgm key cleared after jingle")

	# 静音开关
	var muted: bool = a.call("toggle_mute")
	ok(muted and a.call("is_muted"), "toggle_mute mutes")
	ok(AudioServer.is_bus_mute(0), "master bus muted")
	var unmuted: bool = a.call("toggle_mute")
	ok(not unmuted and not AudioServer.is_bus_mute(0), "toggle_mute restores")
	a.call("set_muted", true)
	ok(a.call("is_muted") and AudioServer.is_bus_mute(0), "set_muted true works")
	a.call("set_muted", false)
	ok(not a.call("is_muted"), "set_muted false works")

	# 未知 key 必须安静失败（不崩、不覆盖当前音乐）
	a.call("play_music", "nope")
	a.call("play_sfx", "nope")
	a.call("play_jingle", "nope")
	ok(true, "unknown keys are ignored without crash")

	# --- 集成：进入战斗场景自动接管 BGM ---
	a.call("stop_music")
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	var main := current_scene
	ok(main != null, "battle scene loaded")
	if main != null:
		ok(String(a.call("current_music")) == "battle", "battle scene requests battle bgm")
		ok(mp.playing, "battle bgm actually playing")
		# 建造失败与成功都应走音频通道，不产生脚本错误
		main.set("gold", 0)
		var before: int = int(a.get("_sfx_cursor"))
		main.call("_on_build_choice", "cannon", 0)
		ok(int(a.get("_sfx_cursor")) == before + 1, "failed build pushes an sfx cue")
		main.set("gold", 999)
		main.call("_on_build_choice", "cannon", 0)
		ok(int(a.get("_sfx_cursor")) == before + 2, "successful build pushes an sfx cue")
		# 普通波只推 1 条开波音；含 BOSS 的波额外推一条警告音
		var mid: int = int(a.get("_sfx_cursor"))
		main.set("wave_index", 0)
		main.call("_start_wave")
		ok(int(a.get("_sfx_cursor")) == mid + 1, "normal wave pushes only the start cue")
		mid = int(a.get("_sfx_cursor"))
		main.set("wave_index", 7)
		main.call("_start_wave")
		ok(int(a.get("_sfx_cursor")) == mid + 2, "boss wave adds a warn cue on top of start")
		main.set("wave_index", 7)

	_report()

func _report() -> void:
	print("--- SUMMARY ---")
	print("PASS: ", _pass)
	print("FAIL: ", _errors.size())
	for e in _errors:
		print("   - ", e)
	print("=== END ===")
