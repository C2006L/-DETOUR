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

V0.9 P2 听感修复
----------------
  - 菜单曲重建为「整段可循环」：取消开头 2 小节只有 pad 的能量空档，
    让低音/arp/鼓组从第一小节即以低电平进入，末小节衰减回同一织体；
    循环点用 0.75 s 的尾音交叠替代 30 ms 淡入。战斗曲不动。
  - 14 个 SFX + 2 个 Jingle 全部重制：带限扫频、分段噪声、柔性瞬态与
    逐条峰值目标，去掉 22.05 kHz 下方波蜂鸣与齐峰值造成的刺耳感。
  - --check/--verify 增加声学体检：首尾静音、直流偏移、削波、循环能量比。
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
    "prep_bpm": 96,
    "boss_bpm": 156,
    "menu_peak": 0.82,
    "battle_peak": 0.86,
    "prep_peak": 0.72,
    "boss_peak": 0.88,
    "sfx_peak": 0.85,
    "loop_fade_s": 0.030,     # 默认循环点淡化（战斗曲沿用 P1 参数）
    "menu_loop_fade_s": 0.75, # 菜单曲：用尾音交叠代替短淡入，避免循环"喘气"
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


def render_sweep(buf: list[float], sr: int, start_s: float, dur_s: float,
                 f0: float, f1: float, amp: float, wave: str = "sine",
                 attack: float = 0.004, decay: float = 12.0,
                 partials: tuple[tuple[float, float], ...] = ((1.0, 1.0),),
                 cutoff: float = 1.0) -> None:
    """带限扫频音：相位连续的频率滑移 + 指数包络 + 可选少量谐波。

    SFX 不再直接用裸方波/锯齿做主体：22.05 kHz 下高次谐波会折叠成刺耳
    噪点。这里只保留少量低次谐波，并按频率归一，听感更接近真实撞击/铃音。
    """
    start = int(start_s * sr)
    n = min(int(dur_s * sr), len(buf) - start)
    if n <= 0 or f0 <= 0.0 or f1 <= 0.0:
        return
    tab = _TABLES[wave]
    phase = 0.0
    lp = 0.0
    k = max(0.001, min(1.0, cutoff))
    ratio = f1 / f0
    for i in range(n):
        t = i / sr
        env = min(1.0, t / attack) * math.exp(-t * decay)
        if env > 0.0008:
            f = f0 * (ratio ** (t / dur_s))
            x = 0.0
            for mul, gain in partials:
                if f * mul < sr * 0.45:  # 折叠保护：不产生别名谐波
                    x += gain * _osc(phase * mul, tab)
            lp += k * (x - lp)
            buf[start + i] += lp * env * amp
        phase = (phase + f0 * (ratio ** (t / dur_s)) / sr) % 1.0


def render_band_noise(buf: list[float], sr: int, start_s: float, dur: float,
                      amp: float, rng: RNG, f_lo: float, f_hi: float,
                      attack: float = 0.002, decay: float = 22.0) -> None:
    """两级一阶滤波的带通噪声：比全白噪声更接近“咔哒/摩擦/气流”。"""
    start = int(start_s * sr)
    n = min(int(dur * sr), len(buf) - start)
    if n <= 0:
        return
    a_hi = 1.0 - math.exp(-2.0 * math.pi * min(f_hi, sr * 0.45) / sr)
    a_lo = 1.0 - math.exp(-2.0 * math.pi * min(f_lo, sr * 0.45) / sr)
    hi = 0.0
    lo = 0.0
    for i in range(n):
        t = i / sr
        x = rng.uniform(-1.0, 1.0)
        hi += a_hi * (x - hi)
        lo += a_lo * (hi - lo)
        env = min(1.0, t / attack) * math.exp(-t * decay)
        buf[start + i] += (hi - lo) * env * amp


