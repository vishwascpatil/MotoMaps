#!/usr/bin/env python3
"""
Generate MotoMaps PCB v1 designer handoff graphics & DXF (zero external deps):
  1. MotoMaps_PCB_Outline.dxf        (importable AutoCAD R12 DXF for KiCad/EasyEDA)
  2. MotoMaps_PCB_Layout_v1.png      (1:1 placement blueprint, B.Cu + F.Cu, collision-verified!)
  3. MotoMaps_PCB_Schematic_Block.png (clean 6-block electrical schematic diagram)
"""

import math
import os
import struct
import zlib

OUT = os.path.dirname(os.path.abspath(__file__))

# 5x7 crisp bitmap font (uppercase + digits + common symbols) for clean labels
FONT = {
    " ": [0x00,0x00,0x00,0x00,0x00],
    "!": [0x00,0x00,0x5F,0x00,0x00],
    "#": [0x14,0x7F,0x14,0x7F,0x14],
    "$": [0x24,0x2A,0x7F,0x2A,0x12],
    "%": [0x23,0x13,0x08,0x64,0x62],
    "&": [0x36,0x49,0x55,0x22,0x50],
    "(": [0x00,0x1C,0x22,0x41,0x00],
    ")": [0x00,0x41,0x22,0x1C,0x00],
    "*": [0x14,0x08,0x3E,0x08,0x14],
    "+": [0x08,0x08,0x3E,0x08,0x08],
    ",": [0x00,0x50,0x30,0x00,0x00],
    "-": [0x08,0x08,0x08,0x08,0x08],
    ".": [0x00,0x60,0x60,0x00,0x00],
    "/": [0x20,0x10,0x08,0x04,0x02],
    "0": [0x3E,0x51,0x49,0x45,0x3E],
    "1": [0x00,0x42,0x7F,0x40,0x00],
    "2": [0x42,0x61,0x51,0x49,0x46],
    "3": [0x21,0x41,0x45,0x4B,0x31],
    "4": [0x18,0x14,0x12,0x7F,0x10],
    "5": [0x27,0x45,0x45,0x45,0x39],
    "6": [0x3C,0x4A,0x49,0x49,0x30],
    "7": [0x01,0x71,0x09,0x05,0x03],
    "8": [0x36,0x49,0x49,0x49,0x36],
    "9": [0x06,0x49,0x49,0x29,0x1E],
    ":": [0x00,0x36,0x36,0x00,0x00],
    "<": [0x08,0x14,0x22,0x41,0x00],
    "=": [0x14,0x14,0x14,0x14,0x14],
    ">": [0x00,0x41,0x22,0x14,0x08],
    "A": [0x7E,0x11,0x11,0x11,0x7E],
    "B": [0x7F,0x49,0x49,0x49,0x36],
    "C": [0x3E,0x41,0x41,0x41,0x22],
    "D": [0x7F,0x41,0x41,0x22,0x1C],
    "E": [0x7F,0x49,0x49,0x49,0x41],
    "F": [0x7F,0x09,0x09,0x09,0x01],
    "G": [0x3E,0x41,0x49,0x49,0x7A],
    "H": [0x7F,0x08,0x08,0x08,0x7F],
    "I": [0x00,0x41,0x7F,0x41,0x00],
    "J": [0x20,0x40,0x41,0x3F,0x01],
    "K": [0x7F,0x08,0x14,0x22,0x41],
    "L": [0x7F,0x40,0x40,0x40,0x40],
    "M": [0x7F,0x02,0x0C,0x02,0x7F],
    "N": [0x7F,0x04,0x08,0x10,0x7F],
    "O": [0x3E,0x41,0x41,0x41,0x3E],
    "P": [0x7F,0x09,0x09,0x09,0x06],
    "Q": [0x3E,0x41,0x51,0x21,0x5E],
    "R": [0x7F,0x09,0x19,0x29,0x46],
    "S": [0x46,0x49,0x49,0x49,0x31],
    "T": [0x01,0x01,0x7F,0x01,0x01],
    "U": [0x3F,0x40,0x40,0x40,0x3F],
    "V": [0x1F,0x20,0x40,0x20,0x1F],
    "W": [0x3F,0x40,0x38,0x40,0x3F],
    "X": [0x63,0x14,0x08,0x14,0x63],
    "Y": [0x07,0x08,0x70,0x08,0x07],
    "Z": [0x61,0x51,0x49,0x45,0x43],
    "_": [0x40,0x40,0x40,0x40,0x40],
    "@": [0x32,0x49,0x79,0x41,0x3E],
    "|": [0x00,0x00,0x7F,0x00,0x00],
    "~": [0x08,0x04,0x08,0x10,0x08],
}

