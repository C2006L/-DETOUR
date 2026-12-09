extends Node
## V0.9 P1 音频总线：BGM 交叉淡入淡出 + BGM/SFX/Duck 分总线 + 侧链 ducking。
## 外部 API（play_music / play_sfx / play_jingle / stop_music）与 V0.7.1 完全一致；
## autoload PROCESS_MODE_ALWAYS，暂停 / 倍速 / 场景切换不断音；Web 首次交互恢复音频。

const MUSIC := {
	"menu": {"path": "res://assets/audio/music/menu_theme.ogg", "db": -13.0},
	"battle": {"path": "res://assets/audio/music/battle_theme.ogg", "db": -11.0},
}

const SFX := {
	"ui_hover": {"path": "res://assets/audio/sfx/ui_hover.wav", "db": -18.0},
	"ui_click": {"path": "res://assets/audio/sfx/ui_click.wav", "db": -11.0},
	"ui_confirm": {"path": "res://assets/audio/sfx/ui_confirm.wav", "db": -9.0},
	"build": {"path": "res://assets/audio/sfx/build.wav", "db": -7.0},
	"upgrade": {"path": "res://assets/audio/sfx/upgrade.wav", "db": -7.0},
	"sell": {"path": "res://assets/audio/sfx/sell.wav", "db": -8.0},
	"terrain": {"path": "res://assets/audio/sfx/terrain.wav", "db": -7.0},
	"wave_start": {"path": "res://assets/audio/sfx/wave_start.wav", "db": -7.0},
	"enemy_die": {"path": "res://assets/audio/sfx/enemy_die.wav", "db": -10.0},
	"core_hit": {"path": "res://assets/audio/sfx/core_hit.wav", "db": -5.0},
	"error": {"path": "res://assets/audio/sfx/error.wav", "db": -10.0},
	"boss_warn": {"path": "res://assets/audio/sfx/boss_warn.wav", "db": -7.0},
}

const JINGLE := {
	"victory": {"path": "res://assets/audio/sfx/victory.wav", "db": -5.0},
	"defeat": {"path": "res://assets/audio/sfx/defeat.wav", "db": -5.0},
}

# 只让这两个"信息音"触发侧链 ducking；普通 UI/建造音不压 BGM。
const DUCK_CUES: Array[String] = ["core_hit", "boss_warn"]

const BUS_MASTER := "Master"
const BUS_MUSIC := "Music"
const BUS_SFX := "Sfx"
const BUS_DUCK := "Duck"

const FADE_SEC := 0.35
const FADE_SILENT_DB := -60.0

# 侧链压缩参数：Duck 总线信号超过阈值时压低 Music 总线。
const DUCK_THRESHOLD_DB := -14.0
const DUCK_RATIO := 3.0
const DUCK_ATTACK_US := 3000.0
const DUCK_RELEASE_MS := 250.0

var _music: AudioStreamPlayer
var _music_aux: AudioStreamPlayer          # 交叉淡入淡出的旧曲声道
var _jingle: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cursor := 0
var _cache: Dictionary = {}
var _music_key := ""
var _music_pos := 0.0                # 记住播放头：Web 音频恢复 / 重复请求时从原处续播
var _muted := false
var _fade_tween: Tween = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	_music = _make_player("Music", -12.0, BUS_MUSIC)
	_music_aux = _make_player("MusicAux", FADE_SILENT_DB, BUS_MUSIC)
	_jingle = _make_player("Jingle", -5.0, BUS_SFX)
	for i in range(8):
		_sfx_players.append(_make_player("Sfx%d" % i, -8.0, BUS_SFX))
	_preload_all()

func _make_player(node_name: String, db: float, bus: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	p.volume_db = db
	p.bus = bus
	add_child(p)
	return p

func _setup_buses() -> void:
	_add_bus_if_missing(BUS_MUSIC)
	_add_bus_if_missing(BUS_SFX)
	_add_bus_if_missing(BUS_DUCK)
	# Music 上的压缩器以 Duck 总线为侧链：core_hit / boss_warn 触发时 BGM 让位。
	var mi := AudioServer.get_bus_index(BUS_MUSIC)
	if mi >= 0 and AudioServer.get_bus_effect_count(mi) == 0:
		var comp := AudioEffectCompressor.new()
		comp.threshold = DUCK_THRESHOLD_DB
		comp.ratio = DUCK_RATIO
		comp.attack_us = DUCK_ATTACK_US
		comp.release_ms = DUCK_RELEASE_MS
		comp.sidechain = StringName(BUS_DUCK)
		AudioServer.add_bus_effect(mi, comp)

func _add_bus_if_missing(bus_name: String) -> void:
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, BUS_MASTER)

func _preload_all() -> void:
	for key in MUSIC:
		_load_stream(String(MUSIC[key]["path"]), true)
	for key in SFX:
		_load_stream(String(SFX[key]["path"]), false)
	for key in JINGLE:
		_load_stream(String(JINGLE[key]["path"]), false)

