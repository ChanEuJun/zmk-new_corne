#!/usr/bin/env python3
"""
Generate the right-hand nice!view animation (an original pixel bunny).

Writes:
  boards/shields/nice_view_bunny/widgets/bunny_art.c   LVGL 1-bit images
  docs/bunny-preview.png                               preview of all frames

Run from the repo root:   python3 tools/make_bunny_art.py

Each frame is drawn the way you see it on the keyboard: 68 px wide, 92 px tall
(the bottom part of the right-hand screen, under the battery / link status).
The script rotates it for the display, which is mounted sideways.

To use your own art instead, draw five 68x92 black-and-white PNGs named
sit.png, blink.png, crouch.png, hop.png, sleep.png, put them in one folder and run:
    python3 tools/make_bunny_art.py --frames path/to/folder
(needs Pillow: pip install pillow)
"""

import argparse
import math
import os
import struct
import sys
import zlib

W, H = 68, 92          # frame size as seen by you (portrait)
FRAMES = ["sit", "blink", "crouch", "hop", "sleep"]

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_C = os.path.join(ROOT, "boards/shields/nice_view_bunny/widgets/bunny_art.c")
OUT_PNG = os.path.join(ROOT, "docs/bunny-preview.png")


# --------------------------------------------------------------------------- drawing

def blank():
    return [[0] * W for _ in range(H)]          # 0 = paper, 1 = ink


def in_ellipse(x, y, cx, cy, rx, ry, angle=0.0):
    a = math.radians(angle)
    dx, dy = x - cx, y - cy
    u = dx * math.cos(a) + dy * math.sin(a)
    v = -dx * math.sin(a) + dy * math.cos(a)
    return (u / rx) ** 2 + (v / ry) ** 2 <= 1.0


def silhouette(shapes):
    """Union of ellipses -> mask."""
    m = blank()
    for y in range(H):
        for x in range(W):
            if any(in_ellipse(x + 0.5, y + 0.5, *s) for s in shapes):
                m[y][x] = 1
    return m


def outline(img, mask):
    """Ink every mask pixel that touches the outside; clear the inside."""
    for y in range(H):
        for x in range(W):
            if not mask[y][x]:
                continue
            edge = False
            for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if nx < 0 or ny < 0 or nx >= W or ny >= H or not mask[ny][nx]:
                    edge = True
            img[y][x] = 1 if edge else 0


def ellipse_ring(img, cx, cy, rx, ry, angle=0.0):
    """Thin outline of a single ellipse, drawn on top."""
    m = silhouette([(cx, cy, rx, ry, angle)])
    for y in range(H):
        for x in range(W):
            if m[y][x]:
                for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                    if not (0 <= nx < W and 0 <= ny < H) or not m[ny][nx]:
                        img[y][x] = 1
                        break


def px(img, x, y, v=1):
    if 0 <= x < W and 0 <= y < H:
        img[y][x] = v


def rect(img, x, y, w, h, v=1):
    for yy in range(y, y + h):
        for xx in range(x, x + w):
            px(img, xx, yy, v)


def text_z(img, x, y, big):
    """A little hand-drawn 'z' (sleep)."""
    s = 5 if big else 3
    for i in range(s):
        px(img, x + i, y)
        px(img, x + i, y + s - 1)
        px(img, x + s - 1 - i, y + i)


def bunny(pose):
    img = blank()
    dy = {"sit": 0, "blink": 0, "crouch": 3, "hop": -9, "sleep": 2}[pose]
    squash = pose == "crouch"
    hop = pose == "hop"

    # ground line + shadow (dotted, so it reads as "floor")
    ground = 86
    for x in range(4, W - 4, 2):
        px(img, x, ground + 3)
    sh_rx = 12 if hop else 19
    for x in range(34 - sh_rx, 34 + sh_rx + 1):
        if (x % 2) == 0:
            px(img, x, ground + 1)

    body = (34, 71 + dy, 22 if squash else 20, 12 if squash else 14)
    head = (34, 50 + dy + (2 if squash else 0), 18, 14)
    ear_len = 14 if hop else (12 if squash else 14)
    ear_y = 25 + dy + (4 if squash else 0) - (2 if hop else 0)
    tilt = 8 if hop else 14
    ear_l = (25, ear_y, 5, ear_len, -tilt)
    ear_r = (43, ear_y, 5, ear_len, tilt)
    tail = (55, 74 + dy, 4, 4)
    if hop:
        feet = [(25, 83 + dy, 5, 3), (43, 83 + dy, 5, 3)]
    else:
        feet = [(24, 84 + dy, 6, 3), (44, 84 + dy, 6, 3)]

    shapes = [body, head, ear_l, ear_r, tail] + feet
    outline(img, silhouette(shapes))

    # inner ears
    ellipse_ring(img, ear_l[0], ear_l[1] + 2, 2, ear_len - 6, ear_l[4])
    ellipse_ring(img, ear_r[0], ear_r[1] + 2, 2, ear_len - 6, ear_r[4])

    # little paws on the tummy
    hy = 67 + dy + (2 if squash else 0)
    ellipse_ring(img, 27, hy, 3, 2)
    ellipse_ring(img, 41, hy, 3, 2)

    # face
    ey = 49 + dy + (2 if squash else 0)
    if pose in ("blink", "sleep"):
        for x in range(25, 30):
            px(img, x, ey + 1)
        for x in range(39, 44):
            px(img, x, ey + 1)
        if pose == "sleep":            # closed eyes curve down
            px(img, 24, ey); px(img, 30, ey)
            px(img, 38, ey); px(img, 44, ey)
    else:
        rect(img, 26, ey - 1, 3, 4)
        rect(img, 40, ey - 1, 3, 4)
        px(img, 26, ey - 1, 0)          # eye shine
        px(img, 40, ey - 1, 0)

    # nose + mouth
    my = ey + 5
    px(img, 34, my)
    px(img, 33, my + 1); px(img, 35, my + 1)
    px(img, 32, my + 2); px(img, 36, my + 2)

    # blush hatches
    for bx in (20, 44):
        for i in range(3):
            px(img, bx + i * 2, my + 1)
            px(img, bx + i * 2 + 1, my)

    if hop:                             # motion lines
        for i, x in enumerate((10, 14, 54, 58)):
            for y in range(76, 82 + (i % 2) * 2):
                px(img, x, y + (i % 2))
    if pose == "sleep":
        text_z(img, 52, 14, False)
        text_z(img, 57, 6, True)
    return img