def finish_sfx(buf: list[float], sr: int, frames: int,
               peak: float) -> list[float]:
    """去直流 + 4 ms 首尾淡变（杜绝爆音）+ 按场景设定峰值。"""
    out = buf[:frames]
    if not out:
        return out
    dc = sum(out) / len(out)
    if abs(dc) > 1e-6:
        out = [x - dc for x in out]
    fade = max(2, int(sr * 0.004))
    fade = min(fade, len(out) // 4)
    for i in range(fade):
        w = i / fade
        out[i] *= w
        out[-1 - i] *= w
    top = max(abs(x) for x in out)
    if top > 0.0:
        gain = peak / top
        out = [x * gain for x in out]
    return out


def finalize(buf: list[float], sr: int, frames: int, loop: bool,
             peak: float, fade_s: float | None = None) -> list[float]:
    """循环点交叉淡化 + 峰值归一。frames 是最终输出帧数。

    loop 时 buf[frames:] 是"下一周期开始"的真实延续（pad 尾音等），
    交叠它而不是淡入静音，循环点才没有能量塌陷。
    """
    if loop:
        fade = int(sr * (STYLE["loop_fade_s"] if fade_s is None else fade_s))
        fade = min(fade, frames // 8, max(0, len(buf) - frames))
        if fade > 1:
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
    """主菜单：Am-F-C-G，8 小节整段循环。

    P1 的问题是前两小节只有 pad，回到循环点时能量骤降 ~3 倍，听感像暂停。
    现在所有织体从第一小节即以低电平进入，末小节回落到同一密度；
    pad 跨小节重叠，0.75 s 尾音交叠保证样本级连续。
    """
    frames = int(round(378000 * sr / LEGACY_RATE))
    beat = 60.0 / STYLE["menu_bpm"]
    fade_s = STYLE["menu_loop_fade_s"]
    extra = int(sr * (fade_s + 0.4)) + 16
    buf = [0.0] * (frames + extra)
    rng = RNG(0x4D454E55)  # "MENU"
    chords = ([57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62])
    # 每小节的织体密度：开头/结尾低，中段保持克制但连贯。
    bass_gain = (0.80, 0.90, 1.0, 1.0, 1.0, 1.0, 0.75, 0.50)
    arp_gain = (0.75, 0.85, 1.0, 1.0, 1.0, 0.95, 0.70, 0.45)
    drum_gain = (0.75, 0.85, 1.0, 1.0, 1.0, 1.0, 0.60, 0.35)
    for bar in range(8):
        t0 = bar * 4.0 * beat
        ch = chords[bar % 4]
        # pad 跨小节叠尾：release 从下一小节之后才结束，不再每 4 拍喘一口气。
        for note in ch:
            render_osc(buf, sr, t0, 4.0 * beat + 0.42, midi_hz(note - 12), 0.040,
                       "saw", 0.25, 0.35, 0.78, 0.55, STYLE["pad_cutoff"], 7.0)
        # sub bass：每拍根音，第一小节也在，只是音量低。
        for k in range(4):
            render_osc(buf, sr, t0 + k * beat, beat * 0.90,
                       midi_hz(ch[0] - 24), 0.17 * bass_gain[bar], "triangle",
                       0.012, 0.30, 0.55, 0.15, STYLE["bass_cutoff"])
        # arp：八分音符 pluck，低电平开场而不是静默两小节。
        for k in range(8):
            note = ch[k % 3] + 12 + (12 if k == 7 else 0)
            render_osc(buf, sr, t0 + k * beat * 0.5, beat * 0.44,
                       midi_hz(note), 0.072 * arp_gain[bar], "square",
                       0.002, 0.10, 0.10, 0.06, STYLE["arp_cutoff"])
        for k in (0, 2):
            render_kick(buf, sr, t0 + k * beat, 0.40 * drum_gain[bar], 0.28)
        for k in range(8):
            render_noise(buf, sr, t0 + k * beat * 0.5, 0.040,
                         0.048 * drum_gain[bar], rng, 55.0, 0.02, True)
    apply_echo(buf, sr, beat * 0.75, 0.20)
    return finalize(buf, sr, frames, True, STYLE["menu_peak"], fade_s)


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


def render_prep(sr: int) -> list[float]:
    """准备期：Am-F-C-G / 96 BPM，低强度脉冲 + 远处 arp，留出规划空间。"""
    frames = int(round(441000 * sr / LEGACY_RATE))
    beat = 60.0 / STYLE["prep_bpm"]
    fade_s = 0.60
    extra = int(sr * (fade_s + 0.4)) + 16
    buf = [0.0] * (frames + extra)
    rng = RNG(0x50524550)  # "PREP"
    chords = ([57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62])
    gains = (0.86, 0.92, 1.0, 0.94, 1.0, 0.92, 0.96, 0.88)
    for bar in range(8):
        t0 = bar * 4.0 * beat
        ch = chords[bar % 4]
        g = gains[bar]
        for note in ch:
            render_osc(buf, sr, t0, 4.0 * beat + 0.40, midi_hz(note - 12), 0.046,
                       "saw", 0.40, 0.40, 0.72, 0.52, STYLE["pad_cutoff"], 8.0)
        for k in (0, 2):
            render_osc(buf, sr, t0 + k * beat, beat * 1.55,
                       midi_hz(ch[0] - 24), 0.17 * g, "triangle",
                       0.030, 0.36, 0.55, 0.24, STYLE["bass_cutoff"])
        for k in (0, 2, 4, 6):
            note = ch[(k // 2) % 3] + 12
            render_osc(buf, sr, t0 + k * beat * 0.5, beat * 0.70,
                       midi_hz(note), 0.050 * g, "square",
                       0.010, 0.20, 0.14, 0.16, STYLE["arp_cutoff"] * 0.7)
        render_kick(buf, sr, t0, 0.30 * g, 0.30)
        render_noise(buf, sr, t0 + 2 * beat, 0.05, 0.030 * g,
                     rng, 80.0, 0.015, True)
    apply_echo(buf, sr, beat, 0.16)
    return finalize(buf, sr, frames, True, STYLE["prep_peak"], fade_s)


def render_boss(sr: int) -> list[float]:
    """BOSS：Dm-Bb-F-C / 156 BPM，密集低音 + 警报式高音 + 重鼓，8 小节循环。"""
    frames = int(round(271385 * sr / LEGACY_RATE))
    beat = 60.0 / STYLE["boss_bpm"]
    fade_s = 0.50
    extra = int(sr * (fade_s + 0.4)) + 16
    buf = [0.0] * (frames + extra)
    rng = RNG(0x424F5353)  # "BOSS"
    chords = ([50, 53, 57], [46, 50, 53], [53, 57, 60], [48, 52, 55])
    for bar in range(8):
        t0 = bar * 4.0 * beat
        ch = chords[bar % 4]
        for note in ch:
            render_osc(buf, sr, t0, 4.0 * beat + 0.35, midi_hz(note - 12), 0.038,
                       "saw", 0.10, 0.25, 0.70, 0.32, STYLE["pad_cutoff"] * 1.6, 11.0)
        for k in range(8):
            render_osc(buf, sr, t0 + k * beat * 0.5, beat * 0.44,
                       midi_hz(ch[0] - 24), 0.24, "saw",
                       0.003, 0.14, 0.58, 0.07, STYLE["bass_cutoff"], 6.0)
        for k in range(16):
            note = ch[k % 3] + 12 + (12 if k in (7, 15) else 0)
            render_osc(buf, sr, t0 + k * beat * 0.25, beat * 0.22,
                       midi_hz(note), 0.065, "square",
                       0.001, 0.07, 0.08, 0.04, STYLE["arp_cutoff"] * 1.4)
        for k in range(4):
            render_kick(buf, sr, t0 + k * beat, 0.60 if k in (0, 2) else 0.48, 0.27)
        for k in (1, 3):
            render_noise(buf, sr, t0 + k * beat, 0.12, 0.24, rng, 22.0, 0.12, True)
            render_osc(buf, sr, t0 + k * beat, 0.10, 185.0, 0.11, "triangle",
                       0.001, 0.06, 0.05, 0.04)
        for k in range(8):
            render_noise(buf, sr, t0 + k * beat * 0.5, 0.030, 0.085,
                         rng, 70.0, 0.015, True)
        # 每两小节一次的低频警报滑音，强化 BOSS 压迫感。
        if bar % 2 == 0:
            render_osc(buf, sr, t0, 1.6 * beat, 82.0, 0.14, "triangle",
                       0.08, 0.30, 0.60, 0.30, STYLE["bass_cutoff"] * 0.8)
    apply_echo(buf, sr, beat * 0.5, 0.12)
    return finalize(buf, sr, frames, True, STYLE["boss_peak"], fade_s)


# ---------------------------------------------------------------------------
# SFX：保持原有功能/时长，替换为风格 A 音色
# ---------------------------------------------------------------------------

def _sfx_buf(frames: int) -> list[float]:
    return [0.0] * frames


# 逐条峰值目标：避免旧版"所有音效都归一到 0.85"导致的层级扁平与刺耳。
SFX_PEAK = {
    "ui_hover": 0.42, "ui_click": 0.62, "ui_confirm": 0.62,
    "build": 0.68, "upgrade": 0.62, "sell": 0.60, "terrain": 0.62,
    "wave_start": 0.72, "enemy_die": 0.65, "core_hit": 0.80,
    "error": 0.50, "boss_warn": 0.70, "victory": 0.76, "defeat": 0.72,
}


def sfx_ui_hover(sr: int, frames: int) -> list[float]:
    """极轻的玻璃触点：不再是 880 Hz 尖嘀。"""
    b = _sfx_buf(frames)
    rng = RNG(0x484F5645)
    render_sweep(b, sr, 0, 0.10, 1046.0, 988.0, 0.80, "sine", 0.004, 26.0)
    render_sweep(b, sr, 0, 0.07, 1568.0, 1480.0, 0.22, "sine", 0.003, 38.0)
    render_band_noise(b, sr, 0, 0.012, 0.10, rng, 2600.0, 8000.0, 0.001, 120.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["ui_hover"])


def sfx_ui_click(sr: int, frames: int) -> list[float]:
    """短促机械点击：带通瞬态 + 下滑基音，没有方波边沿。"""
    b = _sfx_buf(frames)
    rng = RNG(0x434C4943)
    render_band_noise(b, sr, 0, 0.022, 0.85, rng, 900.0, 4200.0, 0.001, 110.0)
    render_sweep(b, sr, 0, 0.055, 520.0, 260.0, 0.55, "sine", 0.002, 45.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["ui_click"])


def sfx_ui_confirm(sr: int, frames: int) -> list[float]:
    """两音上行铃音，柔起柔落。"""
    b = _sfx_buf(frames)
    rng = RNG(0x434F4E46)
    render_sweep(b, sr, 0, 0.14, 660.0, 660.0, 0.65, "sine", 0.005, 16.0,
                 partials=((1.0, 1.0), (2.0, 0.18)))
    render_sweep(b, sr, 0.085, 0.135, 990.0, 990.0, 0.55, "sine", 0.004, 14.0,
                 partials=((1.0, 1.0), (2.0, 0.12)))
    render_band_noise(b, sr, 0, 0.012, 0.12, rng, 1800.0, 6500.0, 0.001, 120.0)
    apply_echo(b, sr, 0.06, 0.12)
    return finish_sfx(b, sr, frames, SFX_PEAK["ui_confirm"])


def sfx_build(sr: int, frames: int) -> list[float]:
    """安装到位：低频落座 + 轻度金属叩击 + 紧凑确认音。"""
    b = _sfx_buf(frames)
    rng = RNG(0x4255494C)
    render_sweep(b, sr, 0, 0.13, 145.0, 72.0, 1.00, "sine", 0.003, 22.0)
    render_band_noise(b, sr, 0, 0.075, 0.45, rng, 240.0, 1900.0, 0.002, 26.0)
    for i, n in enumerate((57, 64, 69)):
        f = midi_hz(n)
        render_sweep(b, sr, 0.035 + i * 0.045, 0.13, f * 1.02, f, 0.32, "sine",
                     0.004, 16.0, partials=((1.0, 1.0), (2.0, 0.15)))
    return finish_sfx(b, sr, frames, SFX_PEAK["build"])


def sfx_upgrade(sr: int, frames: int) -> list[float]:
    """五音上行，薄泛音 + 短尾，不用锯齿蜂鸣。"""
    b = _sfx_buf(frames)
    for i, n in enumerate((60, 64, 67, 72, 76)):
        f = midi_hz(n)
        render_sweep(b, sr, i * 0.045, 0.22, f * 0.997, f, 0.42, "sine",
                     0.005, 11.0, partials=((1.0, 1.0), (2.0, 0.22)))
    apply_echo(b, sr, 0.055, 0.18)
    return finish_sfx(b, sr, frames, SFX_PEAK["upgrade"])


def sfx_sell(sr: int, frames: int) -> list[float]:
    """三音下行，带一点轻脆的回收质感。"""
    b = _sfx_buf(frames)
    rng = RNG(0x53454C4C)
    for i, n in enumerate((72, 67, 60)):
        f = midi_hz(n)
        render_sweep(b, sr, i * 0.065, 0.17, f * 1.01, f, 0.52, "triangle",
                     0.004, 14.0)
        render_band_noise(b, sr, i * 0.065, 0.018, 0.10, rng, 2500.0, 7000.0,
                          0.001, 120.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["sell"])


def sfx_terrain(sr: int, frames: int) -> list[float]:
    """地形改造：闷响 + 碎石摩擦，不是全白噪声轰鸣。"""
    b = _sfx_buf(frames)
    rng = RNG(0x54455252)
    render_sweep(b, sr, 0, 0.20, 110.0, 62.0, 0.95, "sine", 0.006, 13.0)
    render_band_noise(b, sr, 0, 0.24, 0.75, rng, 140.0, 1100.0, 0.006, 11.0)
    render_band_noise(b, sr, 0.02, 0.12, 0.25, rng, 600.0, 3200.0, 0.004, 22.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["terrain"])


def sfx_wave_start(sr: int, frames: int) -> list[float]:
    """开场：低频预警 + 双音上行号角 + 气流尾音，辨识度高但不刺耳。"""
    b = _sfx_buf(frames)
    rng = RNG(0x57415645)
    render_sweep(b, sr, 0, 0.30, 86.0, 52.0, 1.15, "sine", 0.006, 10.0)
    render_band_noise(b, sr, 0, 0.10, 0.35, rng, 180.0, 2400.0, 0.004, 24.0)
    for i, (f0, f1) in enumerate(((220.0, 330.0), (330.0, 440.0))):
        render_sweep(b, sr, 0.08 + i * 0.10, 0.30, f0, f1, 0.50, "sine",
                     0.020, 7.0, partials=((1.0, 1.0), (2.0, 0.25)))
    render_band_noise(b, sr, 0.36, 0.16, 0.20, rng, 1200.0, 5200.0, 0.020, 12.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["wave_start"])


def sfx_enemy_die(sr: int, frames: int) -> list[float]:
    """敌人受击/倒下：短瞬态 + 明显下滑的"泄能"音，连发叠加不糊。"""
    b = _sfx_buf(frames)
    rng = RNG(0x454E454D)
    render_band_noise(b, sr, 0, 0.055, 0.85, rng, 500.0, 4200.0, 0.001, 60.0)
    render_sweep(b, sr, 0, 0.19, 520.0, 105.0, 0.85, "triangle", 0.002, 17.0,
                 partials=((1.0, 1.0), (2.0, 0.25)))
    render_sweep(b, sr, 0.05, 0.16, 260.0, 78.0, 0.35, "sine", 0.004, 20.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["enemy_die"])


def sfx_core_hit(sr: int, frames: int) -> list[float]:
    """核心受击：深冲击 + 低频残余，留空给侧链 ducking 的信息层。"""
    b = _sfx_buf(frames)
    rng = RNG(0x434F5245)
    render_sweep(b, sr, 0, 0.36, 92.0, 42.0, 1.25, "sine", 0.003, 9.0)
    render_band_noise(b, sr, 0, 0.12, 0.75, rng, 120.0, 2800.0, 0.001, 26.0)
    render_sweep(b, sr, 0.02, 0.25, 196.0, 150.0, 0.42, "triangle", 0.004, 12.0,
                 partials=((1.0, 1.0), (2.0, 0.22)))
    return finish_sfx(b, sr, frames, SFX_PEAK["core_hit"])


def sfx_error(sr: int, frames: int) -> list[float]:
    """双短音下行，柔和但明确；旧版双失谐方波嗡鸣已移除。"""
    b = _sfx_buf(frames)
    for i, f in enumerate((349.2, 329.6)):
        render_sweep(b, sr, i * 0.095, 0.09, f, f, 0.60, "sine", 0.004, 12.0,
                     partials=((1.0, 1.0), (2.0, 0.12)))
    return finish_sfx(b, sr, frames, SFX_PEAK["error"])


def sfx_boss_warn(sr: int, frames: int) -> list[float]:
    """BOSS 预警：两声低沉上扬警报 + 气流铺底。"""
    b = _sfx_buf(frames)
    rng = RNG(0x424F5353)
    for i, f in enumerate((110.0, 164.8)):
        render_sweep(b, sr, i * 0.10, 0.30, f, f * 1.01, 0.75, "triangle",
                     0.018, 7.0, partials=((1.0, 1.0), (2.0, 0.28)), cutoff=0.5)
    render_band_noise(b, sr, 0, 0.30, 0.25, rng, 90.0, 900.0, 0.020, 7.0)
    return finish_sfx(b, sr, frames, SFX_PEAK["boss_warn"])


def apply_jingle_tail(buf: list[float], sr: int, start_s: float,
                      end_s: float) -> None:
    """结算短曲统一在 end_s 处收束：尾音用升余弦渐隐，其后留静音。

    守护者的胜负动画（失败渐熄 2.5s）与短曲共用同一收束点，
    避免"画面已经熄灭、音乐还在响"的错位。帧数保持不变。
    """
    a = int(start_s * sr)
    b = min(int(end_s * sr), len(buf))
    for i in range(a, b):
        w = 0.5 + 0.5 * math.cos(math.pi * (i - a) / max(1, b - a - 1))
        buf[i] *= w
    for i in range(b, len(buf)):
        buf[i] = 0.0


def sfx_victory(sr: int, frames: int) -> list[float]:
    """C 大调上行 + 温暖铺底，收束但不尖锐；2.5s 与守护者庆祝同步收尾。"""
    b = _sfx_buf(frames)
    for i, n in enumerate((60, 64, 67, 72, 76, 79)):
        f = midi_hz(n)
        render_sweep(b, sr, i * 0.16, 0.72, f, f, 0.38, "sine", 0.014, 4.0,
                     partials=((1.0, 1.0), (2.0, 0.20), (3.0, 0.08)))
    for i, n in enumerate((48, 55, 64)):
        f = midi_hz(n)
        render_sweep(b, sr, 0.90, 1.70, f, f, 0.30, "triangle", 0.14, 1.9)
    apply_echo(b, sr, 0.16, 0.22)
    apply_jingle_tail(b, sr, 2.05, 2.50)
    return finish_sfx(b, sr, frames, SFX_PEAK["victory"])


def sfx_defeat(sr: int, frames: int) -> list[float]:
    """A 小调下行 + 能源渐熄，与守护者 2.5s 熄灭动画同点收束。"""
    b = _sfx_buf(frames)
    rng = RNG(0x44454645)
    for i, n in enumerate((69, 65, 62, 57, 53)):
        f = midi_hz(n)
        render_sweep(b, sr, i * 0.28, 0.85, f, f * 0.985, 0.34, "triangle",
                     0.030, 3.2, partials=((1.0, 1.0), (2.0, 0.16)))
    render_sweep(b, sr, 1.35, 1.45, midi_hz(45), midi_hz(42), 0.34, "sine",
                 0.18, 1.55)
    render_band_noise(b, sr, 0.20, 0.55, 0.14, rng, 120.0, 900.0, 0.080, 4.5)
    apply_jingle_tail(b, sr, 2.05, 2.50)
    return finish_sfx(b, sr, frames, SFX_PEAK["defeat"])


# ---------------------------------------------------------------------------
# 清单：路径 / 22050Hz 下的帧数 / 渲染器
# 帧数来自当前仓库 WAV 实测，不得随意改动。
# ---------------------------------------------------------------------------

MANIFEST = (
    ("music/menu_theme.wav", 378000, render_menu),
    ("music/battle_theme.wav", 294000, render_battle),
    ("music/prep_theme.wav", 441000, render_prep),
    ("music/boss_theme.wav", 271385, render_boss),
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


def _read_mono(path: str) -> tuple[list[float], int]:
    """读成归一化单声道浮点序列（Ogg 借 soundfile，WAV 用标准库）。"""
    if path.endswith(".ogg"):
        import soundfile as sf
        data, sr = sf.read(path, dtype="int16", always_2d=True)
        return [float(v) / 32768.0 for v in data[:, 0]], int(sr)
    with wave.open(path, "rb") as w:
        sr = w.getframerate()
        ch = w.getnchannels()
        raw = array("h")
        raw.frombytes(w.readframes(w.getnframes()))
        if sys.byteorder != "little":
            raw.byteswap()
        if ch == 1:
            return [float(v) / 32768.0 for v in raw], sr
        return [float(raw[i]) / 32768.0 for i in range(0, len(raw), ch)], sr


def _rms(xs: list[float]) -> float:
    return math.sqrt(sum(x * x for x in xs) / len(xs)) if xs else 0.0


def acoustic_issues(out_dir: str, p1: bool = False) -> list[str]:
    """声学体检：循环能量/连续性、SFX 峰值层级、直流、爆音与长静音。"""
    issues: list[str] = []
    for rel, floor_ratio in (("music/menu_theme", 0.55),
                             ("music/battle_theme", 0.25),
                             ("music/prep_theme", 0.35),
                             ("music/boss_theme", 0.35)):
        path = os.path.join(out_dir, *output_name(rel + ".wav", p1).split("/"))
        if not os.path.isfile(path):
            continue
        xs, sr = _read_mono(path)
        w = sr // 2
        first = _rms(xs[:w])
        last = _rms(xs[-w:])
        ratio = first / last if last > 0.0 else 0.0
        limit = 2.6 if "menu" in rel else 2.8
        if not (floor_ratio <= ratio <= limit):
            issues.append("%s: 循环首尾能量比 %.2f 超出 [%.2f, %.2f]" %
                          (rel, ratio, floor_ratio, limit))
        if abs(xs[0] - xs[-1]) > 0.10:
            issues.append("%s: 循环边界样本跳变 %.3f（可能爆音）" %
                          (rel, abs(xs[0] - xs[-1])))

    # 结算短曲与守护者动画共用 2.5s 收束点：尾音必须在此后已经消失。
    for rel in ("sfx/victory", "sfx/defeat"):
        path = os.path.join(out_dir, *rel.split("/"))
        if not os.path.isfile(path):
            continue
        xs, sr = _read_mono(path)
        tail = xs[int(2.55 * sr):]
        if tail and max(abs(x) for x in tail) > 0.012:
            issues.append("%s: 2.5s 收束点后仍有尾音 %.3f" %
                          (rel, max(abs(x) for x in tail)))

    for rel, _frames, _fn in MANIFEST:
        if not rel.startswith("sfx/"):
            continue
        path = os.path.join(out_dir, *rel.split("/"))
        if not os.path.isfile(path):
            continue
        xs, _sr = _read_mono(path)
        peak = max(abs(x) for x in xs)
        rms = _rms(xs)
        dc = sum(xs) / len(xs)
        if peak > 0.92:
            issues.append("%s: 峰值 %.2f 接近削波" % (rel, peak))
        if rms < 0.015:
            issues.append("%s: RMS %.3f 过低（听不清）" % (rel, rms))
        if abs(dc) > 0.01:
            issues.append("%s: 直流偏移 %.3f" % (rel, dc))
        if abs(xs[0]) > 0.02 or abs(xs[-1]) > 0.02:
            issues.append("%s: 首尾样本不为零（可能爆音）" % rel)
        # 最长连续低电平段：短音效里出现长空档同样是"卡一下"。
        quiet = 0
        max_quiet = 0
        for x in xs:
            quiet = quiet + 1 if abs(x) < 0.006 else 0
            max_quiet = max(max_quiet, quiet)
        # 极短点击音的尾部自然衰减允许更长；长音效仍按 25% 卡空档。
        quiet_limit = 0.45 if len(xs) < 0.15 * _sr_of(path) else 0.25
        if max_quiet > quiet_limit * len(xs):
            issues.append("%s: 静音段 %.0f ms 过长" %
                          (rel, 1000.0 * max_quiet / _sr_of(path)))
    return issues


def _sr_of(path: str) -> int:
    if path.endswith(".ogg"):
        import soundfile as sf
        return int(sf.info(path).samplerate)
    with wave.open(path, "rb") as w:
        return w.getframerate()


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
    issues.extend(acoustic_issues(out_dir, p1))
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
        print("注意：即将覆盖 %s 下 %d 个正式音频资源。" % (AUDIO_ROOT, len(MANIFEST)))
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
        print("VERIFY PASS | 两次独立生成音频内容一致（%d/%d 解码 PCM SHA-256 匹配；"
              "WAV 为字节哈希，Ogg 忽略容器随机 serial）" % (len(hashes), len(hashes)))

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
