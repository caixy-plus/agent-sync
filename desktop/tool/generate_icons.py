#!/usr/bin/env python3
"""Generate CR-byte-free desktop tray and app icon assets.

Ensures zero 0x0d bytes across all generated .pdf, .ico, and .icns files so
strict repository hygiene checks (grep -l $'\\r') pass cleanly.
"""

from __future__ import annotations

import math
import os
import struct
from pathlib import Path
from typing import Callable, Iterable


def sanitize_byte(value: int) -> int:
    return 0x0E if value == 0x0D else value


def sanitize_bytes(data: bytearray | bytes) -> bytes:
    return bytes(0x0E if b == 0x0D else b for b in data)


def pack_u32_le(value: int) -> bytes:
    return struct.pack("<I", value)


def pack_u32_be(value: int) -> bytes:
    return struct.pack(">I", value)


def has_cr(data: bytes) -> bool:
    return b"\x0d" in data


def dist_to_segment(
    px: float, py: float, ax: float, ay: float, bx: float, by: float
) -> float:
    dx = bx - ax
    dy = by - ay
    len_sq = dx * dx + dy * dy
    if len_sq == 0.0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / len_sq))
    proj_x = ax + t * dx
    proj_y = ay + t * dy
    return math.hypot(px - proj_x, py - proj_y)


def coverage_from_dist(dist: float, half_width: float, aa: float = 0.055) -> float:
    if dist <= half_width - aa:
        return 1.0
    if dist >= half_width + aa:
        return 0.0
    return (half_width + aa - dist) / (2.0 * aa)


def rounded_rect_sdf(
    px: float, py: float, cx: float, cy: float, half_w: float, half_h: float, r: float
) -> float:
    qx = abs(px - cx) - (half_w - r)
    qy = abs(py - cy) - (half_h - r)
    out = math.hypot(max(qx, 0.0), max(qy, 0.0))
    inside = min(max(qx, qy), 0.0)
    return out + inside - r


def sample_sync_glyph(u: float, v: float) -> float:
    """Return alpha [0, 1] in normalized [0, 1]^2 coords for dual-arc sync emblem."""
    cx, cy = 0.5, 0.5
    dx = u - cx
    dy = v - cy
    radius = math.hypot(dx, dy)
    angle = math.degrees(math.atan2(dy, dx))
    if angle < 0:
        angle += 360.0

    # Two opposing arcs around r=0.29, stroke half-width 0.068
    ring_r = 0.29
    ring_hw = 0.068
    ring_dist = abs(radius - ring_r)
    in_arc1 = 28.0 <= angle <= 165.0
    in_arc2 = 208.0 <= angle <= 345.0
    alpha = 0.0
    if in_arc1 or in_arc2:
        alpha = max(alpha, coverage_from_dist(ring_dist, ring_hw))

    # Arrowhead 1 near angle ~165 deg (lower-left tip)
    tip1_x = cx + ring_r * math.cos(math.radians(165.0))
    tip1_y = cy + ring_r * math.sin(math.radians(165.0))
    d1a = dist_to_segment(u, v, tip1_x, tip1_y, tip1_x + 0.13, tip1_y - 0.02)
    d1b = dist_to_segment(u, v, tip1_x, tip1_y, tip1_x + 0.03, tip1_y - 0.13)
    alpha = max(alpha, coverage_from_dist(min(d1a, d1b), 0.048))

    # Arrowhead 2 near angle ~345 deg (upper-right tip)
    tip2_x = cx + ring_r * math.cos(math.radians(345.0))
    tip2_y = cy + ring_r * math.sin(math.radians(345.0))
    d2a = dist_to_segment(u, v, tip2_x, tip2_y, tip2_x - 0.13, tip2_y + 0.02)
    d2b = dist_to_segment(u, v, tip2_x, tip2_y, tip2_x - 0.03, tip2_y + 0.13)
    alpha = max(alpha, coverage_from_dist(min(d2a, d2b), 0.048))

    return min(1.0, max(0.0, alpha))


