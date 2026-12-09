#!/usr/bin/env python3
"""V1.1.1: 无损几何 + 贴图重编码的 GLB 优化器。

输入:  hazard_bot.glb (原始，只读)
输出:  hazard_bot_optimized.glb (独立副本)
策略:
  - 保留全部几何 bufferView (POSITION/NORMAL/UV/indices) 字节不变
  - 3 张内嵌 PNG 用 JPEG 重编码 (质量参数可调)，保持 2048x2048
  - 更新 GLB JSON 的 images.mimeType / bufferViews / buffer.byteLength
  - 原始文件绝不写入
"""
import argparse
import hashlib
import io
import json
import struct
import sys

from PIL import Image


def read_glb(path):
    with open(path, "rb") as f:
        header = f.read(12)
        magic, version, total = struct.unpack("<4sII", header)
        if magic != b"glTF" or version != 2:
            raise ValueError("not a GLB v2: %r %s" % (magic, version))
        chunks = {}
        order = []
        while f.tell() < total:
            chunk_head = f.read(8)
            if len(chunk_head) < 8:
                break
            length, ctype = struct.unpack("<I4s", chunk_head)
            data = f.read(length)
            key = "BIN" if ctype.startswith(b"BIN") else ctype.decode("ascii", errors="replace")
            chunks[key] = data
            order.append(key)
    js = json.loads(chunks["JSON"].decode("utf-8"))
    return js, chunks["BIN"], order


def align4(n):
    return (n + 3) & ~3


def write_glb(path, js, bin_data):
    js_bytes = json.dumps(js, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    # JSON chunk 用空格填充到 4 字节对齐 (GLB 规范)
    js_padded = js_bytes + b" " * (align4(len(js_bytes)) - len(js_bytes))
    bin_padded = bin_data + b"\x00" * (align4(len(bin_data)) - len(bin_data))
    total = 12 + 8 + len(js_padded) + 8 + len(bin_padded)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<I4s", len(js_padded), b"JSON"))
        f.write(js_padded)
        f.write(struct.pack("<I4s", len(bin_padded), b"BIN\x00"))
        f.write(bin_padded)
    return total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", required=True)
    ap.add_argument("--dst", required=True)
    ap.add_argument("--quality", type=int, default=92)
    ap.add_argument("--normal-quality", type=int, default=94)
    args = ap.parse_args()

    js, bin_data, order = read_glb(args.src)
    bvs = js["bufferViews"]
    images = js["images"]

    # 几何 bufferView 为 target 34962/34963；图片 bufferView 无 target。
    geom_end = max(bv.get("byteOffset", 0) + bv["byteLength"]
                   for bv in bvs if bv.get("target") is not None)
    geom_blob = bin_data[:geom_end]
    print("geometry retained: %d bytes (unmodified)" % geom_end)

    new_bin = bytearray(geom_blob)
    stats = []
    for im in images:
        bv = bvs[im["bufferView"]]
        off = bv.get("byteOffset", 0)
        raw = bin_data[off:off + bv["byteLength"]]
        pic = Image.open(io.BytesIO(raw))
        orig_size = len(raw)
        is_normal = "normal" in im.get("name", "").lower()
        q = args.normal_quality if is_normal else args.quality
        out = io.BytesIO()
        pic.convert("RGB").save(out, format="JPEG", quality=q, optimize=True,
                                subsampling=0 if is_normal else 2)
        jpg = out.getvalue()
        aligned = align4(len(new_bin))
        new_bin.extend(b"\x00" * (aligned - len(new_bin)))
        start = len(new_bin)
        new_bin.extend(jpg)
        bv["byteOffset"] = start
        bv["byteLength"] = len(jpg)
        im["mimeType"] = "image/jpeg"
        stats.append((im.get("name"), orig_size, len(jpg), pic.size, q))
        print("  %-70s %8d -> %8d bytes  %s q%d" %
              (im.get("name")[:70], orig_size, len(jpg), pic.size, q))

    js["buffers"][0]["byteLength"] = len(new_bin)
    total = write_glb(args.dst, js, bytes(new_bin))

    digest = hashlib.sha256(open(args.dst, "rb").read()).hexdigest()
    print("\nOUTPUT %s" % args.dst)
    print("  total bytes: %d" % total)
    print("  sha256: %s" % digest)
    print("  reduction: %.1f%%" % (100.0 * (1 - total / len(open(args.src, "rb").read()))))


if __name__ == "__main__":
    main()
