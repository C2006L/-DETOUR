#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""DETOUR V0.9 — 可复现音频生成管线（风格 A：深色工业科幻 + 合成器电子）。

P0 重建目标
------------
历史文档中引用的本脚本从未入库，导致现有 16 个 WAV 无法可复现地调整 / 回滚。
本文件重建该管线，并严格保持既有契约：

  1. 输出路径与 scripts/audio_director.gd 的 MUSIC / SFX / JINGLE 常量逐项一致；
  2. 输出为 PCM 16-bit WAV —— AudioDirector._load_stream() 只接受 AudioStreamWAV，
     直接改成 Ogg/MP3 会静默无声，因此格式变更属于后续 P1，不在本脚本引入；
  3. 在默认 22050 Hz 下单声道时，每个文件的采样帧数与当前仓库中的 WAV 完全相同
     （BGM 循环点、现有测试断言、文档时长均依赖这些帧数）；
  4. 全程固定随机种子、不写时间戳，重复生成逐字节一致（SHA-256 可验证）。

默认行为是「干跑」：只写入 _tools/generated/，绝不触碰 assets/audio。
只有显式传入 --apply 才会覆盖正式资源；是否需要覆盖由人工试听后决定。

P1 升级（风格 A）
----------------
  --p1：BGM 双曲改 44100Hz 立体声 Ogg Vorbis，SFX 保持 22050Hz 单声道 WAV。
  编码后端优先用 soundfile（libsndfile≥1.2，纯 pip 可装）；无 soundfile 时
  回退到 ffmpeg（PATH 或 _audio_tools/ 便携版）。Ogg 容器的 serial number
  随机导致字节流不逐字节一致，但解码 PCM 逐样本相同，因此 --verify 对 Ogg
  比对「解码后 PCM 的 SHA-256」，对 WAV 仍比对文件字节 SHA-256。

依赖：Python 3.8+ 标准库；Ogg 编码需 soundfile 或 ffmpeg 二选一。

用法
----
  python _tools/generate_audio.py --help
  python _tools/generate_audio.py --list
  python _tools/generate_audio.py                 # 生成到 _tools/generated/
  python _tools/generate_audio.py --verify        # 双次生成 + 校验和 + 契约检查
  python _tools/generate_audio.py --check         # 只检查已生成目录的契约/格式
  python _tools/generate_audio.py --apply         # 显式覆盖 assets/audio（需人工确认）
  python _tools/generate_audio.py --p1 --apply    # P1 规格正式替换
  python _tools/generate_audio.py --rate 44100 --stereo --out _tools/generated_hq
                                                  # 阶段 1 实验选项，非默认路径