func _load_stream(path: String, looped: bool) -> AudioStream:
	if _cache.has(path):
		return _cache[path]
	var res: Resource = load(path)
	if res == null:
		push_warning("AudioDirector: missing %s" % path)
		return null
	var stream: AudioStream
	if res is AudioStreamOggVorbis:
		# P1 BGM：Ogg 用 loop 属性循环，loop_offset 为循环起点（秒）。
		var ogg := (res as AudioStreamOggVorbis).duplicate() as AudioStreamOggVorbis
		ogg.loop = looped
		ogg.loop_offset = 0.0
		stream = ogg
	elif res is AudioStreamWAV:
		var wav := (res as AudioStreamWAV).duplicate() as AudioStreamWAV
		if looped:
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_begin = 0
			# loop_end 以帧为单位，按解码后时长换算，避免导入格式变化后算成半个循环。
			var frames := int(round(wav.get_length() * float(maxi(1, wav.mix_rate))))
			wav.loop_end = maxi(1, frames)
		stream = wav
	else:
		push_warning("AudioDirector: unsupported stream %s" % path)
		return null
	_cache[path] = stream
	return stream

func play_music(key: String) -> void:
	if not MUSIC.has(key):
		return
	var info: Dictionary = MUSIC[key]
	var stream := _load_stream(String(info["path"]), true)
	if stream == null:
		return
	# 同曲重复请求：正在播就幂等；被系统挂起后则从记录的播放头续播，
	# 不能从头开始——那正是"菜单音乐放一小段又重来"的第二个成因。
	if _music_key == key and _music.stream != null:
		if _music.playing:
			return
		if _music.stream == stream and _music_pos > 0.05:
			_music.volume_db = float(info.get("db", -12.0))
			_music.play(_music_pos)
			return
	if _jingle.playing:
		_jingle.stop()
	_kill_fade()
	# 交叉淡入淡出：旧曲转到 aux 声道并淡出，新曲在主声道从静音淡入。
	if _music.playing and _music.stream != null:
		_music_aux.stop()
		_music_aux.stream = _music.stream
		_music_aux.volume_db = _music.volume_db
		_music_aux.play()
		_fade_to(_music_aux, FADE_SILENT_DB, FADE_SEC, true)
	_music.stream = stream
	_music.volume_db = FADE_SILENT_DB
	_music.play()
	_fade_to(_music, float(info.get("db", -12.0)), FADE_SEC, false)
	_music_key = key
	_music_pos = 0.0

func stop_music() -> void:
	_kill_fade()
	_music.stop()
	_music_aux.stop()
	_music_key = ""
	_music_pos = 0.0

func play_jingle(key: String) -> void:
	if not JINGLE.has(key):
		return
	var info: Dictionary = JINGLE[key]
	var stream := _load_stream(String(info["path"]), false)
	if stream == null:
		return
	_kill_fade()
	_music.stop()
	_music_aux.stop()
	_music_key = ""
	_music_pos = 0.0
	_jingle.stream = stream
	_jingle.volume_db = float(info.get("db", -5.0))
	_jingle.play()

func play_sfx(key: String, pitch_jitter: float = 0.0) -> void:
	if not SFX.has(key):
		return
	var info: Dictionary = SFX[key]
	var stream := _load_stream(String(info["path"]), false)
	if stream == null:
		return
	var p := _sfx_players[_sfx_cursor % _sfx_players.size()]
	_sfx_cursor += 1
	# 信息音走 Duck 总线触发侧链；其余走普通 SFX 总线。
	p.bus = BUS_DUCK if DUCK_CUES.has(key) else BUS_SFX
	p.stream = stream
	p.volume_db = float(info.get("db", -8.0))
	p.pitch_scale = 1.0 + randf_range(-pitch_jitter, pitch_jitter)
	p.play()

func toggle_mute() -> bool:
	_muted = not _muted
	AudioServer.set_bus_mute(0, _muted)
	return _muted

func set_muted(value: bool) -> void:
	_muted = value
	AudioServer.set_bus_mute(0, _muted)

func is_muted() -> bool:
	return _muted

func current_music() -> String:
	return _music_key

func has_stream(path: String) -> bool:
	return _cache.has(path)

func _fade_to(player: AudioStreamPlayer, target_db: float, duration: float, stop_after: bool) -> void:
	var tw := create_tween()
	tw.tween_property(player, "volume_db", target_db, duration)
	if stop_after:
		tw.tween_callback(func() -> void: player.stop())
	if not stop_after:
		_fade_tween = tw

func _kill_fade() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null

func _process(_delta: float) -> void:
	if _music != null and _music.playing:
		_music_pos = _music.get_playback_position()

func _input(_event: InputEvent) -> void:
	# Web 首次交互前浏览器会挂起 AudioContext；第一次点击/按键后从原位置恢复 BGM。
	if _music.stream != null and not _music.playing and _music_key != "" and not _muted:
		var resume_at := mini(maxf(_music_pos, 0.0),
				maxf(0.0, _music.stream.get_length() - 0.001))
		_music.play(resume_at)