# Verified B.Cu components: (name, cx, cy, w, h, color, short_label)
COMPS = [
    ("U1 ESP32-C3-MINI-1",  0.0,  11.6, 13.2, 16.6, (15, 118, 110), "U1 C3-MINI"),
    ("J1 USB-C 16P",        0.0, -19.2,  8.94, 7.35,(71, 85, 105),  "J1 USB-C"),
    ("U4 USBLC6 ESD",       0.0, -12.6,  2.9,  2.8, (51, 65, 85),   "U4"),
    ("R1 CC1 5.1K",        -6.4, -16.8,  1.6,  0.8, (180, 83, 9),   "R1"),
    ("R2 CC2 5.1K",         6.4, -16.8,  1.6,  0.8, (180, 83, 9),   "R2"),
    ("SW1 BOOT/USR",       19.0,   0.0,  4.0,  4.0, (220, 38, 38),  "SW1"),
    ("U2 TP4056",         -11.8,  -5.8,  5.0,  6.0, (37, 99, 235),  "U2 TP4056"),
    ("Q1 AO3401A",        -11.5,   1.6,  2.9,  2.4, (124, 58, 237), "Q1"),
    ("D1 SS14",           -13.8,   6.6,  4.5,  2.6, (15, 23, 42),   "D1"),
    ("U3 AP2112K-3.3",     11.2,   1.2,  2.9,  2.8, (2, 132, 199),  "U3"),
    ("Q2 AO3400A",         11.2,  -5.8,  2.9,  2.4, (124, 58, 237), "Q2"),
    ("J2 12P FPC",          0.0,  -6.2,  8.5,  4.6, (217, 119, 6),  "J2 FPC-12"),
    ("J3 BAT+",            11.6,   8.8,  2.5,  3.5, (220, 38, 38),  "B+"),
    ("J3 BAT-",            15.0,   8.8,  2.5,  3.5, (30, 41, 59),   "B-"),
    ("LED1 RED",           -8.0, -14.2,  1.6,  0.8, (239, 68, 68),  "L1"),
    ("LED2 GRN",          -10.2, -14.2,  1.6,  0.8, (34, 197, 94),  "L2"),
]