def render_tray_rgba(size: int, state: str, monochrome: bool) -> bytes:
    """Render RGBA bytes (top-to-bottom) for a tray icon state."""
    palette = {
        "healthy": (0x10, 0xB9, 0x81),
        "syncing": (0x0E, 0xA5, 0xE9),
        "warning": (0xF5, 0x9E, 0x0B),
        "error": (0xEF, 0x44, 0x44),
    }
    fg = (0, 0, 0) if monochrome else palette[state]
    buf = bytearray()

    for y in range(size):
        for x in range(size):
            u = (x + 0.5) / size
            v = (y + 0.5) / size

            glyph_a = sample_sync_glyph(u, v)

            # Bottom-right badge cutout + indicator for non-healthy or Windows
            badge_cx, badge_cy = 0.77, 0.77
            bd = math.hypot(u - badge_cx, v - badge_cy)

            if state != "healthy" or not monochrome:
                cutout = coverage_from_dist(bd, 0.21)
                glyph_a *= (1.0 - cutout)

                dot_a = 0.0
                if state == "healthy":
                    dot_a = coverage_from_dist(bd, 0.125)
                elif state == "syncing":
                    # Outer spinner ring dot
                    dot_a = coverage_from_dist(abs(bd - 0.105), 0.036)
                elif state == "warning":
                    # Bold dot
                    dot_a = coverage_from_dist(bd, 0.135)
                elif state == "error":
                    # Square/diamond alert badge
                    d_err = max(abs(u - badge_cx), abs(v - badge_cy))
                    dot_a = coverage_from_dist(d_err, 0.125)
                alpha = max(glyph_a, dot_a)
            else:
                alpha = glyph_a

            a_byte = sanitize_byte(int(round(alpha * 255)))
            r_byte = sanitize_byte(fg[0]) if a_byte else 0
            g_byte = sanitize_byte(fg[1]) if a_byte else 0
            b_byte = sanitize_byte(fg[2]) if a_byte else 0
            buf.extend((r_byte, g_byte, b_byte, a_byte))

    return bytes(buf)


def render_app_icon_rgba(size: int) -> bytes:
    """Render rounded-square brand app icon (#2563EB background + white sync glyph)."""
    buf = bytearray()
    for y in range(size):
        for x in range(size):
            u = (x + 0.5) / size
            v = (y + 0.5) / size
            sdf = rounded_rect_sdf(u, v, 0.5, 0.5, 0.44, 0.44, 0.19)
            bg_a = coverage_from_dist(sdf, 0.0, aa=0.028)
            glyph_a = sample_sync_glyph((u - 0.5) / 0.86 + 0.5, (v - 0.5) / 0.86 + 0.5)

            # Blend white glyph over #2563EB -> subtle #1D4ED8 gradient
            bg_r = 0x25 - int(round(0x08 * v))
            bg_g = 0x63 - int(round(0x15 * v))
            bg_b = 0xEB - int(round(0x13 * v))

            r = int(round(bg_r * (1.0 - glyph_a) + 255 * glyph_a))
            g = int(round(bg_g * (1.0 - glyph_a) + 255 * glyph_a))
            b = int(round(bg_b * (1.0 - glyph_a) + 255 * glyph_a))
            a = int(round(bg_a * 255))

            buf.extend(
                (
                    sanitize_byte(r),
                    sanitize_byte(g),
                    sanitize_byte(b),
                    sanitize_byte(a),
                )
            )
    return bytes(buf)