"""

from __future__ import annotations

import argparse
import hashlib
import inspect
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import wave
from array import array

# ---------------------------------------------------------------------------
# 契约常量
# ---------------------------------------------------------------------------

LEGACY_RATE = 22050          # 当前仓库 WAV 的采样率
SAMPLE_WIDTH = 2             # 16-bit PCM（AudioStreamWAV 直接兼容）
PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AUDIO_ROOT = os.path.join(PROJECT_ROOT, "assets", "audio")
DIRECTOR = os.path.join(PROJECT_ROOT, "scripts", "audio_director.gd")
DEFAULT_OUT = os.path.join(PROJECT_ROOT, "_tools", "generated")

TABLE = 4096
MASK = TABLE - 1
_SIN = tuple(math.sin(2.0 * math.pi * i / TABLE) for i in range(TABLE))
_SAW = tuple(2.0 * i / TABLE - 1.0 for i in range(TABLE))
_SQR = tuple(1.0 if i < TABLE // 2 else -1.0 for i in range(TABLE))
_TRI = tuple(1.0 - 4.0 * abs(i / TABLE - 0.5) for i in range(TABLE))
_TABLES = {"sine": _SIN, "saw": _SAW, "square": _SQR, "triangle": _TRI}

# 风格 A 的设计参数集中于此，便于后续 P1 调参而不触碰运行时代码。
STYLE = {
    "name": "dark-industrial-synth",
    "menu_bpm": 112,
    "battle_bpm": 144,
    "menu_peak": 0.82,
    "battle_peak": 0.86,
    "sfx_peak": 0.85,
    "loop_fade_s": 0.030,     # 循环点交叉淡化，消除硬切 click
    "pad_cutoff": 0.035,      # 低通截止系数（每样本，越大越亮）
    "bass_cutoff": 0.11,
    "arp_cutoff": 0.18,
}


# ---------------------------------------------------------------------------
# 基础 DSP（全部确定性，无系统随机源）
# ---------------------------------------------------------------------------

class RNG:
    """LCG 伪随机，固定种子保证跨平台逐字节一致。"""

    def __init__(self, seed: int) -> None:
        self.s = (seed & 0x7FFFFFFF) or 1

    def next(self) -> float:
        self.s = (1103515245 * self.s + 12345) & 0x7FFFFFFF
        return self.s / 0x7FFFFFFF

    def uniform(self, lo: float, hi: float) -> float:
        return lo + (hi - lo) * self.next()


def midi_hz(note: float) -> float:
    return 440.0 * (2.0 ** ((note - 69.0) / 12.0))


def _osc(phase: float, table: tuple[float, ...]) -> float:
    return table[int(phase * TABLE) & MASK]


def _adsr(t: float, dur: float, a: float, d: float, s: float, r: float) -> float:
    if t < a:
        return t / a if a > 0 else 1.0
    if t < a + d:
        return 1.0 - (1.0 - s) * ((t - a) / d if d > 0 else 1.0)
    if t < dur - r:
        return s
    tail = dur - r
    if tail < 0:
        tail = 0.0
    remain = max(0.0, 1.0 - (t - tail) / r) if r > 0 else 0.0
    return s * remain


def render_osc(buf: list[float], sr: int, start_s: float, dur_s: float, freq: float,
               amp: float, wave: str = "sine", attack: float = 0.005,
               decay: float = 0.08, sustain: float = 0.6, release: float = 0.08,
               cutoff: float = 1.0, detune: float = 0.0) -> None:
    """单音振荡器 + ADSR + 一阶低通；detune（音分）产生微失谐厚度。"""
    tab = _TABLES[wave]
    start = int(start_s * sr)
    n = min(int(dur_s * sr), len(buf) - start)
    if n <= 0:
        return
    step = freq / sr
    step2 = freq * (2.0 ** (detune / 1200.0)) / sr if detune else step
    phase = 0.0
    phase2 = 0.0
    lp = 0.0
    k = max(0.001, min(1.0, cutoff))
    for i in range(n):
        t = i / sr
        env = _adsr(t, dur_s, attack, decay, sustain, release)
        if env <= 0.0:
            phase = (phase + step) % 1.0
            if detune:
                phase2 = (phase2 + step2) % 1.0
            continue
        if detune:
            x = 0.5 * (_osc(phase, tab) + _osc(phase2, tab))
            phase2 = (phase2 + step2) % 1.0
        else:
            x = _osc(phase, tab)
        lp += k * (x - lp)
        buf[start + i] += lp * env * amp
        phase = (phase + step) % 1.0


def render_kick(buf: list[float], sr: int, start_s: float, amp: float = 0.8,
                dur: float = 0.32, tune: float = 52.0) -> None:
    """808 风格底鼓：快速下滑正弦 + 软饱和。"""
    start = int(start_s * sr)
    n = min(int(dur * sr), len(buf) - start)
    if n <= 0:
        return
    phase = 0.0
    for i in range(n):
        t = i / sr
        f = tune + 130.0 * math.exp(-t * 27.0)
        phase = (phase + f / sr) % 1.0
        y = _osc(phase, _SIN) * math.exp(-t * 8.0)
        y = math.tanh(y * 1.7) * 0.82
        buf[start + i] += y * amp


def render_noise(buf: list[float], sr: int, start_s: float, dur: float, amp: float,
                 rng: RNG, decay: float = 30.0, lp_cut: float = 0.25,
                 highpass: bool = True) -> None:
    """带一阶低通 / 高通的确定性噪声，用于 hats、snare、冲击层。"""
    start = int(start_s * sr)
    n = min(int(dur * sr), len(buf) - start)
    if n <= 0:
        return
    lp = 0.0
    k = max(0.001, min(1.0, lp_cut))
    for i in range(n):
        t = i / sr
        x = rng.uniform(-1.0, 1.0)
        lp += k * (x - lp)
        y = (x - lp) if highpass else lp
        buf[start + i] += y * math.exp(-t * decay) * amp


def apply_echo(buf: list[float], sr: int, delay_s: float, amount: float) -> None:
    """单抽头延迟，给 arp / pad 增加空间感，不用外部混响 IR。"""
    d = int(delay_s * sr)
    if d <= 0 or d >= len(buf):
        return
    for i in range(d, len(buf)):
        buf[i] += buf[i - d] * amount


def finalize(buf: list[float], sr: int, frames: int, loop: bool,
             peak: float) -> list[float]:
    """循环点交叉淡化 + 峰值归一。frames 是最终输出帧数。"""
    if loop:
        fade = int(sr * STYLE["loop_fade_s"])
        fade = min(fade, frames // 8)
        if fade > 1 and len(buf) >= frames + fade:
            for i in range(fade):
                w = i / fade
                buf[i] = buf[i] * w + buf[frames + i] * (1.0 - w)
    out = buf[:frames]
    top = max((abs(x) for x in out), default=0.0)
    if top > 0.0:
        gain = peak / top
        for i in range(len(out)):
            out[i] *= gain
    return out


# ---------------------------------------------------------------------------
# BGM：风格 A
# ---------------------------------------------------------------------------

def render_menu(sr: int) -> list[float]:
    """主菜单：Am-F-C-G，克制氛围 + 稀疏 arp，8 小节无缝循环。"""
    frames = int(round(378000 * sr / LEGACY_RATE))
    beat = 60.0 / STYLE["menu_bpm"]
    extra = int(sr * STYLE["loop_fade_s"]) + 8
    buf = [0.0] * (frames + extra)
    rng = RNG(0x4D454E55)  # "MENU"
    chords = ([57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62])
    for bar in range(8):
        t0 = bar * 4.0 * beat
        ch = chords[bar % 4]
        # pad：两个微失谐锯齿，慢起慢落，低通压暗
        for note in ch:
            render_osc(buf, sr, t0, 4.0 * beat - 0.02, midi_hz(note - 12), 0.040,
                       "saw", 0.30, 0.35, 0.78, 0.45, STYLE["pad_cutoff"], 7.0)
        # sub bass：每拍根音
        if bar >= 1:
            for k in range(4):
                render_osc(buf, sr, t0 + k * beat, beat * 0.90,
                           midi_hz(ch[0] - 24), 0.17, "triangle",
                           0.012, 0.30, 0.55, 0.15, STYLE["bass_cutoff"])
        # arp：八分音符方波 pluck
        if bar >= 2:
            for k in range(8):
                note = ch[k % 3] + 12 + (12 if k == 7 else 0)
                render_osc(buf, sr, t0 + k * beat * 0.5, beat * 0.44,
                           midi_hz(note), 0.072, "square",
                           0.002, 0.10, 0.10, 0.06, STYLE["arp_cutoff"])
        if bar >= 2:
            for k in (0, 2):
                render_kick(buf, sr, t0 + k * beat, 0.40, 0.28)
            for k in range(8):
                render_noise(buf, sr, t0 + k * beat * 0.5, 0.040, 0.048,
                             rng, 55.0, 0.02, True)
    apply_echo(buf, sr, beat * 0.75, 0.20)
    return finalize(buf, sr, frames, True, STYLE["menu_peak"])


def render_battle(sr: int) -> list[float]:
    """战斗：Dm-Bb-F-C，四拍底鼓 + 八分 bass + 十六分 arp，8 小节循环。"""
    frames = int(round(294000 * sr / LEGACY_RATE))
    beat = 60.0 / STYLE["battle_bpm"]
    extra = int(sr * STYLE["loop_fade_s"]) + 8
    buf = [0.0] * (frames + extra)
    rng = RNG(0x4241544C)  # "BATL"
    chords = ([50, 53, 57], [46, 50, 53], [53, 57, 60], [48, 52, 55])
    for bar in range(8):
        t0 = bar * 4.0 * beat
        ch = chords[bar % 4]
        # 暗色 pad 垫底
        for note in ch:
            render_osc(buf, sr, t0, 4.0 * beat - 0.02, midi_hz(note - 12), 0.032,
                       "saw", 0.12, 0.25, 0.70, 0.20, STYLE["pad_cutoff"] * 1.4, 9.0)
        # 八分 bass，带轻微失谐厚度
        for k in range(8):
            render_osc(buf, sr, t0 + k * beat * 0.5, beat * 0.46,
                       midi_hz(ch[0] - 24), 0.20, "saw",
                       0.004, 0.16, 0.55, 0.08, STYLE["bass_cutoff"], 5.0)
        # 十六分 arp
        for k in range(16):
            note = ch[k % 3] + 12 + (12 if k in (7, 15) else 0)
            render_osc(buf, sr, t0 + k * beat * 0.25, beat * 0.23,
                       midi_hz(note), 0.055, "square",
                       0.001, 0.07, 0.08, 0.04, STYLE["arp_cutoff"] * 1.3)
        # 四拍底鼓 + 2/4 拍军鼓 + 八分 hats
        for k in range(4):
            render_kick(buf, sr, t0 + k * beat, 0.50 if k in (0, 2) else 0.40, 0.26)
        for k in (1, 3):
            render_noise(buf, sr, t0 + k * beat, 0.13, 0.20, rng, 22.0, 0.12, True)
            render_osc(buf, sr, t0 + k * beat, 0.10, 185.0, 0.10, "triangle",
                       0.001, 0.06, 0.05, 0.04)
        for k in range(8):
            render_noise(buf, sr, t0 + k * beat * 0.5, 0.035, 0.075,
                         rng, 70.0, 0.015, True)
    apply_echo(buf, sr, beat * 0.5, 0.13)
    return finalize(buf, sr, frames, True, STYLE["battle_peak"])


# ---------------------------------------------------------------------------
# SFX：保持原有功能/时长，替换为风格 A 音色
# ---------------------------------------------------------------------------

def _sfx_buf(frames: int) -> list[float]:
    return [0.0] * frames


def sfx_ui_hover(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    render_osc(b, sr, 0, frames / sr, midi_hz(81), 0.55, "sine", 0.002, 0.07, 0.08, 0.03)
    render_osc(b, sr, 0, frames / sr, midi_hz(88), 0.16, "triangle", 0.003, 0.06, 0.06, 0.03)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_ui_click(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    render_osc(b, sr, 0, 0.035, 660.0, 0.50, "square", 0.001, 0.02, 0.10, 0.01)
    render_osc(b, sr, 0.012, 0.075, 330.0, 0.45, "triangle", 0.002, 0.04, 0.20, 0.03)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_ui_confirm(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    render_osc(b, sr, 0, 0.10, midi_hz(72), 0.45, "triangle", 0.002, 0.05, 0.30, 0.03)
    render_osc(b, sr, 0.09, 0.13, midi_hz(79), 0.50, "sine", 0.002, 0.06, 0.25, 0.04)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_build(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x4255494C)
    render_kick(b, sr, 0, 0.30, 0.16, 90.0)
    for i, n in enumerate((57, 64, 69)):
        render_osc(b, sr, 0.03 + i * 0.055, 0.16, midi_hz(n), 0.34, "square",
                   0.002, 0.08, 0.20, 0.05, 0.30)
    render_noise(b, sr, 0, 0.05, 0.14, rng, 50.0, 0.08, True)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_upgrade(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    for i, n in enumerate((60, 64, 67, 72, 76)):
        render_osc(b, sr, i * 0.045, 0.22, midi_hz(n), 0.30, "saw",
                   0.002, 0.09, 0.20, 0.08, 0.35, 6.0)
    apply_echo(b, sr, 0.055, 0.18)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_sell(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    for i, n in enumerate((72, 67, 60)):
        render_osc(b, sr, i * 0.07, 0.18, midi_hz(n), 0.36, "triangle",
                   0.003, 0.07, 0.25, 0.06)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_terrain(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x54455252)
    render_noise(b, sr, 0, 0.26, 0.40, rng, 9.0, 0.05, False)
    render_osc(b, sr, 0, 0.28, 110.0, 0.42, "saw", 0.010, 0.12, 0.45, 0.10, 0.09)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_wave_start(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x57415645)
    render_kick(b, sr, 0, 0.62, 0.36, 60.0)
    for i, n in enumerate((50, 57, 62, 69)):
        render_osc(b, sr, 0.05 + i * 0.055, 0.30, midi_hz(n), 0.28, "square",
                   0.003, 0.10, 0.28, 0.12, 0.30)
    render_noise(b, sr, 0.42, 0.10, 0.16, rng, 30.0, 0.10, True)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_enemy_die(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x454E454D)
    render_noise(b, sr, 0, 0.20, 0.55, rng, 16.0, 0.10, True)
    render_osc(b, sr, 0, 0.10, 320.0, 0.30, "square", 0.001, 0.06, 0.10, 0.04)
    render_osc(b, sr, 0.06, 0.18, 140.0, 0.32, "triangle", 0.002, 0.09, 0.15, 0.07)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_core_hit(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x434F5245)
    render_kick(b, sr, 0, 0.78, 0.38, 48.0)
    render_noise(b, sr, 0, 0.13, 0.36, rng, 20.0, 0.08, True)
    render_osc(b, sr, 0, 0.32, 92.0, 0.34, "saw", 0.002, 0.14, 0.30, 0.14, 0.12)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_error(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    render_osc(b, sr, 0, frames / sr, 220.0, 0.42, "square", 0.002, 0.06, 0.55, 0.04)
    render_osc(b, sr, 0, frames / sr, 233.0, 0.38, "square", 0.002, 0.06, 0.55, 0.04)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_boss_warn(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    rng = RNG(0x424F5353)
    for i, f in enumerate((110.0, 164.8)):
        render_osc(b, sr, i * 0.10, 0.30, f, 0.44, "saw",
                   0.010, 0.08, 0.65, 0.09, 0.14, 8.0)
    render_noise(b, sr, 0, 0.30, 0.14, rng, 9.0, 0.06, False)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_victory(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    # C 大调上行 + 铺底，收束感
    for i, n in enumerate((60, 64, 67, 72, 76, 79)):
        render_osc(b, sr, i * 0.16, 0.75, midi_hz(n), 0.26, "saw",
                   0.010, 0.18, 0.55, 0.30, 0.28, 6.0)
    for n in (48, 55, 64):
        render_osc(b, sr, 0.95, 1.70, midi_hz(n), 0.20, "triangle",
                   0.12, 0.30, 0.75, 0.55, 0.18)
    apply_echo(b, sr, 0.16, 0.20)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


def sfx_defeat(sr: int, frames: int) -> list[float]:
    b = _sfx_buf(frames)
    # A 小调下行，能源渐熄
    for i, n in enumerate((69, 65, 62, 57, 53)):
        render_osc(b, sr, i * 0.28, 0.85, midi_hz(n), 0.25, "saw",
                   0.020, 0.25, 0.50, 0.45, 0.16, 7.0)
    render_osc(b, sr, 1.35, 1.45, midi_hz(45), 0.26, "triangle",
               0.20, 0.40, 0.55, 0.75, 0.09)
    return finalize(b, sr, frames, False, STYLE["sfx_peak"])


# ---------------------------------------------------------------------------
# 清单：路径 / 22050Hz 下的帧数 / 渲染器
# 帧数来自当前仓库 WAV 实测，不得随意改动。
# ---------------------------------------------------------------------------

MANIFEST = (
    ("music/menu_theme.wav", 378000, render_menu),
    ("music/battle_theme.wav", 294000, render_battle),
    ("sfx/ui_hover.wav", 2646, sfx_ui_hover),
    ("sfx/ui_click.wav", 1984, sfx_ui_click),
    ("sfx/ui_confirm.wav", 4851, sfx_ui_confirm),
    ("sfx/build.wav", 6615, sfx_build),
    ("sfx/upgrade.wav", 7497, sfx_upgrade),
    ("sfx/sell.wav", 7056, sfx_sell),
    ("sfx/terrain.wav", 6615, sfx_terrain),
    ("sfx/wave_start.wav", 12127, sfx_wave_start),
    ("sfx/enemy_die.wav", 5733, sfx_enemy_die),
    ("sfx/core_hit.wav", 8820, sfx_core_hit),
    ("sfx/error.wav", 4410, sfx_error),
    ("sfx/boss_warn.wav", 7938, sfx_boss_warn),
    ("sfx/victory.wav", 61739, sfx_victory),
    ("sfx/defeat.wav", 63945, sfx_defeat),
)


# ---------------------------------------------------------------------------
# 写盘 / 校验
# ---------------------------------------------------------------------------

def write_wav(path: str, samples: list[float], sr: int, stereo: bool) -> str:
    """写 PCM16 WAV。stereo 用 0.35ms Haas 偏移构建立体声宽度（P1 实验项）。"""
    os.makedirs(os.path.dirname(path), exist_ok=True)

    def q(v: float) -> int:
        v = -1.0 if v < -1.0 else (1.0 if v > 1.0 else v)
        return int(round(v * 32767.0))

    if stereo:
        d = max(1, int(sr * 0.00035))
        data = array("h")
        for i, s in enumerate(samples):
            data.append(q(s))
            data.append(q(samples[max(0, i - d)] * 0.96))
    else:
        data = array("h", (q(s) for s in samples))
    if sys.byteorder != "little":
        data.byteswap()
    with wave.open(path, "wb") as w:
        w.setnchannels(2 if stereo else 1)
        w.setsampwidth(SAMPLE_WIDTH)
        w.setframerate(sr)
        w.writeframes(data.tobytes())
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def find_ffmpeg(explicit: str | None = None) -> str | None:
    """定位 ffmpeg：显式参数 → PATH → 项目父级 _audio_tools/ 便携版。"""
    if explicit:
        return explicit if os.path.isfile(explicit) else None
    found = shutil.which("ffmpeg")
    if found:
        return found
    tools = os.path.join(os.path.dirname(PROJECT_ROOT), "_audio_tools")
    if os.path.isdir(tools):
        for dp, _dirs, files in os.walk(tools):
            for name in ("ffmpeg.exe", "ffmpeg"):
                if name in files:
                    return os.path.join(dp, name)
    return None


def _has_soundfile() -> bool:
    try:
        import soundfile  # noqa: F401
        return True
    except ImportError:
        return False


OGG_CHUNK = 65536  # 分块写入，规避 libsndfile 对大数组的栈溢出


def encode_ogg_soundfile(wav_path: str, ogg_path: str) -> str:
    """用 soundfile(libsndfile) 分块编码 Ogg Vorbis，规避一次性大数组栈溢出。

    返回编码后字节哈希（不用于确定性断言；Ogg 容器 serial 随机）。
    """
    import soundfile as sf
    os.makedirs(os.path.dirname(ogg_path), exist_ok=True)
    data, sr = sf.read(wav_path, dtype="float32", always_2d=True)
    channels = data.shape[1]
    with sf.SoundFile(ogg_path, "w", samplerate=sr, channels=channels,
                      format="OGG", subtype="VORBIS") as f:
        for i in range(0, len(data), OGG_CHUNK):
            f.write(data[i:i + OGG_CHUNK])
    with open(ogg_path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def pcm_hash(path: str) -> str:
    """解码音频到 PCM16 后取 SHA-256——Ogg 确定性的权威判据（忽略容器随机头）。"""
    if path.endswith(".ogg"):
        import soundfile as sf
        data, _sr = sf.read(path, dtype="int16")
        return hashlib.sha256(data.tobytes()).hexdigest()
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def encode_ogg_ffmpeg(ffmpeg: str, wav_path: str, ogg_path: str, quality: int = 6) -> str:
    """回退后端：ffmpeg libvorbis -qscale:a 6（约 190kbps 立体声）。"""
    os.makedirs(os.path.dirname(ogg_path), exist_ok=True)
    cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
           "-i", wav_path, "-c:a", "libvorbis", "-qscale:a", str(quality), ogg_path]
    subprocess.run(cmd, check=True)
    with open(ogg_path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def output_name(rel: str, p1: bool) -> str:
    """P1：两首 BGM 改 .ogg；SFX 仍是 .wav。"""
    if p1 and rel.startswith("music/"):
        return rel[:-4] + ".ogg"
    return rel


def generate_all(out_dir: str, sr: int, stereo: bool, p1: bool = False,
                 ffmpeg: str | None = None) -> dict[str, str]:
    hashes: dict[str, str] = {}
    for rel, frames, renderer in MANIFEST:
        # P1：BGM 强制 44100 立体声；SFX 保持 22050 单声道（低延迟、断言兼容）。
        use_sr = 44100 if (p1 and rel.startswith("music/")) else LEGACY_RATE
        use_stereo = True if (p1 and rel.startswith("music/")) else False
        target_frames = int(round(frames * use_sr / LEGACY_RATE))
        # BGM 渲染器只接收 sr；SFX 渲染器额外接收目标帧数。
        if len(inspect.signature(renderer).parameters) >= 2:
            samples = renderer(use_sr, target_frames)
        else:
            samples = renderer(use_sr)
        if len(samples) != target_frames:
            raise RuntimeError("%s: got %d samples, expected %d"
                               % (rel, len(samples), target_frames))
        out_rel = output_name(rel, p1)
        target = os.path.join(out_dir, *out_rel.split("/"))
        if out_rel.endswith(".ogg"):
            with tempfile.TemporaryDirectory(prefix="detour_ogg_src_") as tmp:
                wav_tmp = os.path.join(tmp, "src.wav")
                write_wav(wav_tmp, samples, use_sr, True)
                if _has_soundfile():
                    encode_ogg_soundfile(wav_tmp, target)
                elif ffmpeg:
                    encode_ogg_ffmpeg(ffmpeg, wav_tmp, target)
                else:
                    raise RuntimeError("P1 需要 soundfile 或 ffmpeg 作为 Ogg 编码后端")
            # Ogg 用解码 PCM 哈希作为可复现判据；WAV 用文件字节哈希。
            hashes[out_rel] = pcm_hash(target)
        else:
            write_wav(target, samples, use_sr, use_stereo)
            hashes[out_rel] = pcm_hash(target)
    return hashes


def director_paths() -> set[str]:
    if not os.path.isfile(DIRECTOR):
        raise RuntimeError("missing %s" % DIRECTOR)
    with open(DIRECTOR, "r", encoding="utf-8") as f:
        text = f.read()
    return set(re.findall(r"res://(assets/audio/[^'\"]+\.(?:wav|ogg))", text))


def check_contract(out_dir: str, p1: bool = False) -> list[str]:
    """返回问题列表，空列表表示通过。"""
    issues: list[str] = []
    names = [output_name(rel, p1) for rel, _, _ in MANIFEST]
    expected = {"assets/audio/" + name for name in names}
    referenced = director_paths()
    uncovered = sorted(referenced - expected)
    if uncovered:
        issues.append("AudioDirector 引用但生成清单缺失: " + ", ".join(uncovered))
    extra = sorted(expected - referenced)
    if extra:
        issues.append("生成清单存在但 AudioDirector 未引用: " + ", ".join(extra))
    for name in names:
        p = os.path.join(out_dir, *name.split("/"))
        if not os.path.isfile(p):
            issues.append("缺少生成文件: " + name)
            continue
        if name.endswith(".ogg"):
            with open(p, "rb") as f:
                if f.read(4) != b"OggS":
                    issues.append("%s: 缺少 OggS 头" % name)
            continue
        with wave.open(p, "rb") as w:
            if w.getsampwidth() != SAMPLE_WIDTH:
                issues.append("%s: 位深不是 16-bit" % name)
            if w.getframerate() != LEGACY_RATE:
                issues.append("%s: SFX 采样率异常 %d" % (name, w.getframerate()))
            if w.getnchannels() != 1:
                issues.append("%s: SFX 应为单声道" % name)
    return issues


def sha_of_tree(out_dir: str) -> dict[str, str]:
    result = {}
    for rel, _, _ in MANIFEST:
        p = os.path.join(out_dir, *rel.split("/"))
        with open(p, "rb") as f:
            result[rel] = hashlib.sha256(f.read()).hexdigest()
    return result


def print_table(hashes: dict[str, str]) -> None:
    for rel, _frames, _ in MANIFEST:
        name = output_name(rel, "--p1" in sys.argv)
        basis = "pcm" if name.endswith(".ogg") else "file"
        print("  %-34s [%s] sha256=%s" % (name, basis, hashes[name][:16]))


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main() -> int:
    ap = argparse.ArgumentParser(
        description="DETOUR 音频生成管线（风格 A，确定性，纯标准库）")
    ap.add_argument("--out", default=DEFAULT_OUT,
                    help="生成目录，默认 _tools/generated/（不触碰正式资源）")
    ap.add_argument("--apply", action="store_true",
                    help="显式覆盖 assets/audio/；未指定时绝不覆盖")
    ap.add_argument("--rate", type=int, default=LEGACY_RATE,
                    choices=(22050, 44100), help="采样率，默认 22050（与现网一致）")
    ap.add_argument("--stereo", action="store_true",
                    help="P0 实验：输出立体声；默认单声道以保持接口零变更")
    ap.add_argument("--p1", action="store_true",
                    help="P1 正式规格：BGM 44100Hz 立体声 Ogg，SFX 保持 22050Hz 单声道 WAV")
    ap.add_argument("--ffmpeg", default=None,
                    help="ffmpeg 可执行文件路径（--p1 用；默认自动探测）")
    ap.add_argument("--verify", action="store_true",
                    help="双次独立生成 + SHA-256 比对 + 契约检查")
    ap.add_argument("--check", action="store_true",
                    help="只检查 --out 目录的清单契约与 WAV 格式")
    ap.add_argument("--list", action="store_true", help="列出生成清单后退出")
    args = ap.parse_args()

    if args.list:
        print("风格: %s | 音源: %s | 条目: %d" % (STYLE["name"], "程序合成", len(MANIFEST)))
        for rel, frames, _ in MANIFEST:
            print("  %-30s %7d frames  %.3f s @22050"
                  % (rel, frames, frames / LEGACY_RATE))
        return 0

    if args.check:
        issues = check_contract(args.out, args.p1)
        if issues:
            for x in issues:
                print("FAIL | " + x)
            return 1
        print("CHECK PASS | 清单与 AudioDirector 引用一致，格式合法（%d 个文件，%s）"
              % (len(MANIFEST), "P1 BGM=Ogg" if args.p1 else "P0 全 WAV"))
        return 0

    if args.p1:
        ffmpeg = find_ffmpeg(args.ffmpeg)
        if not _has_soundfile() and not ffmpeg:
            print("REFUSED | --p1 需要 Ogg 编码后端：安装 soundfile，"
                  "或用 --ffmpeg 指定 / 放入 _audio_tools/")
            return 2
        args.rate = LEGACY_RATE   # P1 规格由 generate_all 内部按类型决定
        args.stereo = False
        backend = "soundfile(libsndfile)" if _has_soundfile() else ("ffmpeg: " + ffmpeg)
        print("P1 编码器: %s" % backend)
    else:
        ffmpeg = None
        if args.apply and (args.rate != LEGACY_RATE or args.stereo):
            print("REFUSED | --apply 仅允许默认 22050/mono 契约格式；"
                  "44100/stereo 属于 P1，请先 --out 到暂存目录试听。")
            return 2

    if args.apply:
        print("注意：即将覆盖 %s 下 16 个正式音频资源。" % AUDIO_ROOT)
        args.out = AUDIO_ROOT

    print("生成到: %s | %s | 风格=%s"
          % (args.out,
             "P1: BGM 44100/stereo/Ogg + SFX 22050/mono/WAV" if args.p1
             else "%d Hz / %s / WAV" % (args.rate, "stereo" if args.stereo else "mono"),
             STYLE["name"]))
    hashes = generate_all(args.out, args.rate, args.stereo, args.p1, ffmpeg)
    print_table(hashes)

    if args.verify:
        with tempfile.TemporaryDirectory(prefix="detour_audio_verify_") as tmp:
            hashes2 = generate_all(tmp, args.rate, args.stereo, args.p1, ffmpeg)
        diffs = [name for name in hashes if hashes[name] != hashes2.get(name)]
        if diffs:
            print("VERIFY FAIL | 非确定性输出: " + ", ".join(diffs))
            return 1
        print("VERIFY PASS | 两次独立生成音频内容一致（16/16 解码 PCM SHA-256 匹配；"
              "WAV 为字节哈希，Ogg 忽略容器随机 serial）")

    issues = check_contract(args.out, args.p1)
    if issues:
        for x in issues:
            print("FAIL | " + x)
        return 1
    print("CONTRACT PASS | 路径与 audio_director.gd 一致，格式可被 Godot 加载")
    print("DONE | %s" % ("已覆盖 assets/audio 正式资源" if args.apply
                         else "资源仅写入暂存目录，未改动 assets/audio"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