class Canvas:
    def __init__(self, w, h, bg=(248, 250, 252)):
        self.w = w
        self.h = h
        self.buf = bytearray(bg * (w * h))

    def px(self, x, y, col):
        xi, yi = int(x), int(y)
        if 0 <= xi < self.w and 0 <= yi < self.h:
            i = (yi * self.w + xi) * 3
            self.buf[i:i + 3] = col

    def rect(self, x0, y0, x1, y1, fill=None, border=None, bw=1):
        ix0, ix1 = max(0, int(min(x0, x1))), min(self.w - 1, int(max(x0, x1)))
        iy0, iy1 = max(0, int(min(y0, y1))), min(self.h - 1, int(max(y0, y1)))
        if fill is not None:
            for y in range(iy0, iy1 + 1):
                for x in range(ix0, ix1 + 1):
                    i = (y * self.w + x) * 3
                    self.buf[i:i + 3] = fill
        if border is not None:
            for t in range(bw):
                for x in range(ix0, ix1 + 1):
                    self.px(x, iy0 + t, border)
                    self.px(x, iy1 - t, border)
                for y in range(iy0, iy1 + 1):
                    self.px(ix0 + t, y, border)
                    self.px(ix1 - t, y, border)

    def circle(self, cx, cy, r, fill=None, border=None, bw=1):
        ix0, ix1 = max(0, int(cx - r - bw)), min(self.w - 1, int(cx + r + bw))
        iy0, iy1 = max(0, int(cy - r - bw)), min(self.h - 1, int(cy + r + bw))
        r_in2 = max(0.0, r - bw) ** 2
        r_out2 = (r + 0.5) ** 2
        for y in range(iy0, iy1 + 1):
            dy = y - cy
            for x in range(ix0, ix1 + 1):
                dx = x - cx
                d2 = dx * dx + dy * dy
                if fill is not None and d2 <= r_out2:
                    i = (y * self.w + x) * 3
                    self.buf[i:i + 3] = fill
                if border is not None and r_in2 <= d2 <= r_out2:
                    i = (y * self.w + x) * 3
                    self.buf[i:i + 3] = border

    def line(self, x0, y0, x1, y1, col, thick=1, dashed=False):
        dx, dy = x1 - x0, y1 - y0
        steps = max(1, int(max(abs(dx), abs(dy))))
        for k in range(steps + 1):
            if dashed and (k // 7) % 2 == 1:
                continue
            t = k / steps
            px, py = int(round(x0 + t * dx)), int(round(y0 + t * dy))
            for oy in range(-(thick // 2), thick // 2 + 1):
                for ox in range(-(thick // 2), thick // 2 + 1):
                    self.px(px + ox, py + oy, col)

    def text(self, x, y, s, col=(15, 23, 42), scale=2, center=False):
        s = s.upper()
        tw = len(s) * 6 * scale - scale
        cx = int(x - tw / 2) if center else int(x)
        cy = int(y)
        for ch in s:
            glyph = FONT.get(ch, FONT[" "])
            for c_idx, bits in enumerate(glyph):
                for r_idx in range(7):
                    if bits & (1 << r_idx):
                        for sy in range(scale):
                            for sx in range(scale):
                                self.px(cx + c_idx * scale + sx, cy + r_idx * scale + sy, col)
            cx += 6 * scale

    def save_png(self, path):
        raw = bytearray()
        for y in range(self.h):
            raw.append(0)
            row = y * self.w * 3
            raw.extend(self.buf[row:row + self.w * 3])
        def chunk(tag, data):
            return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        png = b"\x89PNG\r\n\x1a\n"
        png += chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(bytes(raw), 6))
        png += chunk(b"IEND", b"")
        with open(path, "wb") as f:
            f.write(png)


def check_pcb_overlaps():
    for i in range(len(COMPS)):
        n1, x1, y1, w1, h1, _, _ = COMPS[i]
        # Inside circle check (skip J1 USB-C edge overhang which protrudes intentionally into shell slot)
        if not n1.startswith("J1"):
            for sx in (-1, 1):
                for sy in (-1, 1):
                    r = math.hypot(x1 + sx * w1 / 2, y1 + sy * h1 / 2)
                    assert r <= 22.0, f"{n1} corner r={r:.2f} > 22.0 mm!"
        for j in range(i + 1, len(COMPS)):
            n2, x2, y2, w2, h2, _, _ = COMPS[j]
            ox = max(0.0, min(x1 + w1 / 2, x2 + w2 / 2) - max(x1 - w1 / 2, x2 - w2 / 2))
            oy = max(0.0, min(y1 + h1 / 2, y2 + h2 / 2) - max(y1 - h1 / 2, y2 - h2 / 2))
            assert ox * oy == 0.0, f"PCB OVERLAP: {n1} vs {n2} ({ox:.2f}x{oy:.2f} mm)!"
    print("PCB placement check PASSED: 0 overlaps, all components fit Ø44.0 mm!")


def write_dxf(path):
    """Minimal valid AutoCAD R12 DXF: Edge.Cuts Ø44mm + +Y notch + reference layers."""
    lines = ["0", "SECTION", "2", "ENTITIES"]

    def dxf_line(layer, x0, y0, x1, y1):
        lines.extend([
            "0", "LINE", "8", layer,
            "10", f"{x0:.4f}", "20", f"{y0:.4f}", "30", "0.0",
            "11", f"{x1:.4f}", "21", f"{y1:.4f}", "31", "0.0",
        ])

    def dxf_circle(layer, cx, cy, r):
        lines.extend([
            "0", "CIRCLE", "8", layer,
            "10", f"{cx:.4f}", "20", f"{cy:.4f}", "30", "0.0",
            "40", f"{r:.4f}",
        ])

    def dxf_rect(layer, cx, cy, w, h):
        x0, x1, y0, y1 = cx - w / 2, cx + w / 2, cy - h / 2, cy + h / 2
        dxf_line(layer, x0, y0, x1, y0)
        dxf_line(layer, x1, y0, x1, y1)
        dxf_line(layer, x1, y1, x0, y1)
        dxf_line(layer, x0, y1, x0, y0)

    # Edge.Cuts: Ø44.0 mm circle with 3.8 mm x 1.2 mm +Y orientation notch (matches 03_Dummy_PCB.stl)
    n_seg = 128
    r = 22.0
    notch_ang = math.degrees(math.asin(1.9 / r))
    a_start = 90.0 + notch_ang
    a_end = 450.0 - notch_ang
    pts = []
    for k in range(n_seg + 1):
        a = math.radians(a_start + (a_end - a_start) * k / n_seg)
        pts.append((r * math.cos(a), r * math.sin(a)))
    pts.append((1.9, 20.8))
    pts.append((-1.9, 20.8))
    for i in range(len(pts)):
        p0, p1 = pts[i], pts[(i + 1) % len(pts)]
        dxf_line("EDGE_CUTS", p0[0], p0[1], p1[0], p1[1])

    # Internal FPC pass-through slot on EDGE_CUTS (optional if routing panel ribbon to B.Cu)
    dxf_rect("FPC_SLOT_REF", 0.0, -2.5, 8.8, 1.8)

    # Reference layers for designer alignment
    dxf_circle("DISPLAY_35_6_REF", 0.0, 0.0, 17.8)
    dxf_circle("DISPLAY_WIN_33_REF", 0.0, 0.0, 16.5)
    dxf_rect("ANTENNA_KEEPOUT_BOTH_LAYERS", 0.0, 18.7, 17.0, 6.6)
    dxf_rect("BATTERY_42x25_BELOW_REF", 0.0, 0.0, 42.0, 25.0)
    for name, cx, cy, w, h, _, _ in COMPS:
        dxf_rect("BCU_PLACE_" + name.split()[0], cx, cy, w, h)

    lines.extend(["0", "ENDSEC", "0", "EOF"])
    with open(path, "w", encoding="ascii") as f:
        f.write("\n".join(lines) + "\n")
    print("SAVED:", path)


def render_layout_png(path):
    W, H = 1360, 740
    c = Canvas(W, H, (244, 246, 250))

    # Header bar
    c.rect(0, 0, W, 62, fill=(15, 23, 42))
    c.text(28, 14, "MOTOMAPS PCB V1 - 44MM ROUND ESP32-C3 LAYOUT BLUEPRINT (1:1 COORD MAP)", (255, 255, 255), 2)
    c.text(28, 38, "2-LAYER 1.6MM FR-4  |  SINGLE-SIDED SMT (B.CU)  |  FLAT TOP (F.CU) FOR BARE 1.28 IN GC9A01 PANEL", (148, 163, 184), 1)

    scale = 9.4
    # Left panel: B.Cu (ALL SMT Components)
    cx1, cy1 = 360, 400
    c.rect(24, 82, 696, 706, fill=(255, 255, 255), border=(203, 213, 225), bw=2)
    c.text(360, 96, "BOTTOM SIDE (B.CU) - ALL SMT COMPONENTS", (15, 23, 42), 2, center=True)
    # 5 mm grid
    for g in range(-25, 26, 5):
        c.line(cx1 + g * scale, cy1 - 26 * scale, cx1 + g * scale, cy1 + 26 * scale, (235, 240, 246))
        c.line(cx1 - 26 * scale, cy1 - g * scale, cx1 + 26 * scale, cy1 - g * scale, (235, 240, 246))
    # Shell ID & PCB circle
    c.circle(cx1, cy1, 26.0 * scale, border=(180, 190, 205), bw=2)
    c.circle(cx1, cy1, 22.0 * scale, fill=(220, 238, 228), border=(22, 101, 52), bw=3)
    # Antenna keepout (NO COPPER BOTH LAYERS)
    c.rect(cx1 - 8.5 * scale, cy1 - 22.0 * scale, cx1 + 8.5 * scale, cy1 - 15.4 * scale,
           fill=(254, 226, 226), border=(220, 38, 38), bw=2)
    c.text(cx1, cy1 - 23.6 * scale, "ANT KEEPOUT (NO CU BOTH LAYERS)", (185, 28, 28), 1, center=True)
    # Alignment notch marker (+Y)
    c.rect(cx1 - 1.9 * scale, cy1 - 22.2 * scale, cx1 + 1.9 * scale, cy1 - 20.8 * scale,
           fill=(255, 255, 255), border=(22, 101, 52), bw=2)
    # Battery outline below (dashed blue)
    bx0, by0 = cx1 - 21.0 * scale, cy1 - 12.5 * scale
    bx1, by1 = cx1 + 21.0 * scale, cy1 + 12.5 * scale
    c.line(bx0, by0, bx1, by0, (2, 132, 199), 2, dashed=True)
    c.line(bx1, by0, bx1, by1, (2, 132, 199), 2, dashed=True)
    c.line(bx1, by1, bx0, by1, (2, 132, 199), 2, dashed=True)
    c.line(bx0, by1, bx0, by0, (2, 132, 199), 2, dashed=True)
    # FPC slot
    c.rect(cx1 - 4.4 * scale, cy1 - (-1.6) * scale, cx1 + 4.4 * scale, cy1 - (-3.4) * scale,
           fill=(255, 255, 255), border=(180, 83, 9), bw=2)
    # Draw every component
    for name, mx, my, mw, mh, col, lbl in COMPS:
        x0, y0 = cx1 + (mx - mw / 2) * scale, cy1 - (my + mh / 2) * scale
        x1, y1 = cx1 + (mx + mw / 2) * scale, cy1 - (my - mh / 2) * scale
        c.rect(x0, y0, x1, y1, fill=col, border=(15, 23, 42), bw=2)
        if mw * scale >= 28 or mh * scale >= 20:
            c.text((x0 + x1) / 2, (y0 + y1) / 2 - 4, lbl, (255, 255, 255), 1, center=True)
    c.text(360, 680, "DASHED BLUE = 42X25 LIPO BELOW  |  GREY RING = 52MM SHELL ID", (71, 85, 105), 1, center=True)

    # Right panel: F.Cu (Flat display face) + Key Specs
    cx2, cy2 = 1025, 340
    sc2 = 8.4
    c.rect(716, 82, 1336, 706, fill=(255, 255, 255), border=(203, 213, 225), bw=2)
    c.text(1025, 98, "TOP SIDE (F.CU) - FLAT FOR GC9A01 PANEL", (15, 23, 42), 2, center=True)
    c.circle(cx2, cy2, 22.0 * sc2, fill=(220, 238, 228), border=(22, 101, 52), bw=3)
    c.circle(cx2, cy2, 17.8 * sc2, fill=(226, 232, 240), border=(71, 85, 105), bw=2)
    c.circle(cx2, cy2, 16.5 * sc2, fill=(15, 23, 42), border=(36, 132, 255), bw=3)
    c.text(cx2, cy2 - 22, "1.28 IN GC9A01", (255, 255, 255), 2, center=True)
    c.text(cx2, cy2 + 4, "35.6MM PANEL / 33MM WIN", (148, 163, 184), 1, center=True)
    c.text(cx2, cy2 + 20, "STICK FLAT W/ VHB TAPE", (56, 189, 248), 1, center=True)
    # Antenna keepout notice on top too
    c.rect(cx2 - 8.5 * sc2, cy2 - 22.0 * sc2, cx2 + 8.5 * sc2, cy2 - 15.4 * sc2,
           border=(220, 38, 38), bw=2)
    c.text(cx2, cy2 - 20.5 * sc2, "NO COPPER F.CU", (185, 28, 28), 1, center=True)

    # Bottom summary box on right
    c.rect(742, 550, 1310, 686, fill=(241, 245, 249), border=(148, 163, 184), bw=2)
    c.text(760, 566, "CRITICAL DESIGNER RULES:", (15, 23, 42), 2)
    c.text(760, 592, "1. 0.01MM MATCH: IMPORT MOTOMAPS_PCB_OUTLINE.DXF", (30, 41, 59), 1)
    c.text(760, 608, "2. NO CH340 / NO MT3608 / NO AMS1117 NEEDED!", (22, 101, 52), 1)
    c.text(760, 624, "3. USB-C R1/R2 = 5.1K TO GND (PD CHARGERS)", (180, 83, 9), 1)
    c.text(760, 640, "4. VERIFY J2 FPC 12P VS 18P AGAINST PANEL PDF", (185, 28, 28), 1)
    c.text(760, 656, "5. EXPORT .STEP TO TEST INSIDE ENCLOSURE STLS", (37, 99, 235), 1)

    c.save_png(path)
    print("SAVED:", path)


def render_schematic_png(path):
    W, H = 1360, 740
    c = Canvas(W, H, (248, 250, 252))

    c.rect(0, 0, W, 62, fill=(15, 23, 42))
    c.text(28, 14, "MOTOMAPS PCB V1 - 6-BLOCK ELECTRICAL SCHEMATIC OVERVIEW (ESP32-C3)", (255, 255, 255), 2)
    c.text(28, 38, "CHEAPEST PRODUCTION ARCHITECTURE  |  ~$3.67 ASSEMBLED PCB @ 100 PCS  |  ZERO CH340 / ZERO BOOST", (148, 163, 184), 1)

    def block(x, y, w, h, title, hdr_col, lines):
        c.rect(x, y, x + w, y + h, fill=(255, 255, 255), border=hdr_col, bw=3)
        c.rect(x, y, x + w, y + 34, fill=hdr_col)
        c.text(x + 12, y + 10, title, (255, 255, 255), 2)
        ly = y + 48
        for txt, col in lines:
            c.text(x + 12, ly, txt, col, 1)
            ly += 18

    # Block 1: USB-C
    block(40, 100, 320, 190, "1. USB-C + ESD", (71, 85, 105), [
        ("J1: HRO TYPE-C-31-M-12 (16P)", (15, 23, 42)),
        ("CC1/CC2 -> R1/R2 5.1K TO GND", (180, 83, 9)),
        ("U4: USBLC6-2SC6 (ESD PROTECT)", (51, 65, 85)),
        ("D- -> GPIO18 (PAD 26, NATIVE)", (37, 99, 235)),
        ("D+ -> GPIO19 (PAD 27, NATIVE)", (37, 99, 235)),
        ("VBUS -> 5.0V RAIL (C1 10UF)", (220, 38, 38)),
        ("NO CH340/CP2102 NEEDED!", (22, 101, 52)),
    ])

    # Block 2: Charger + Power Path
    block(40, 340, 380, 210, "2. CHARGER + LOAD SHARE", (37, 99, 235), [
        ("U2: TP4056 (ESOP-8, THERMAL VIAS)", (15, 23, 42)),
        ("R3 PROG = 2.4K -> 500MA (0.62C)", (37, 99, 235)),
        ("LED1 RED (CHRG#) / LED2 GRN (STDBY#)", (71, 85, 105)),
        ("J3: BAT+ / BAT- (800MAH LIPO W/ PCM)", (15, 23, 42)),
        ("D1: SS14 (VBUS -> VSYS WHEN PLUGGED)", (124, 58, 237)),
        ("Q1: AO3401A P-MOS (BAT -> VSYS)", (124, 58, 237)),
        ("R8: 10K PULL-DOWN ON Q1 GATE", (71, 85, 105)),
        ("TRUE LOAD SHARE: SAFE CHARGE+RUN!", (22, 101, 52)),
    ])

    # Block 3: 3.3V LDO
    block(470, 340, 310, 175, "3. 3.3V LOW-DROP LDO", (2, 132, 199), [
        ("U3: AP2112K-3.3TRG1 (SOT-23-5)", (15, 23, 42)),
        ("600MA MAX / 250MV DROPOUT", (2, 132, 199)),
        ("VIN = VSYS (3.0V - 5.0V)", (15, 23, 42)),
        ("EN = VSYS (ALWAYS ON)", (71, 85, 105)),
        ("VOUT = 3V3 + 10UF + 22UF + 100NF", (22, 101, 52)),
        ("REPLACES MT3608 + AMS1117!", (180, 83, 9)),
    ])

    # Block 6: Battery ADC + Buttons
    block(40, 585, 420, 120, "6. VBAT SENSE + BUTTONS", (180, 83, 9), [
        ("R10/R11: 100K/100K + C8 100NF -> GPIO0 (ADC1)", (15, 23, 42)),
        ("SW1: TS-1187 (SIDE +X) -> GPIO9 (BOOT+USER)", (220, 38, 38)),
        ("R4/C5: 10K + 1UF ON EN (PAD 8) + SW2/TP_EN", (71, 85, 105)),
        ("DEBUG PADS: TP_TX21 TP_RX20 TP_3V3 TP_GND", (71, 85, 105)),
    ])

    # Block 4: ESP32-C3 Core
    block(470, 100, 410, 205, "4. ESP32-C3-MINI-1-N4 (U1)", (15, 118, 110), [
        ("4MB FLASH | 400KB SRAM | BLE 5.0 | 160MHZ", (15, 118, 110)),
        ("PAD 3: 3V3 (+ 22UF C4 + 100NF C6)", (15, 23, 42)),
        ("PAD 8: EN | PAD 14: GPIO2 (10K PU)", (71, 85, 105)),
        ("PAD 22: GPIO8 (10K PU - REQUIRED!)", (185, 28, 28)),
        ("PAD 23: GPIO9 (SW1 BOOT + USER BTN)", (220, 38, 38)),
        ("PAD 26/27: USB D-/D+ (GPIO18/19)", (37, 99, 235)),
        ("PAD 20/21/16: FSPICLK6 / MOSI7 / CS10", (15, 23, 42)),
        ("PAD 18/15/19: DC4 / RST3 / BL_PWM5", (15, 23, 42)),
    ])

    # Block 5: Display GC9A01
    block(940, 100, 380, 290, "5. 1.28 IN GC9A01 BARE FPC", (217, 119, 6), [
        ("J2: 12-PIN 0.5MM FPC (ON B.CU)", (15, 23, 42)),
        ("PIN 1,5,6,12: GND", (71, 85, 105)),
        ("PIN 4: VDD -> 3V3 (+100NF C7)", (2, 132, 199)),
        ("PIN 3: LEDA -> 3V3", (2, 132, 199)),
        ("PIN 2: LEDK -> R15 10R -> Q2 DRAIN", (124, 58, 237)),
        ("Q2: AO3400A N-MOS (SRC -> GND)", (124, 58, 237)),
        ("GATE <- R14 100R <- GPIO5 (PWM)", (217, 119, 6)),
        ("R9: 10K PULL-DOWN (OFF AT BOOT)", (71, 85, 105)),
        ("PIN 7: D/C <- GPIO4", (15, 23, 42)),
        ("PIN 8: CS  <- GPIO10 (FSPICS0)", (15, 23, 42)),
        ("PIN 9: SCL <- GPIO6  (FSPICLK)", (15, 23, 42)),
        ("PIN 10: SDA <- GPIO7 (FSPID)", (15, 23, 42)),
        ("PIN 11: RST <- GPIO3", (15, 23, 42)),
    ])

    # Power & signal arrows (orthogonal clean bus lines!)
    # USB-C -> Charger VBUS
    c.line(180, 290, 180, 340, (220, 38, 38), 4)
    c.text(192, 310, "VBUS 5V", (220, 38, 38), 1)
    # USB-C -> ESP32-C3 USB D+/D-
    c.line(360, 195, 470, 195, (37, 99, 235), 4)
    c.text(380, 178, "USB D+/D-", (37, 99, 235), 1)
    # Charger -> LDO VSYS
    c.line(420, 430, 470, 430, (124, 58, 237), 4)
    c.text(426, 412, "VSYS", (124, 58, 237), 1)
    # LDO -> ESP32-C3 3V3
    c.line(625, 340, 625, 305, (2, 132, 199), 4)
    c.text(636, 318, "3V3 RAIL", (2, 132, 199), 1)
    # ESP32-C3 -> GC9A01 SPI + BL
    c.line(880, 200, 940, 200, (15, 118, 110), 4)
    c.text(888, 182, "SPI+PWM", (15, 118, 110), 1)
    # 3V3 -> Display
    c.line(780, 440, 1130, 440, (2, 132, 199), 3)
    c.line(1130, 440, 1130, 390, (2, 132, 199), 3)
    c.text(920, 448, "3V3 TO LCD VDD + LEDA", (2, 132, 199), 1)
    # VBAT/BTN -> ESP32-C3
    c.line(460, 645, 830, 645, (180, 83, 9), 3)
    c.line(830, 645, 830, 305, (180, 83, 9), 3)
    c.text(560, 626, "ADC1 (GPIO0) + SW1 (GPIO9) + EN", (180, 83, 9), 1)

    c.rect(940, 520, 1320, 705, fill=(236, 253, 245), border=(22, 101, 52), bw=2)
    c.text(958, 540, "WHY THIS BEATS S3 & C2:", (22, 101, 52), 2)
    c.text(958, 572, "C3-MINI VS S3-MINI: -$1.20/UNIT", (15, 23, 42), 1)
    c.text(958, 594, "NO CH340 USB CHIP:  -$0.40/UNIT", (15, 23, 42), 1)
    c.text(958, 616, "NO MT3608 BOOST:    -$0.35/UNIT", (15, 23, 42), 1)
    c.text(958, 638, "BARE GC9A01 FPC:    -$2.00/UNIT", (15, 23, 42), 1)
    c.text(958, 660, "SINGLE-SIDED SMT:   -50% NRE FEE", (15, 23, 42), 1)
    c.text(958, 682, "400KB RAM FITS BLE+240X240 FB!", (22, 101, 52), 1)

    c.save_png(path)
    print("SAVED:", path)


def main():
    check_pcb_overlaps()
    write_dxf(os.path.join(OUT, "MotoMaps_PCB_Outline.dxf"))
    render_layout_png(os.path.join(OUT, "MotoMaps_PCB_Layout_v1.png"))
    render_schematic_png(os.path.join(OUT, "MotoMaps_PCB_Schematic_Block.png"))


if __name__ == "__main__":
    main()