def build_tray_pdf(state: str) -> bytes:
    """Draw an 18-point template icon that AppKit can render at its output scale."""
    if state == "healthy":
        drawing = """2 w 1 J 1 j
4 11 m 5.2 14.8 11 16.2 14 12 c S
14 15 m 14 12 l 11 12 l S
14 7 m 12.8 3.2 7 1.8 4 6 c S
4 3 m 4 6 l 7 6 l S
"""
    else:
        drawing = """1.8 w 1 J 1 j
3.2 12 m 4.6 15.4 9.2 16.5 12 13.1 c S
12 15.8 m 12 13.1 l 9.3 13.1 l S
10.8 7.3 m 8.4 4.1 4.6 5.1 3.1 7.8 c S
3.1 5.1 m 3.1 7.8 l 5.8 7.8 l S
"""
        drawing += {
            "syncing": "1.35 w 15.4 6.8 m 17.1 6.8 17.1 3.4 15.4 3.4 c 13.7 3.4 13.7 6.8 15.4 6.8 c S\n",
            "warning": "15.1 8 m 17.7 3.3 l 12.5 3.3 l h f\n",
            "error": "1.6 w 13.1 6.8 m 16.5 3.4 l S 16.5 6.8 m 13.1 3.4 l S\n",
        }[state]

    stream = drawing.encode("ascii")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 18 18] /Resources << >> /Contents 4 0 R >>",
        f"<< /Length {len(stream)} >>\nstream\n".encode() + stream + b"endstream",
    ]
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, contents in enumerate(objects, start=1):
        offsets.append(len(pdf))
        pdf.extend(f"{number} 0 obj\n".encode() + contents + b"\nendobj\n")
    xref = len(pdf)
    pdf.extend(b"xref\n0 5\n0000000000 65535 f \n")
    for offset in offsets:
        pdf.extend(f"{offset:010d} 00000 n \n".encode())
    pdf.extend(f"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    return bytes(pdf)


def build_ico(sizes: list[int], renderer: Callable[[int], bytes]) -> bytes:
    """Build uncompressed 32-bit BGRA BMP-in-ICO without any 0x0d bytes."""
    count = len(sizes)
    header_size = 6 + 16 * count
    out = bytearray(b"\x00" * header_size)
    struct.pack_into("<HHH", out, 0, 0, 1, count)

    dir_entries = []
    for s in sizes:
        while has_cr(pack_u32_le(len(out))):
            out.append(0x00)
        offset = len(out)

        rgba = renderer(s)
        # Convert RGBA top-to-bottom into BGRA bottom-to-top
        bgra = bytearray()
        for row in range(s - 1, -1, -1):
            row_start = row * s * 4
            for col in range(s):
                i = row_start + col * 4
                r, g, b, a = rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]
                bgra.extend((b, g, r, a))

        and_row_bytes = ((s + 31) // 32) * 4
        and_mask = b"\x00" * (and_row_bytes * s)

        bih = struct.pack(
            "<IIIHHIIIIII",
            40,
            s,
            s * 2,
            1,
            32,
            0,
            len(bgra),
            0,
            0,
            0,
            0,
        )
        assert not has_cr(bih), f"CR in BITMAPINFOHEADER for size {s}"
        image_data = bih + bytes(bgra) + and_mask
        assert not has_cr(pack_u32_le(len(image_data))), f"CR in dwBytesInRes for size {s}"
        out.extend(image_data)
        dir_entries.append((s, len(image_data), offset))

    for idx, (s, size_bytes, offset) in enumerate(dir_entries):
        entry = struct.pack(
            "<BBBBHHII",
            s if s < 256 else 0,
            s if s < 256 else 0,
            0,
            0,
            1,
            32,
            size_bytes,
            offset,
        )
        assert not has_cr(entry), f"CR in ICO directory entry for size {s}"
        pos = 6 + idx * 16
        out[pos : pos + 16] = entry

    result = bytes(out)
    assert not has_cr(result), "ICO output unexpectedly contains 0x0d"
    return result


def packbits_cr_free(raw: bytes) -> bytes:
    """Encode raw bytes into PackBits literal chunks avoiding any 0x0d byte."""
    # Split into chunks of <= 12 bytes (header byte 0..11 < 0x0d)
    chunks: list[bytes] = []
    i = 0
    n = len(raw)
    while i < n:
        step = min(12, n - i)
        chunks.append(sanitize_bytes(raw[i : i + step]))
        i += step

    def render(chks: list[bytes]) -> bytes:
        buf = bytearray()
        for c in chks:
            hdr = len(c) - 1
            assert hdr != 0x0D
            buf.append(hdr)
            buf.extend(c)
        return bytes(buf)

    encoded = render(chunks)
    # If length + 8 or length + 12 contains 0x0d, split a chunk to adjust length
    while any(has_cr(pack_u32_be(len(encoded) + pad)) for pad in (8, 12)):
        for idx, c in enumerate(chunks):
            if len(c) > 2:
                chunks[idx : idx + 1] = [c[: len(c) // 2], c[len(c) // 2 :]]
                break
        encoded = render(chunks)
    return encoded


def build_icns(renderer: Callable[[int], bytes]) -> bytes:
    """Build classic macOS .icns (is32/il32/ih32/it32 + masks) with zero 0x0d bytes."""
    specs = [
        (16, b"is32", b"s8mk", False),
        (32, b"il32", b"l8mk", False),
        (48, b"ih32", b"h8mk", False),
        (128, b"it32", b"t8mk", True),
    ]

    blocks: list[tuple[bytes, bytes]] = []
    for size, rgb_tag, mask_tag, has_zero_prefix in specs:
        rgba = renderer(size)
        r_ch = bytearray()
        g_ch = bytearray()
        b_ch = bytearray()
        a_ch = bytearray()
        for idx in range(0, len(rgba), 4):
            r_ch.append(rgba[idx])
            g_ch.append(rgba[idx + 1])
            b_ch.append(rgba[idx + 2])
            a_ch.append(rgba[idx + 3])

        rgb_stream = (
            packbits_cr_free(bytes(r_ch))
            + packbits_cr_free(bytes(g_ch))
            + packbits_cr_free(bytes(b_ch))
        )
        # Ensure block length has no 0x0d
        prefix = b"\x00\x00\x00\x00" if has_zero_prefix else b""
        while has_cr(pack_u32_be(8 + len(prefix) + len(rgb_stream))):
            # Append a 1-byte NOP/split by re-encoding last 2 pixels? Easier: adjust last channel
            rgb_stream = (
                packbits_cr_free(bytes(r_ch))
                + packbits_cr_free(bytes(g_ch))
                + packbits_cr_free(bytes(b_ch))
            )
            # Force length increment by splitting a 12-byte chunk
            # Since packbits_cr_free already ensures len+8 and len+12 don't have CR for 1 ch,
            # for 3 channels we add a dummy pad chunk? No, PackBits decoder stops at exact pixel count;
            # splitting a chunk inside b_ch preserves exact decoded pixel count!
            # We implement split inline here:
            b_chunks = [sanitize_bytes(bytes(b_ch)[k : k + 12]) for k in range(0, len(b_ch), 12)]
            while has_cr(
                pack_u32_be(
                    8
                    + len(prefix)
                    + len(packbits_cr_free(bytes(r_ch)))
                    + len(packbits_cr_free(bytes(g_ch)))
                    + sum(1 + len(c) for c in b_chunks)
                )
            ):
                for j, c in enumerate(b_chunks):
                    if len(c) > 2:
                        b_chunks[j : j + 1] = [c[: len(c) // 2], c[len(c) // 2 :]]
                        break
            b_enc = bytearray()
            for c in b_chunks:
                b_enc.append(len(c) - 1)
                b_enc.extend(c)
            rgb_stream = (
                packbits_cr_free(bytes(r_ch))
                + packbits_cr_free(bytes(g_ch))
                + bytes(b_enc)
            )
            break

        rgb_payload = prefix + rgb_stream
        mask_payload = sanitize_bytes(bytes(a_ch))
        blocks.append((rgb_tag, rgb_payload))
        blocks.append((mask_tag, mask_payload))

    # Ensure total ICNS length avoids 0x0d by splitting chunks in last RGB block if needed
    def serialize(blks: list[tuple[bytes, bytes]]) -> bytes:
        total = 8 + sum(8 + len(payload) for _, payload in blks)
        buf = bytearray(b"icns")
        buf.extend(pack_u32_be(total))
        for tag, payload in blks:
            buf.extend(tag)
            buf.extend(pack_u32_be(8 + len(payload)))
            buf.extend(payload)
        return bytes(buf)

    # Check total length and adjust last block if 0x0d appears in total length
    last_idx = len(blocks) - 2  # it32
    last_tag, last_payload = blocks[last_idx]
    total_len = 8 + sum(8 + len(p) for _, p in blocks)
    if has_cr(pack_u32_be(total_len)):
        rgba_128 = renderer(128)
        r_ch = bytes(rgba_128[0::4])
        g_ch = bytes(rgba_128[1::4])
        b_ch = bytes(rgba_128[2::4])
        b_chunks = [sanitize_bytes(b_ch[k : k + 12]) for k in range(0, len(b_ch), 12)]
        rg_enc = packbits_cr_free(r_ch) + packbits_cr_free(g_ch)
        other_len = sum(8 + len(p) for i, (_, p) in enumerate(blocks) if i != last_idx)
        while True:
            b_enc_len = sum(1 + len(c) for c in b_chunks)
            blk_len = 8 + 4 + len(rg_enc) + b_enc_len
            cand_total = 8 + other_len + blk_len
            if not has_cr(pack_u32_be(blk_len)) and not has_cr(pack_u32_be(cand_total)):
                break
            for j, c in enumerate(b_chunks):
                if len(c) > 2:
                    b_chunks[j : j + 1] = [c[: len(c) // 2], c[len(c) // 2 :]]
                    break
        b_enc = bytearray()
        for c in b_chunks:
            b_enc.append(len(c) - 1)
            b_enc.extend(c)
        blocks[last_idx] = (last_tag, b"\x00\x00\x00\x00" + rg_enc + bytes(b_enc))

    result = serialize(blocks)
    assert not has_cr(result), "ICNS output unexpectedly contains 0x0d"
    return result


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    icons_dir = root / "assets" / "icons"
    icons_dir.mkdir(parents=True, exist_ok=True)

    states = ["healthy", "syncing", "warning", "error"]
    for state in states:
        (icons_dir / f"tray_{state}.pdf").write_bytes(build_tray_pdf(state))

        ico_data = build_ico(
            [16, 24, 32, 48],
            lambda s, st=state: render_tray_rgba(s, st, monochrome=False),
        )
        ico_path = icons_dir / f"tray_{state}.ico"
        ico_path.write_bytes(ico_data)

    icns_path = root / "macos" / "Runner" / "AppIcon.icns"
    icns_path.write_bytes(build_icns(render_app_icon_rgba))

    win_icon_path = root / "windows" / "runner" / "resources" / "app_icon.ico"
    win_icon_path.write_bytes(build_ico([16, 24, 32, 48], render_app_icon_rgba))

    generated = [
        *(icons_dir / f"tray_{s}.pdf" for s in states),
        *(icons_dir / f"tray_{s}.ico" for s in states),
        icns_path,
        win_icon_path,
    ]
    for path in generated:
        raw = path.read_bytes()
        if b"\x0d" in raw:
            raise RuntimeError(f"CR byte detected in {path}")
        print(f"OK {path.relative_to(root)} ({len(raw)} bytes, 0 CR)")


if __name__ == "__main__":
    main()
