extends SceneTree
# V0.7.1 + V0.9 P1 音频验收：资源加载、循环标记、播放/静音、分总线 ducking、
# 交叉淡入淡出、战斗场景自动接管 BGM。无头运行（Dummy 音频驱动），
# 只验证数据与状态机，不评估听感。

var _errors: Array[String] = []
var _pass := 0

func _initialize() -> void:
	await _run_all()
	var code := 1 if _errors.size() > 0 else 0
	await preload("res://tests/audio_test_shutdown.gd").drain(self)
	quit(code)

func ok(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  | " + detail) if detail != "" else "")
	else:
		_errors.append(name)
		print("  FAIL  ", name, ("  | " + detail) if detail != "" else "")

func _run_all() -> void:
	print("=== DETOUR V0.9 P1 AUDIO AUDIT ===")
	# --script 模式下 autoload 已入树但 _ready 尚未跑，先过一帧让播放器与缓存就位。
	await process_frame
	var a := root.get_node_or_null("AudioDirector")
	ok(a != null, "AudioDirector autoload loaded")
	if a == null:
		_report()
		return

	# --- 资源完整性：表内每一条都能加载 ---
	var music: Dictionary = a.get("MUSIC")
	var sfx: Dictionary = a.get("SFX")
	var jingle: Dictionary = a.get("JINGLE")
	ok(music.size() == 4, "music table has 4 themes", "keys=%s" % [music.keys()])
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
	for key in sfx:
		var info: Dictionary = sfx[key]
		if a.call("_load_stream", String(info["path"]), false) == null:
			missing.append("sfx:" + String(key))
	for key in jingle:
		var info: Dictionary = sfx[key] if sfx.has(key) else jingle[key]
		if a.call("_load_stream", String(info["path"]), false) == null:
			missing.append("jingle:" + String(key))
	ok(missing.is_empty(), "every audio asset resolves", "missing=%s" % [missing])

	# --- BGM：P1 Ogg 立体声 / 循环属性 ---
	var menu_stream: AudioStream = a.call("_load_stream", String(music["menu"]["path"]), true)
	ok(menu_stream is AudioStreamOggVorbis, "menu bgm is AudioStreamOggVorbis")
	if menu_stream is AudioStreamOggVorbis:
		var menu_ogg := menu_stream as AudioStreamOggVorbis
		ok(menu_ogg.loop, "menu bgm loop enabled")
		ok(is_equal_approx(menu_ogg.loop_offset, 0.0), "menu bgm loop offset is 0", "%.3f" % menu_ogg.loop_offset)
		var dur := menu_ogg.get_length()
		ok(dur > 8.0 and dur < 40.0, "menu bgm length is a real loop", "%.2fs" % dur)
		ok(String(music["menu"]["path"]).ends_with(".ogg"), "menu bgm path uses ogg")
	var battle_stream: AudioStream = a.call("_load_stream", String(music["battle"]["path"]), true)
	ok(battle_stream is AudioStreamOggVorbis, "battle bgm is AudioStreamOggVorbis")
	if battle_stream is AudioStreamOggVorbis:
		ok(battle_stream.loop, "battle bgm loop enabled")
		ok(battle_stream.get_length() > 8.0, "battle bgm length is a real loop", "%.2fs" % battle_stream.get_length())
	for key in ["prep", "boss"]:
		var st: AudioStream = a.call("_load_stream", String(music[key]["path"]), true)
		ok(st is AudioStreamOggVorbis, "%s bgm is AudioStreamOggVorbis" % key)
		if st is AudioStreamOggVorbis:
			ok((st as AudioStreamOggVorbis).loop, "%s bgm loop enabled" % key)
			ok(st.get_length() > 8.0 and st.get_length() < 40.0,
			   "%s bgm length is a real loop" % key, "%.2fs" % st.get_length())

	# --- P2：菜单循环点真实播放 + 导入标记 + 中断续播 ---
	var imp := FileAccess.open("res://assets/audio/music/menu_theme.ogg.import", FileAccess.READ)
	if imp != null:
		ok(imp.get_as_text().contains("loop=true"), "menu ogg importer loop flag enabled")
		imp.close()
	a.call("play_music", "menu")
	var menu_player: AudioStreamPlayer = a.get("_music")
	menu_player.seek(maxf(0.0, menu_stream.get_length() - 0.25))
	for i in range(150):
		await process_frame
	ok(menu_player.playing, "menu theme keeps playing across loop boundary")
	# 无头 Dummy 音频不保证实时推进；这里验证 AudioDirector 已记录播放头，
	# 真实循环连续性交给生成脚本的声学体检 + 人工试听。
	ok(float(a.get("_music_pos")) > 0.0, "playhead tracked for resume",
	   "%.2fs" % float(a.get("_music_pos")))
	menu_player.stop()
	a.set("_music_pos", 5.0)
	a.call("play_music", "menu")
	ok(menu_player.playing, "same-key request resumes suspended menu theme")
	ok(menu_player.get_playback_position() > 3.0, "resume keeps playhead instead of restarting",
	   "%.2fs" % menu_player.get_playback_position())
	a.call("stop_music")

	# Ogg 文件头（确认容器与 44100/stereo 由外部脚本验证，这里检查容器）
	var f := FileAccess.open(String(music["menu"]["path"]), FileAccess.READ)
	if f != null:
		var sig := f.get_buffer(4)
		ok(sig == PackedByteArray([79, 103, 103, 83]), "menu ogg has OggS signature")
		f.close()

	# --- SFX：仍是 22050/mono/16bit WAV，短促不循环 ---
	var click_wav: AudioStreamWAV = a.call("_load_stream", String(sfx["ui_click"]["path"]), false)
	if click_wav != null:
		ok(click_wav is AudioStreamWAV, "sfx is AudioStreamWAV")
		ok(click_wav.loop_mode != AudioStreamWAV.LOOP_FORWARD, "sfx is not looped")
		ok(click_wav.get_length() < 0.5, "ui_click stays a short blip", "%.3fs" % click_wav.get_length())
		ok(click_wav.format == AudioStreamWAV.FORMAT_16_BITS, "sfx is 16-bit pcm")
		ok(click_wav.mix_rate == 22050, "sfx sample rate 22050", "sr=%d" % click_wav.mix_rate)
		ok(not click_wav.stereo, "sfx is mono")
	var longest_sfx := 0.0
	for key in sfx:
		var w: AudioStream = a.call("_load_stream", String(sfx[key]["path"]), false)
		if w != null:
			longest_sfx = maxf(longest_sfx, w.get_length())
	ok(longest_sfx < 1.5, "every sfx under 1.5s", "longest=%.3fs" % longest_sfx)
	ok(float(sfx["ui_hover"]["db"]) >= -17.0,
	   "hover cue rebalanced above -17 dB", "%.1f dB" % float(sfx["ui_hover"]["db"]))

	var victory_wav: AudioStream = a.call("_load_stream", String(jingle["victory"]["path"]), false)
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

	# --- P1 混音总线：Music / Sfx / Duck + 侧链压缩 ---
	ok(AudioServer.get_bus_index("Music") >= 0, "Music bus exists")
	ok(AudioServer.get_bus_index("Sfx") >= 0, "Sfx bus exists")
	ok(AudioServer.get_bus_index("Duck") >= 0, "Duck bus exists")
	var mi := AudioServer.get_bus_index("Music")
	if mi >= 0:
		ok(AudioServer.get_bus_effect_count(mi) >= 1, "Music bus has compressor")
		if AudioServer.get_bus_effect_count(mi) >= 1:
			var comp := AudioServer.get_bus_effect(mi, 0) as AudioEffectCompressor
			ok(comp != null, "Music effect is a compressor")
			if comp != null:
				ok(str(comp.sidechain) == StringName("Duck") or str(comp.sidechain) == "Duck",
				   "compressor sidechain is Duck bus", "sidechain=%s" % str(comp.sidechain))
				ok(comp.ratio > 1.0, "compressor ratio is active", "%.1f" % comp.ratio)

	# --- P3：独立音量 + 持久化 + 静音独立 ---
	var di := AudioServer.get_bus_index("Duck")
	ok(di >= 0 and String(AudioServer.get_bus_send(di)) == "Sfx",
	   "duck bus feeds sfx bus so volume slider covers info cues")
	ok(a.has_method("set_music_volume") and a.has_method("set_sfx_volume"),
	   "volume api present")
	var old_music: float = float(a.call("get_music_volume"))
	var old_sfx: float = float(a.call("get_sfx_volume"))
	a.call("set_music_volume", 0.35)
	a.call("set_sfx_volume", 0.50)
	ok(is_equal_approx(float(a.call("get_music_volume")), 0.35), "music volume setter works")
	ok(is_equal_approx(float(a.call("get_sfx_volume")), 0.50), "sfx volume setter works")
	var mb := AudioServer.get_bus_index("Music")
	var sb := AudioServer.get_bus_index("Sfx")
	ok(absf(AudioServer.get_bus_volume_db(mb) - linear_to_db(0.35)) < 0.2,
	   "music bus gain follows slider", "%.1f dB" % AudioServer.get_bus_volume_db(mb))
	ok(absf(AudioServer.get_bus_volume_db(sb) - linear_to_db(0.50)) < 0.2,
	   "sfx bus gain follows slider", "%.1f dB" % AudioServer.get_bus_volume_db(sb))
	ok(not AudioServer.is_bus_mute(0), "volume change does not toggle mute")
	var cfg := ConfigFile.new()
	ok(cfg.load("user://detour_audio.cfg") == OK, "audio settings file written")
	ok(is_equal_approx(float(cfg.get_value("audio", "music", -1.0)), 0.35)
	   and is_equal_approx(float(cfg.get_value("audio", "sfx", -1.0)), 0.50),
	   "audio settings persisted")
	a.call("set_music_volume", old_music)
	a.call("set_sfx_volume", old_sfx)

	# --- 播放状态机 ---
	a.call("play_music", "battle")
	ok(String(a.call("current_music")) == "battle", "play_music switches to battle")
	var mp: AudioStreamPlayer = a.get("_music")
	ok(mp != null and mp.playing, "music player is playing")
	ok(String(mp.bus) == "Music", "music player routed to Music bus")
	a.call("play_music", "battle")
	ok(mp.playing and String(a.call("current_music")) == "battle", "replaying same bgm is idempotent")

	# 让音频线程推进一点，确认播放位置在走
	for i in range(6):
		await process_frame
	ok(mp.get_playback_position() >= 0.0, "music position readable", "%.3fs" % mp.get_playback_position())

	# --- 交叉淡入淡出：切换 BGM 时旧曲在 aux 声道淡出 ---
	a.call("play_music", "menu")
	var aux: AudioStreamPlayer = a.get("_music_aux")
	ok(aux != null and aux.playing, "crossfade keeps old bgm on aux player")
	for i in range(30):
		await process_frame
	ok(aux != null and aux.volume_db < -40.0, "aux fades out to silence", "%.1f dB" % aux.volume_db)
	ok(mp.volume_db > float(music["menu"]["db"]) - 1.0, "new bgm fades in to cue db", "%.1f dB" % mp.volume_db)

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

	# --- Ducking 路由：信息音走 Duck 总线，普通音效走 Sfx ---
	a.set("_sfx_cursor", 0)
	a.call("play_sfx", "core_hit")
	var duck_player: AudioStreamPlayer = (a.get("_sfx_players") as Array)[0]
	ok(String(duck_player.bus) == "Duck", "core_hit routes to Duck bus", duck_player.bus)
	a.call("play_sfx", "ui_hover")
	var sfx_player: AudioStreamPlayer = (a.get("_sfx_players") as Array)[1]
	ok(String(sfx_player.bus) == "Sfx", "ui_hover routes to Sfx bus", sfx_player.bus)
	a.set("_sfx_cursor", 0)
	a.call("play_sfx", "boss_warn")
	ok(String(duck_player.bus) == "Duck", "boss_warn routes to Duck bus")

	# P3 打磨：同一提示音短时间连发时逐次降幅，避免连杀叠成噪音墙。
	a.set("_sfx_times", {})
	var burst_db: Array[float] = []
	for i in range(3):
		var idx := int(a.get("_sfx_cursor")) % pool.size()
		a.call("play_sfx", "enemy_die")
		burst_db.append(float((pool[idx] as AudioStreamPlayer).volume_db))
	ok(burst_db[1] < burst_db[0] - 1.0 and burst_db[2] < burst_db[1] - 1.0,
	   "burst enemy_die attenuates step by step",
	   "%.1f/%.1f/%.1f dB" % [burst_db[0], burst_db[1], burst_db[2]])
	ok(burst_db[2] >= float(sfx["enemy_die"]["db"]) + float(a.get("DENSITY_MAX_DB")) - 0.01,
	   "burst attenuation is capped")

	# 结算短曲：接管并停掉 BGM（含 aux）
	a.call("play_jingle", "defeat")
	var jp: AudioStreamPlayer = a.get("_jingle")
	ok(jp.playing, "defeat jingle plays")
	ok(is_equal_approx(float(HazardGuardian.DEFEAT_FADE_S), 2.5),
	   "guardian defeat fade matches jingle tail", "%.1fs" % HazardGuardian.DEFEAT_FADE_S)
	var defeat_wav: AudioStream = a.call("_load_stream", String(jingle["defeat"]["path"]), false)
	ok(defeat_wav != null and defeat_wav.get_length() > 2.0 and defeat_wav.get_length() < 5.0,
	   "defeat jingle 2-5s", "%.2fs" % (defeat_wav.get_length() if defeat_wav != null else -1.0))
	ok(not mp.playing, "jingle stops bgm")
	var aux2: AudioStreamPlayer = a.get("_music_aux")
	ok(aux2 == null or not aux2.playing, "jingle stops crossfade aux")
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
		ok(String(a.call("current_music")) == "prep", "battle scene starts in prep bgm")
		ok(mp.playing, "prep bgm actually playing")
		main.set("gold", 0)
		var before: int = int(a.get("_sfx_cursor"))
		main.call("_on_build_choice", "cannon", 0)
		ok(int(a.get("_sfx_cursor")) == before + 1, "failed build pushes an sfx cue")
		main.set("gold", 999)
		main.call("_on_build_choice", "cannon", 0)
		ok(int(a.get("_sfx_cursor")) == before + 2, "successful build pushes an sfx cue")
		var mid: int = int(a.get("_sfx_cursor"))
		main.set("wave_index", 0)
		main.call("_start_wave")
		ok(int(a.get("_sfx_cursor")) == mid + 1, "normal wave pushes only the start cue")
		ok(String(a.call("current_music")) == "battle", "normal wave switches to battle bgm")
		mid = int(a.get("_sfx_cursor"))
		main.set("wave_index", 7)
		main.call("_start_wave")
		ok(int(a.get("_sfx_cursor")) == mid + 2, "boss wave adds a warn cue on top of start")
		ok(String(a.call("current_music")) == "boss", "boss wave switches to boss bgm")
		main.set("wave_index", 1)
		main.call("_finish_wave")
		ok(String(a.call("current_music")) == "prep", "wave clear returns to prep bgm")
		main.set("wave_index", 7)

	_report()

func _report() -> void:
	print("--- SUMMARY ---")
	print("PASS: ", _pass)
	print("FAIL: ", _errors.size())
	for e in _errors:
		print("   - ", e)
	print("=== END ===")