# --------------------------------------------------------------------------- loading user art

def load_png_frames(folder):
    try:
        from PIL import Image
    except ImportError:
        sys.exit("Pillow is needed for --frames: pip install pillow")
    frames = {}
    for name in FRAMES:
        p = os.path.join(folder, name + ".png")
        im = Image.open(p).convert("L")
        if im.size != (W, H):
            im = im.resize((W, H), Image.NEAREST)
        frames[name] = [[1 if im.getpixel((x, y)) < 128 else 0 for x in range(W)]
                        for y in range(H)]
    return frames


# --------------------------------------------------------------------------- output

def to_display(img):
    """Rotate 90 deg clockwise: you-see (68x92) -> display buffer (92x68)."""
    dw, dh = H, W
    out = [[0] * dw for _ in range(dh)]
    for vy in range(H):
        for vx in range(W):
            out[vx][(H - 1) - vy] = img[vy][vx]
    return out, dw, dh


def c_image(name, img):
    disp, dw, dh = to_display(img)
    stride = (dw + 7) // 8
    data = []
    for row in disp:
        for b in range(stride):
            byte = 0
            for bit in range(8):
                x = b * 8 + bit
                ink = row[x] if x < dw else 0
                # palette index 1 = paper, index 0 = ink
                byte = (byte << 1) | (0 if ink else 1)
            data.append(byte)
    lines = []
    for i in range(0, len(data), 16):
        lines.append("    " + ", ".join(f"0x{v:02x}" for v in data[i:i + 16]) + ",")
    body = "\n".join(lines)
    return f"""
static const LV_ATTRIBUTE_MEM_ALIGN LV_ATTRIBUTE_LARGE_CONST uint8_t bunny_{name}_map[] = {{
PALETTE
{body}
}};

const lv_img_dsc_t bunny_{name} = {{
    .header.cf = LV_IMG_CF_INDEXED_1BIT,
    .header.always_zero = 0,
    .header.reserved = 0,
    .header.w = {dw},
    .header.h = {dh},
    .data_size = {len(data) + 8},
    .data = bunny_{name}_map,
}};
"""


PALETTE = """#if CONFIG_NICE_VIEW_WIDGET_INVERTED
    0xff, 0xff, 0xff, 0xff, /* index 0: ink   */
    0x00, 0x00, 0x00, 0xff, /* index 1: paper */
#else
    0x00, 0x00, 0x00, 0xff, /* index 0: ink   */
    0xff, 0xff, 0xff, 0xff, /* index 1: paper */
#endif"""


def write_c(frames):
    parts = ["""/*
 * Right-hand nice!view animation frames: an original pixel bunny.
 * GENERATED by tools/make_bunny_art.py -- edit the script, not this file.
 * SPDX-License-Identifier: MIT
 */

#include <lvgl.h>

#ifndef LV_ATTRIBUTE_MEM_ALIGN
#define LV_ATTRIBUTE_MEM_ALIGN
#endif
"""]
    for name in FRAMES:
        parts.append(c_image(name, frames[name]).replace("PALETTE", PALETTE))
    os.makedirs(os.path.dirname(OUT_C), exist_ok=True)
    with open(OUT_C, "w") as f:
        f.write("".join(parts))


def write_png(frames, scale=3, gap=6):
    n = len(FRAMES)
    pw = (W * n + gap * (n + 1)) * scale
    ph = (H + gap * 2) * scale
    rows = []
    for y in range(ph):
        row = bytearray([0])                      # filter byte
        for x in range(pw):
            vx, vy = x // scale, y // scale
            val = 200                             # gap colour
            fi, fx = divmod(vx - gap, W + gap)
            fy = vy - gap
            if vx >= gap and 0 <= fi < n and fx < W and 0 <= fy < H:
                val = 0 if frames[FRAMES[fi]][fy][fx] else 255
            row.append(val)
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", pw, ph, 8, 0, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(OUT_PNG), exist_ok=True)
    with open(OUT_PNG, "wb") as f:
        f.write(png)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--frames", help="folder with sit/blink/crouch/hop/sleep .png (68x92)")
    args = ap.parse_args()
    frames = load_png_frames(args.frames) if args.frames else {p: bunny(p) for p in FRAMES}
    write_c(frames)
    write_png(frames)
    print("wrote", os.path.relpath(OUT_C, ROOT), "and", os.path.relpath(OUT_PNG, ROOT))


if __name__ == "__main__":
    main()
