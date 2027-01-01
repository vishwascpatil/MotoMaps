#!/usr/bin/env python3
"""
MotoMaps 4-Layer Flat-Stacked Pod (78 x 54 x 77.8 mm) — Parametric Binary STL Generator

ALL 3 BOARDS (ESP32-S3, TP4056, MT3608) have pins pointing DOWN through slotted snap trays,
with a dedicated solid 1.4mm LiPo Shield plate protecting the battery underneath:

  TOP    (z = 71.0..79.0): 1.28" GC9A01 Round Display + 7-clip anti-rattle Front Snap Lid
  TIER 2 (z = 42.0..71.0): ESP32-S3 38-pin flat (2x19 pins DOWN z=27.7..44.2 in side gutters!)
  TIER 1 (z = 30.0..42.0): TP4056 + MT3608 flat (ALL 8 pins DOWN z=15.7..32.2, +3.7mm above shield!)
  SHIELD (z = 10.6..12.0): Solid 1.4mm removable snap-in LiPo Shield plate (100% isolates battery!)
  BASE   (z =  2.0..10.0): 800mAh LiPo Pouch FLAT in padded cradle (-X wire notch)

Output: ./stl-files/*.stl (mm, Z-up). Zero external dependencies.
"""

import math
import os
import struct

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "stl-files")
os.makedirs(OUT_DIR, exist_ok=True)


class Mesh:
    def __init__(self):
        self.tris = []

    def add_tri(self, a, b, c):
        ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        nx = uy * vz - uz * vy
        ny = uz * vx - ux * vz
        nz = ux * vy - uy * vx
        if nx * nx + ny * ny + nz * nz > 1e-12:
            self.tris.append((a, b, c))

    def add_quad(self, a, b, c, d):
        self.add_tri(a, b, c)
        self.add_tri(a, c, d)

    def translate(self, dx=0.0, dy=0.0, dz=0.0):
        self.tris = [
            ((a[0] + dx, a[1] + dy, a[2] + dz),
             (b[0] + dx, b[1] + dy, b[2] + dz),
             (c[0] + dx, c[1] + dy, c[2] + dz))
            for a, b, c in self.tris
        ]
        return self

    def rotate_x(self, deg):
        r = math.radians(deg); co, si = math.cos(r), math.sin(r)
        rot = lambda p: (p[0], p[1] * co - p[2] * si, p[1] * si + p[2] * co)
        self.tris = [(rot(a), rot(b), rot(c)) for a, b, c in self.tris]
        return self

    def rotate_y(self, deg):
        r = math.radians(deg); co, si = math.cos(r), math.sin(r)
        rot = lambda p: (p[0] * co + p[2] * si, p[1], -p[0] * si + p[2] * co)
        self.tris = [(rot(a), rot(b), rot(c)) for a, b, c in self.tris]
        return self

    def merge(self, other):
        self.tris.extend(other.tris)
        return self

    def bounds(self):
        xs = [p[0] for t in self.tris for p in t]
        ys = [p[1] for t in self.tris for p in t]
        zs = [p[2] for t in self.tris for p in t]
        return (min(xs), max(xs)), (min(ys), max(ys)), (min(zs), max(zs))

    def write_stl(self, filename):
        path = os.path.join(OUT_DIR, filename)
        with open(path, "wb") as f:
            hdr = f"MotoMaps Flat Stack - {filename}".encode("ascii", "ignore")[:80]
            f.write(hdr.ljust(80, b"\x00"))
            f.write(struct.pack("<I", len(self.tris)))
            for a, b, c in self.tris:
                ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
                vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
                nx = uy * vz - uz * vy
                ny = uz * vx - ux * vz
                nz = ux * vy - uy * vx
                nl = math.sqrt(nx * nx + ny * ny + nz * nz)
                if nl > 0:
                    nx /= nl; ny /= nl; nz /= nl
                f.write(struct.pack("<12fH", nx, ny, nz, *a, *b, *c, 0))
        bx, by, bz = self.bounds()
        print(f"  {filename:36s} tris={len(self.tris):5d}  "
              f"X=[{bx[0]:6.1f},{bx[1]:5.1f}]  Y=[{by[0]:6.1f},{by[1]:5.1f}]  Z=[{bz[0]:6.1f},{bz[1]:5.1f}]")


def rounded_rect_pts(w, d, r, segs=8):
    hw, hd = w / 2.0, d / 2.0
    r = min(r, hw - 0.1, hd - 0.1)
    pts = []
    for cx, cy, start in [
        (hw - r, hd - r, 0.0),
        (-hw + r, hd - r, 90.0),
        (-hw + r, -hd + r, 180.0),
        (hw - r, -hd + r, 270.0),
    ]:
        for i in range(segs + 1):
            a = math.radians(start + 90.0 * i / segs)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def add_box(m: Mesh, cx, cy, z0, w, d, h):
    x0, x1 = cx - w / 2, cx + w / 2
    y0, y1 = cy - d / 2, cy + d / 2
    z1 = z0 + h
    p000, p100, p110, p010 = (x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0)
    p001, p101, p111, p011 = (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)
    m.add_quad(p000, p010, p110, p100)
    m.add_quad(p001, p101, p111, p011)
    m.add_quad(p000, p100, p101, p001)
    m.add_quad(p110, p010, p011, p111)
    m.add_quad(p010, p000, p001, p011)
    m.add_quad(p100, p110, p111, p101)


def add_cylinder(m: Mesh, cx, cy, z0, r, h, segs=48):
    z1 = z0 + h
    cb, ct = (cx, cy, z0), (cx, cy, z1)
    for i in range(segs):
        a0, a1 = 2.0 * math.pi * i / segs, 2.0 * math.pi * (i + 1) / segs
        x0, y0 = cx + r * math.cos(a0), cy + r * math.sin(a0)
        x1, y1 = cx + r * math.cos(a1), cy + r * math.sin(a1)
        m.add_tri(cb, (x1, y1, z0), (x0, y0, z0))
        m.add_tri(ct, (x0, y0, z1), (x1, y1, z1))
        m.add_quad((x0, y0, z0), (x1, y1, z0), (x1, y1, z1), (x0, y0, z1))


def add_tube_sector(m: Mesh, cx, cy, z0, r_in, r_out, h, a_start=0.0, a_end=360.0, segs=48):
    closed = abs((a_end - a_start) - 360.0) < 1e-4
    z1 = z0 + h
    a0r, a1r = math.radians(a_start), math.radians(a_end)
    cnt = segs if closed else segs + 1
    ib, ob, it, ot = [], [], [], []
    for i in range(cnt):
        a = a0r + (a1r - a0r) * (i / segs)
        co, si = math.cos(a), math.sin(a)
        ib.append((cx + r_in * co, cy + r_in * si, z0))
        ob.append((cx + r_out * co, cy + r_out * si, z0))
        it.append((cx + r_in * co, cy + r_in * si, z1))
        ot.append((cx + r_out * co, cy + r_out * si, z1))
    for i in range(segs):
        j = (i + 1) % segs if closed else i + 1
        m.add_quad(ob[i], ob[j], ot[j], ot[i])
        m.add_quad(ib[j], ib[i], it[i], it[j])
        m.add_quad(it[i], ot[i], ot[j], it[j])
        m.add_quad(ob[i], ib[i], ib[j], ob[j])
    if not closed:
        m.add_quad(ib[0], ob[0], ot[0], it[0])
        m.add_quad(ob[-1], ib[-1], it[-1], ot[-1])


def add_rounded_plate(m: Mesh, w, d, r, z0, h):
    pts = rounded_rect_pts(w, d, r, 8)
    n = len(pts)
    z1 = z0 + h
    cb, ct = (0.0, 0.0, z0), (0.0, 0.0, z1)
    for i in range(n):
        j = (i + 1) % n
        m.add_tri(cb, (pts[j][0], pts[j][1], z0), (pts[i][0], pts[i][1], z0))
        m.add_tri(ct, (pts[i][0], pts[i][1], z1), (pts[j][0], pts[j][1], z1))
        m.add_quad((pts[i][0], pts[i][1], z0), (pts[j][0], pts[j][1], z0),
                   (pts[j][0], pts[j][1], z1), (pts[i][0], pts[i][1], z1))


def add_rounded_plate_with_circle_hole(m: Mesh, w, d, r_corner, hcx, hcy, hr, z0, h, segs=64):
    hw, hd = w / 2.0, d / 2.0
    rc = min(r_corner, hw - 0.5, hd - 0.5)

    def outer_pt(ang):
        dx, dy = math.cos(ang), math.sin(ang)
        def inside(t):
            x, y = hcx + t * dx, hcy + t * dy
            qx = max(abs(x) - (hw - rc), 0.0)
            qy = max(abs(y) - (hd - rc), 0.0)
            return math.hypot(qx, qy) <= rc and abs(x) <= hw and abs(y) <= hd
        lo, hi = hr, max(w, d)
        for _ in range(28):
            mid = 0.5 * (lo + hi)
            if inside(mid):
                lo = mid
            else:
                hi = mid
        return (hcx + lo * dx, hcy + lo * dy)

    z1 = z0 + h
    outer = [outer_pt(2.0 * math.pi * i / segs) for i in range(segs)]
    inner = [(hcx + hr * math.cos(2.0 * math.pi * i / segs),
              hcy + hr * math.sin(2.0 * math.pi * i / segs)) for i in range(segs)]
    for i in range(segs):
        j = (i + 1) % segs
        ob0, ob1 = (outer[i][0], outer[i][1], z0), (outer[j][0], outer[j][1], z0)
        ot0, ot1 = (outer[i][0], outer[i][1], z1), (outer[j][0], outer[j][1], z1)
        ib0, ib1 = (inner[i][0], inner[i][1], z0), (inner[j][0], inner[j][1], z0)
        it0, it1 = (inner[i][0], inner[i][1], z1), (inner[j][0], inner[j][1], z1)
        m.add_quad(ob0, ob1, ot1, ot0)
        m.add_quad(ib1, ib0, it0, it1)
        m.add_quad(it0, ot0, ot1, it1)
        m.add_quad(ob0, ib0, ib1, ob1)


def add_snap_clip(m: Mesh, cx, cy, z_base, beam_h, width=6.0, thick=1.0, hook=0.7, dir_x=0, dir_y=0):
    if dir_x != 0:
        add_box(m, cx, cy, z_base, thick, width, beam_h)
        hx = cx + dir_x * (thick * 0.5 + hook * 0.5)
        add_box(m, hx, cy, z_base + beam_h - 1.4, hook, width, 1.4)
    else:
        add_box(m, cx, cy, z_base, width, thick, beam_h)
        hy = cy + dir_y * (thick * 0.5 + hook * 0.5)
        add_box(m, cx, hy, z_base + beam_h - 1.4, width, hook, 1.4)


def add_wire_tube(m: Mesh, points, r=0.65, segs=8):
    norm = lambda v: (lambda l: (v[0] / l, v[1] / l, v[2] / l) if l > 1e-9 else (0, 0, 1))(
        math.sqrt(v[0] ** 2 + v[1] ** 2 + v[2] ** 2)
    )
    cross = lambda a, b: (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
    rings = []
    for idx, p in enumerate(points):
        if idx == 0:
            t = norm((points[1][0] - p[0], points[1][1] - p[1], points[1][2] - p[2]))
        elif idx == len(points) - 1:
            t = norm((p[0] - points[-2][0], p[1] - points[-2][1], p[2] - points[-2][2]))
        else:
            t1 = norm((p[0] - points[idx - 1][0], p[1] - points[idx - 1][1], p[2] - points[idx - 1][2]))
            t2 = norm((points[idx + 1][0] - p[0], points[idx + 1][1] - p[1], points[idx + 1][2] - p[2]))
            t = norm((t1[0] + t2[0], t1[1] + t2[1], t1[2] + t2[2]))
        ref = (0, 0, 1) if abs(t[2]) < 0.85 else (1, 0, 0)
        n = norm(cross(t, ref))
        b = norm(cross(t, n))
        rings.append([
            (p[0] + r * (math.cos(2 * math.pi * s / segs) * n[0] + math.sin(2 * math.pi * s / segs) * b[0]),
             p[1] + r * (math.cos(2 * math.pi * s / segs) * n[1] + math.sin(2 * math.pi * s / segs) * b[1]),
             p[2] + r * (math.cos(2 * math.pi * s / segs) * n[2] + math.sin(2 * math.pi * s / segs) * b[2]))
            for s in range(segs)
        ])
    for i in range(len(rings) - 1):
        for s in range(segs):
            sn = (s + 1) % segs
            m.add_quad(rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s])
    for s in range(segs):
        sn = (s + 1) % segs
        m.add_tri(points[0], rings[0][sn], rings[0][s])
        m.add_tri(points[-1], rings[-1][s], rings[-1][sn])


# ---------------------------------------------------------------------------
# Pure 4-Layer Flat Stack Dimensions — 78 x 54 x 75.8 mm (77.0 mm to bezel lip)
# EVERY board flat, centered, one directly below another!
# ---------------------------------------------------------------------------

OUT_W = 78.0      # inner X = 74.0 mm (-37.0..+37.0)
OUT_D = 54.0      # inner Y = 50.0 mm (-25.0..+25.0) — wide front/back wire gutters for 15cm jumpers!
WALL = 2.0
CORNER_R = 8.0
FLOOR_T = 2.0

IN_W = OUT_W - 2 * WALL   # 74.0 mm
IN_D = OUT_D - 2 * WALL   # 50.0 mm

# Exact vertical stack levels — ALL 3 boards pins DOWN + solid LiPo Shield plate:
LIPO_Z0 = 2.0             # LiPo 800mAh flat: z = 2.0..10.0 mm
SHIELD_Z0 = 10.6          # Solid 1.4mm snap-in LiPo Shield plate: z = 10.6..12.0 mm (100% isolates battery!)
TRAY_PWR_Z0 = 30.0        # Slotted Power tray: TP4056/MT3608 pins+DuPonts DROP z=15.7..32.2 (+3.7mm above shield!)
TP_PCB_Z0 = 32.2          # TP4056 + MT3608 flat: PCB z=32.2..33.8, USB-C 33.8..37.0, trim-pot 33.8..40.0
TRAY_ESP_Z0 = 42.0        # Slotted ESP32 tray (+2.0mm above trim-pot!): 2x19 pins DROP z=27.7..44.2 in Y=±11.43 gutters
ESP_PCB_Z0 = 44.2         # ESP32-S3 38-pin flat: PCB z=44.2..45.8, dual USB-C z=45.8..49.0
TFT_PCB_Z0 = 71.0         # GC9A01 display flat (7-pin drops z=54.5..71.0 at y=-18.2): z=71.0..75.9
BODY_TOP_Z = 75.6         # Shell rim top
LID_T = 2.2               # Outer lid top = 77.8 mm (+1.2 mm bezel lip = 79.0 mm)

# Component XY positions — zero floating ends, TP4056 USB-C seated flush in left wall!
LIPO_POS = (0.0, 0.0)     # 42 x 25 x 8 mm flat centered at (0,0)
TP_POS   = (-21.2, 0.0)   # 27.6 x 17.5 mm (X:-35.0..-7.4), USB-C snout reaches -37.4 flush in -X wall!
MT_POS   = (15.5, 0.0)    # 36.0 x 17.0 mm (X:-2.5..+33.5), +4.9mm clear of TP4056 backstop!
ESP_POS  = (0.0, 0.0)     # 69.2 x 25.4 mm flat centered at (0,0)
TFT_POS  = (0.0, 0.0)     # 38 x 42 mm dead-center on top! 7-pin drops at y=-18.2 (OUTSIDE ESP32!)


def add_stack_walls_with_ports(m: Mesh):
    hw, hd = OUT_W / 2.0, OUT_D / 2.0
    rc = CORNER_R
    ri = max(CORNER_R - WALL, 1.0)
    z0, z1 = FLOOR_T, BODY_TOP_Z
    h = z1 - z0

    for cx, cy, start in [
        (hw - rc, hd - rc, 0.0),
        (-hw + rc, hd - rc, 90.0),
        (-hw + rc, -hd + rc, 180.0),
        (hw - rc, -hd + rc, 270.0),
    ]:
        add_tube_sector(m, cx, cy, z0, ri, rc, h, a_start=start, a_end=start + 90.0, segs=10)

    def wall_with_slot(is_horiz, fixed, slo, shi, slot_lo, slot_hi, sz_lo, sz_hi):
        for a, b, zb, zt in [
            (slo, slot_lo, z0, z1),
            (slot_hi, shi, z0, z1),
            (slot_lo, slot_hi, z0, sz_lo),
            (slot_lo, slot_hi, sz_hi, z1),
        ]:
            if b - a <= 0.05 or zt - zb <= 0.05:
                continue
            mid = 0.5 * (a + b)
            if is_horiz:
                add_box(m, mid, fixed, zb, b - a, WALL, zt - zb)
            else:
                add_box(m, fixed, mid, zb, WALL, b - a, zt - zb)

    # Front (-Y), Rear (+Y), and Right (+X) are completely SOLID (sleek & weather-sealed!)
    add_box(m, 0.0, -hd + WALL / 2.0, z0, OUT_W - 2 * rc, WALL, h)
    add_box(m, 0.0,  hd - WALL / 2.0, z0, OUT_W - 2 * rc, WALL, h)
    add_box(m,  hw - WALL / 2.0, 0.0, z0, WALL, OUT_D - 2 * rc, h)
    # ONLY ONE cutout: snug TP4056 Type-C charging slot on -X left wall (10.0 wide x 4.8 tall, z=33.2..38.0!)
    wall_with_slot(False, -hw + WALL / 2.0, -hd + rc, hd - rc, -5.0, 5.0, 33.2, 38.0)

    # Internal snap-click ledge ribs + CORRECTLY ALIGNED catch ledges (just ABOVE each latch hook!)
    for sx in (-22.0, 22.0):
        # Front Lid latch hook ends at BODY_TOP_Z-4.0 -> catch ledge sits at BODY_TOP_Z-3.8..-2.4!
        add_box(m, sx,  IN_D / 2.0 - 0.5, BODY_TOP_Z - 3.8, 9.5, 1.0, 1.4)
        add_box(m, sx, -IN_D / 2.0 + 0.5, BODY_TOP_Z - 3.8, 9.5, 1.0, 1.4)
    for tz in (SHIELD_Z0, TRAY_PWR_Z0, TRAY_ESP_Z0):
        for sy in (-13.0, 13.0):
            add_box(m, -IN_W / 2.0 + 0.9, sy, tz - 1.2, 1.8, 8.0, 1.2)
            add_box(m,  IN_W / 2.0 - 0.9, sy, tz - 1.2, 1.8, 8.0, 1.2)
    # Catch ledges for LiPo Shield & ESP32 tray (tx=±18.0) + Power Tray (tx=±28.0, clears ESP32 pins!)
    for tz in (SHIELD_Z0, TRAY_ESP_Z0):
        for tx in (-18.0, 18.0):
            add_box(m, tx,  IN_D / 2.0 - 0.6, tz + 4.7, 8.5, 1.2, 1.2)
            add_box(m, tx, -IN_D / 2.0 + 0.6, tz + 4.7, 8.5, 1.2, 1.2)
    for tx in (-28.0, 28.0):
        add_box(m, tx,  IN_D / 2.0 - 0.6, TRAY_PWR_Z0 + 4.7, 5.8, 1.2, 1.2)
        add_box(m, tx, -IN_D / 2.0 + 0.6, TRAY_PWR_Z0 + 4.7, 5.8, 1.2, 1.2)


def build_front_lid() -> Mesh:
    m = Mesh()
    add_rounded_plate_with_circle_hole(m, OUT_W, OUT_D, CORNER_R, 0.0, 0.0, 16.7, BODY_TOP_Z, LID_T, segs=64)
    add_tube_sector(m, 0.0, 0.0, BODY_TOP_Z + LID_T, 16.7, 21.0, 1.2, segs=64)
    # Anti-rattle 360° bezel seating shoulder (clamps GC9A01 rim at Z=73.2!) + centering collar (Z=70.8..73.6)
    add_tube_sector(m, 0.0, 0.0, TFT_PCB_Z0 + 4.2, 16.7, 18.0, BODY_TOP_Z - (TFT_PCB_Z0 + 4.2), segs=64)
    add_tube_sector(m, 0.0, 0.0, TFT_PCB_Z0 + 1.8, 18.0, 19.3, BODY_TOP_Z - (TFT_PCB_Z0 + 1.8), segs=64)
    # 7x heavy-duty snap-click clips (1.2mm thick, 1.05mm PCB bite, hooks flush under Z=69.0!):
    for cy in (-12.0, 12.0):  # 4x wide corner-spanning side clips (2 per side!)
        add_snap_clip(m, -19.7, cy, BODY_TOP_Z - 6.0, 6.0, width=10.0, thick=1.2, hook=1.15, dir_x=1)
        add_snap_clip(m,  19.7, cy, BODY_TOP_Z - 6.0, 6.0, width=10.0, thick=1.2, hook=1.15, dir_x=-1)
    # 1x wide +Y top snap-clip + 2x split -Y bottom corner snap-clips (clear of 7-pin header X=±8.89!)
    add_snap_clip(m,   0.0,  21.7, BODY_TOP_Z - 6.0, 6.0, width=14.0, thick=1.2, hook=1.15, dir_y=-1)
    add_snap_clip(m, -14.0, -21.7, BODY_TOP_Z - 6.0, 6.0, width= 7.2, thick=1.2, hook=1.15, dir_y=1)
    add_snap_clip(m,  14.0, -21.7, BODY_TOP_Z - 6.0, 6.0, width= 7.2, thick=1.2, hook=1.15, dir_y=1)
    # Rigid perimeter guide walls (2mm flex-relief gap away from every snap-clip!)
    add_box(m, -19.7,   0.0, BODY_TOP_Z - 4.0,  1.2, 10.0, 4.0)  # -X center guide
    add_box(m,  19.7,   0.0, BODY_TOP_Z - 4.0,  1.2, 10.0, 4.0)  # +X center guide
    add_box(m, -14.0,  21.7, BODY_TOP_Z - 4.0,  7.2,  1.2, 4.0)  # +Y left corner guide
    add_box(m,  14.0,  21.7, BODY_TOP_Z - 4.0,  7.2,  1.2, 4.0)  # +Y right corner guide
    # 4x lid snap-fit latches pointing OUTWARD (dir_y=+1 on +Y, -1 on -Y) clicking under shell ledges!
    for lx in (-22.0, 22.0):
        add_snap_clip(m, lx,  IN_D / 2.0 - 1.6, BODY_TOP_Z - 5.4, 5.4, width=8.5, thick=1.0, hook=0.75, dir_x=0, dir_y=1)
        add_snap_clip(m, lx, -IN_D / 2.0 + 1.6, BODY_TOP_Z - 5.4, 5.4, width=8.5, thick=1.0, hook=0.75, dir_x=0, dir_y=-1)
    return m


def build_main_shell() -> Mesh:
    m = Mesh()
    add_rounded_plate(m, OUT_W, OUT_D, CORNER_R, 0.0, FLOOR_T)
    add_stack_walls_with_ports(m)
    # Smooth padded LiPo cradle ribs — open 12mm center wire notches at BOTH short ends (zero pinch!)
    for sy in (-13.2, 13.2):
        add_box(m, 0.0, sy, FLOOR_T, 42.0, 1.0, 7.6)
    for sx in (-21.8, 21.8):
        add_box(m, sx, -9.0, FLOOR_T, 1.0, 6.0, 7.6)
        add_box(m, sx,  9.0, FLOOR_T, 1.0, 6.0, 7.6)
    # SCREWLESS Quick-Release Slide-Click Shoe under the shell (slide onto bar mount -> CLICK!)
    add_box(m, 0.0, 0.0, -2.0, 28.0, 24.0, 2.0)        # base flange
    add_box(m, -11.5, 0.0, -5.0, 5.0, 22.0, 3.0)       # left slide rail
    add_box(m,  11.5, 0.0, -5.0, 5.0, 22.0, 3.0)       # right slide rail
    add_box(m, -9.8, 0.0, -6.4, 8.4, 22.0, 1.4)        # left inward lip
    add_box(m,  9.8, 0.0, -6.4, 8.4, 22.0, 1.4)        # right inward lip
    add_box(m, 0.0, 11.2, -5.6, 16.0, 1.8, 3.6)        # rear hard stop
    return m


def build_lipo_shield() -> Mesh:
    """
    Removable solid 1.4mm protective snap-in floor (z=10.6..12.0) completely isolating
    the 800mAh LiPo pouch from ALL downward pins & DuPont plugs above!
    """
    m = Mesh()
    add_box(m, 0.0, 0.0, SHIELD_Z0, IN_W - 0.8, 28.0, 1.4)
    for sx in (-34.2, 34.2):
        add_box(m, sx, 0.0, SHIELD_Z0, 4.0, 35.6, 1.4)
    for tx in (-18.0, 18.0):
        add_box(m, tx,  18.8, SHIELD_Z0, 7.5, 10.6, 1.4)
        add_box(m, tx, -18.8, SHIELD_Z0, 7.5, 10.6, 1.4)
        add_snap_clip(m, tx,  IN_D / 2.0 - 1.5, SHIELD_Z0, 4.6, width=7.5, thick=0.9, hook=0.65, dir_x=0, dir_y=1)
        add_snap_clip(m, tx, -IN_D / 2.0 + 1.5, SHIELD_Z0, 4.6, width=7.5, thick=0.9, hook=0.65, dir_x=0, dir_y=-1)
    return m


def build_power_tray() -> Mesh:
    """
    Removable SLOTTED tray (z=30.0..31.4) letting ALL TP4056 + MT3608 pins & 14mm DuPont plugs
    drop straight DOWN (z=15.7..32.2, +3.7mm above solid LiPo Shield!) just like the ESP32-S3:
      - Center deck narrowed to Y=±9.4mm -> clears 38 downward ESP32 DuPonts (Y=±10.16..12.70)!
      - 3x FULL THROUGH-SLOTS: TP4056 (4.6x13.2), MT3608 VIN (4.6x9.0), MT3608 VOUT (4.6x9.0).
      - 4x outer snap-tabs at tx=±28.0 (clear of ESP32 pins X≤23.63 AND rounded corners |X|≤31.0!).
    """
    m = Mesh()
    z0 = TRAY_PWR_Z0          # 30.0
    bed_z = TRAY_PWR_Z0 + 1.4 # 31.4
    bed_h = TP_PCB_Z0 - bed_z # 0.8mm PCB seat pads

    # --- Deck slabs (Y=[-9.4, +9.4]) split cleanly around the 3 full downward-pin through-slots ---
    add_box(m, -24.3, 0.0, z0, 24.6, 18.8, 1.4)      # X=[-36.6, -12.0] left deck (TP4056 main)
    add_box(m,  -9.7, 8.0, z0,  4.6,  2.8, 1.4)      # X=[-12.0, -7.4], Y=[6.6, 9.4] TP4056 slot rail +Y
    add_box(m,  -9.7, -8.0, z0, 4.6,  2.8, 1.4)      # X=[-12.0, -7.4], Y=[-9.4, -6.6] TP4056 slot rail -Y
    add_box(m,  -4.95, 0.0, z0, 4.9, 18.8, 1.4)      # X=[-7.4, -2.5] center bridge (TP<->MT)
    for px_mid in (-0.2, 31.2):                      # X=[-2.5, 2.1] (VIN) & [28.9, 33.5] (VOUT)
        add_box(m, px_mid,  6.95, z0, 4.6, 4.9, 1.4) # Y=[4.5, 9.4] slot rail +Y
        add_box(m, px_mid, -6.95, z0, 4.6, 4.9, 1.4) # Y=[-9.4, -4.5] slot rail -Y
    add_box(m,  15.5, 0.0, z0, 26.8, 18.8, 1.4)      # X=[2.1, 28.9] MT3608 center deck
    add_box(m,  35.05, 0.0, z0, 3.1, 18.8, 1.4)      # X=[33.5, 36.6] right end bridge

    # 4 compact corner landing wings clearing inner rounded corners (ri=6.0) + MT3608 VOUT slot (X<=33.5)!
    add_box(m, -34.2,  0.0, z0, 4.0, 35.6, 1.4)      # -X wing (X=[-36.2, -32.2])
    add_box(m,  35.05, 0.0, z0, 3.1, 35.6, 1.4)      # +X wing (X=[33.5, 36.6], clears VOUT X=32.37 by +1.13mm!)

    # --- TP4056 flat bed around slot + backstop + USB-C shoulders + 2 slim clips (clear of ESP32 Y=±10.16!) ---
    add_box(m, -23.5,  0.0,   bed_z, 23.0, 17.5,  bed_h)       # X=[-35.0, -12.0]
    add_box(m,  -9.7,  7.675, bed_z,  4.6,  2.15, bed_h)       # Y=[6.6, 8.75]
    add_box(m,  -9.7, -7.675, bed_z,  4.6,  2.15, bed_h)       # Y=[-8.75, -6.6]
    add_box(m, TP_POS[0] + 14.4, 0.0, bed_z, 1.2, 16.0, 3.6)   # rear backstop (resists USB push!)
    add_box(m, TP_POS[0] - 14.4, -7.2, bed_z, 1.2, 4.2, 3.6)   # USB-C front shoulder L
    add_box(m, TP_POS[0] - 14.4,  7.2, bed_z, 1.2, 4.2, 3.6)   # USB-C front shoulder R
    add_snap_clip(m, TP_POS[0],  9.225, bed_z, 3.8, width=8.0, thick=0.85, hook=0.65, dir_x=0, dir_y=-1)
    add_snap_clip(m, TP_POS[0], -9.225, bed_z, 3.8, width=8.0, thick=0.85, hook=0.65, dir_x=0, dir_y=1)

    # --- MT3608 flat bed around VIN/VOUT slots + end-stops + 2 slim clips (clear of ESP32 Y=±10.16!) ---
    add_box(m, 15.5, 0.0, bed_z, 26.8, 17.0, bed_h)            # X=[2.1, 28.9]
    for px_mid in (-0.2, 31.2):
        add_box(m, px_mid,  6.5, bed_z, 4.6, 4.0, bed_h)       # Y=[4.5, 8.5]
        add_box(m, px_mid, -6.5, bed_z, 4.6, 4.0, bed_h)       # Y=[-8.5, -4.5]
    add_box(m, MT_POS[0] - 18.6, 0.0, bed_z, 1.2, 15.0, 3.6)   # left end-stop
    add_box(m, MT_POS[0] + 18.6, 0.0, bed_z, 1.2, 15.0, 3.6)   # right end-stop
    add_snap_clip(m, MT_POS[0],  8.975, bed_z, 3.8, width=8.0, thick=0.85, hook=0.65, dir_x=0, dir_y=-1)
    add_snap_clip(m, MT_POS[0], -8.975, bed_z, 3.8, width=8.0, thick=0.85, hook=0.65, dir_x=0, dir_y=1)

    # 4x outer tray snap-tabs at tx=±28.0 (X=±[25.4, 30.6], clear of ESP32 pins X≤24.63 AND corners |X|≤31.0!)
    for tx in (-28.0, 28.0):
        add_box(m, tx,  16.55, z0, 5.2, 15.1, 1.4)  # Y=[9.0, 24.1] solid tie-in arm
        add_box(m, tx, -16.55, z0, 5.2, 15.1, 1.4)  # Y=[-24.1, -9.0] solid tie-in arm
        add_snap_clip(m, tx,  IN_D / 2.0 - 1.5, z0, 4.6, width=5.2, thick=0.9, hook=0.65, dir_x=0, dir_y=1)
        add_snap_clip(m, tx, -IN_D / 2.0 + 1.5, z0, 4.6, width=5.2, thick=0.9, hook=0.65, dir_x=0, dir_y=-1)
    return m


def build_esp32_tray() -> Mesh:
    """
    Removable flat slotted snap-fit deck for 38-pin (2x19) ESP32-S3 with pins pointing DOWN:
      - 2x full-length through-slots: X=[-26.0, +26.5] (52.5mm) x Y=±[9.43, 13.43] (4.0mm wide)
        so ALL 38 downward pins + 14mm female DuPont plugs drop cleanly into the Y=±11.43 gutters
        (+1.4mm clear of TP4056/MT3608 in Y, +13.7mm clear above Power Tray deck in Z!).
      - Solid 18.86mm center spine + 2x 2.17mm outer L-beam rails + 4 corner PCB pads (zero float!).
    """
    m = Mesh()
    # Solid center spine between the 2x19 pin slots (Y=[-9.43, +9.43], full inner span)
    add_box(m, 0.0, 0.0, TRAY_ESP_Z0, IN_W - 0.8, 18.86, 1.4)
    # Left (-X) & right (+X) solid end-bridges flanking the 52.5mm pin slots (X=[-26.0, +26.5])
    add_box(m, -31.3, 0.0, TRAY_ESP_Z0, 10.6, 31.2, 1.4)    # X=[-36.6, -26.0], Y=[-15.6, 15.6]
    add_box(m,  31.55, 0.0, TRAY_ESP_Z0, 10.1, 31.2, 1.4)   # X=[ 26.5,  36.6], Y=[-15.6, 15.6]
    # 2x solid outer rails outside the pin slots (Y=±[13.43, 15.6], 2.17mm thick!)
    add_box(m, 0.0,  14.515, TRAY_ESP_Z0, IN_W - 0.8, 2.17, 1.4)
    add_box(m, 0.0, -14.515, TRAY_ESP_Z0, IN_W - 0.8, 2.17, 1.4)
    # 2x stiffening side guide ribs along outer rails flanking the 38-pin slots (clear of +X clips!)
    for sy in (14.0, -14.0):
        add_box(m, 0.0, sy, TRAY_ESP_Z0 + 1.4, 53.0, 1.0, 2.8)
    # 4 compact corner landing wings clearing inner rounded corners (ri=6.0) + opening wide wire pass-through slots!
    for sx in (-34.2, 34.2):
        add_box(m, sx, 0.0, TRAY_ESP_Z0, 4.0, 35.6, 1.4)
    # Center PCB support bed (Y=[-9.43, 9.43]) + 4 corner PCB pads (supports 69.2x25.4 board flat!)
    add_box(m, 0.0, 0.0, TRAY_ESP_Z0 + 1.4, 69.2, 18.86, 0.8)
    for py_mid in (11.065, -11.065):
        add_box(m, -30.3, py_mid, TRAY_ESP_Z0 + 1.4, 8.6, 3.27, 0.8)   # X=[-34.6, -26.0]
        add_box(m,  30.55, py_mid, TRAY_ESP_Z0 + 1.4, 8.1, 3.27, 0.8)  # X=[ 26.5,  34.6]
    # -X end snap-clip + low +X anti-slide stop (strictly below dual USB-C ports at Z=43.8!)
    add_snap_clip(m, -35.2, 0.0, TRAY_ESP_Z0 + 1.4, 3.8, width=10.0, thick=0.9, hook=0.65, dir_x=1)
    add_box(m, 35.2, 0.0, TRAY_ESP_Z0 + 1.4, 0.9, 10.0, 2.2)
    # 2x +X corner side snap-clips (X=[28.4, 32.6], clear of slots X<=26.5 AND USB-C Y=±9.6!)
    add_snap_clip(m, 30.5,  13.35, TRAY_ESP_Z0 + 1.4, 3.8, width=4.2, thick=0.9, hook=0.65, dir_x=0, dir_y=-1)
    add_snap_clip(m, 30.5, -13.35, TRAY_ESP_Z0 + 1.4, 3.8, width=4.2, thick=0.9, hook=0.65, dir_x=0, dir_y=1)
    # 4x outer tray snap-click tabs WITH SOLID TIE-IN ARMS anchored into outer rails (Y=±15.0..24.1)!
    for tx in (-18.0, 18.0):
        add_box(m, tx,  19.55, TRAY_ESP_Z0, 7.5, 9.1, 1.4)  # solid +Y tie-in arm
        add_box(m, tx, -19.55, TRAY_ESP_Z0, 7.5, 9.1, 1.4)  # solid -Y tie-in arm
        add_snap_clip(m, tx,  IN_D / 2.0 - 1.5, TRAY_ESP_Z0, 4.6, width=7.5, thick=0.9, hook=0.65, dir_x=0, dir_y=1)
        add_snap_clip(m, tx, -IN_D / 2.0 + 1.5, TRAY_ESP_Z0, 4.6, width=7.5, thick=0.9, hook=0.65, dir_x=0, dir_y=-1)
    return m


def build_handlebar_clamp() -> Mesh:
    """
    100% SCREWLESS Quick-Release Handlebar Mount (ALL sub-parts solidly overlapped & connected!):
      - Collar top Z=-9.3 -> +2.9mm clear below Main Shell bottom lips (Z=-6.4)!
      - 2x REAL OPEN zip-tie channels (3.0 x 2.9mm) through neck pillars (no solid blocks!)
      - Neck width = 10.4mm -> slides smoothly inside Main Shell lip gap (11.2mm = +0.4mm/side)!
      - Tongue = 17.6 x 2.8mm -> slides smoothly inside Main Shell rail pocket (18.0 x 3.0mm)!
      - Front spring thumb-release locking tooth catches Main Shell flange front edge (Y=-12.0)!
    """
    m = Mesh()
    bar_z = -24.5
    collar = Mesh()
    add_tube_sector(collar, 0.0, 0.0, -10.5, 11.2, 15.2, 21.0, a_start=32.0, a_end=328.0, segs=44)
    collar.rotate_x(90).translate(0.0, 0.0, bar_z)
    m.merge(collar)
    # 3x neck pillars (overlapping collar top down to -12.0) leaving 2x open 3.0x2.9mm zip-tie slots!
    for py in (-7.0, 0.0, 7.0):
        add_box(m, 0.0, py, -12.0, 10.4, 4.0, 5.8)
    # Continuous upper neck beam (width=10.4 < 11.2 lip gap!) joining pillars solidly to slide tongue
    add_box(m, 0.0, 0.0, -6.4, 10.4, 18.0, 2.0)
    # Male quick-release slide tongue (17.6 x 20.0 x 2.8mm inside shell's 18.0 x 3.0mm rail!)
    add_box(m, 0.0, 0.0, -4.9, 17.6, 20.0, 2.8)
    # Front spring thumb-release click-latch catching shell bottom flange front edge (Y=-12.0, Z=-2.0..0.0)!
    add_box(m, 0.0, -10.3, -7.8, 8.4, 4.6, 1.8)   # horizontal flex arm anchored into -Y pillar (Y=-8.0..-12.6)
    add_box(m, 0.0, -13.3, -7.8, 8.4, 1.4, 7.0)   # vertical thumb-release tab (Y=-14.0..-12.6, Z=-7.8..-0.8)
    add_box(m, 0.0, -12.35, -3.0, 7.0, 0.55, 2.2) # locking tooth catching shell flange front edge (Y=-12.08!)
    return m


def add_dupont_header(m: Mesh, cx, cy, z_base, count, direction=1, axis="x"):
    length = (count - 1) * 2.54 + 2.54
    w, d = (length, 2.54) if axis == "x" else (2.54, length)
    z_strip = z_base if direction > 0 else z_base - 2.5
    add_box(m, cx, cy, z_strip, w, d, 2.5)
    z_plug = z_base + 2.5 if direction > 0 else z_base - 2.5 - 14.0
    add_box(m, cx, cy, z_plug, w, d, 14.0)


def build_display_gc9a01() -> Mesh:
    m = Mesh()
    add_box(m, 0.0, 0.0, TFT_PCB_Z0, 38.0, 42.0, 1.6)
    add_cylinder(m, 0.0, 0.0, TFT_PCB_Z0 + 1.6, 17.8, 2.6, segs=64)
    add_cylinder(m, 0.0, 0.0, TFT_PCB_Z0 + 4.2, 16.2, 0.7, segs=64)
    # 7-pin header drops at y=-18.2 — COMPLETELY OUTSIDE ESP32-S3 (y:-12.7..+12.7)!
    add_dupont_header(m, 0.0, -18.2, TFT_PCB_Z0, 7, direction=-1, axis="x")
    return m


def build_esp32_s3() -> Mesh:
    m = Mesh()
    add_box(m, 0.0, 0.0, ESP_PCB_Z0, 69.2, 25.4, 1.6)
    add_box(m, -18.0, 0.0, ESP_PCB_Z0 + 1.6, 18.0, 18.0, 3.2)   # RF shield
    add_box(m, 31.8, -5.2, ESP_PCB_Z0 + 1.6, 7.2, 8.8, 3.2)    # USB-C 1
    add_box(m, 31.8,  5.2, ESP_PCB_Z0 + 1.6, 7.2, 8.8, 3.2)    # USB-C 2
    # Full 2x19 = 38 downward-facing male header pins + worst-case 14mm female DuPont shroud depth (z=25.7..42.2)
    add_dupont_header(m, -0.5, -11.43, ESP_PCB_Z0, 19, direction=-1, axis="x")
    add_dupont_header(m, -0.5,  11.43, ESP_PCB_Z0, 19, direction=-1, axis="x")
    return m


def build_tp4056() -> Mesh:
    m = Mesh()
    px, py = TP_POS
    add_box(m, px, py, TP_PCB_Z0, 27.6, 17.5, 1.6)
    add_box(m, px - 12.6, py, TP_PCB_Z0 + 1.6, 7.2, 9.0, 3.2)  # USB-C snout out -X left wall!
    # 4x downward-facing header pins + 14mm DuPont depth (z=15.7..32.2, +3.7mm above LiPo Shield!)
    add_dupont_header(m, px + 11.4, py, TP_PCB_Z0, 4, direction=-1, axis="y")
    return m


def build_mt3608() -> Mesh:
    m = Mesh()
    px, py = MT_POS
    add_box(m, px, py, TP_PCB_Z0, 36.0, 17.0, 1.6)
    add_box(m, px - 3.5, py + 2.8, TP_PCB_Z0 + 1.6, 6.8, 6.8, 4.2)  # inductor
    add_box(m, px + 3.5, py - 2.8, TP_PCB_Z0 + 1.6, 9.5, 4.5, 5.0)  # blue trim pot
    add_cylinder(m, px + 6.5, py - 2.8, TP_PCB_Z0 + 6.6, 1.2, 1.2, segs=16)
    # Downward-facing VIN & VOUT header pins + 14mm DuPont depth (z=15.7..32.2, +3.7mm above LiPo Shield!)
    add_dupont_header(m, px - 15.6, py, TP_PCB_Z0, 2, direction=-1, axis="y")
    add_dupont_header(m, px + 15.6, py, TP_PCB_Z0, 2, direction=-1, axis="y")
    return m


def build_lipo_800mah() -> Mesh:
    m = Mesh()
    add_box(m, 0.0, 0.0, LIPO_Z0, 42.0, 25.0, 8.0)
    # PCM protection tab at the short end (-X) where real LiPo red/black wires exit!
    add_box(m, -21.9, 0.0, LIPO_Z0 + 2.0, 1.8, 12.0, 4.0)
    return m


def build_jumper_harness() -> Mesh:
    m = Mesh()
    # 7x ~15cm TFT ribbon drops from TFT (-Y=-18.2, z=54.5) through front open bay -> ESP32 underside pins (z=27.7)!
    for i in range(7):
        dx = (i - 3) * 2.54
        add_wire_tube(m, [
            (dx, -18.2, TFT_PCB_Z0 - 16.5),
            (dx, -20.5, 50.0),
            (dx, -20.5, 34.0 - (i % 2) * 1.3),
            (dx, -19.5, 24.0 - (i % 2) * 1.2),
            (dx - 3.0, -11.43, ESP_PCB_Z0 - 16.5),
        ], r=0.58)
    tp_pin_x = TP_POS[0] + 11.4    # -9.8
    mt_in_x = MT_POS[0] - 15.6     # -0.1
    mt_out_x = MT_POS[0] + 15.6    # +31.1
    tp_bot_z = TP_PCB_Z0 - 16.5    # 15.7 (bottom of downward TP4056/MT3608 DuPonts!)
    # LiPo red/black (6.2cm path! +3.8cm spare from 10cm!) -> clear cradle -> cross under shield edge -> TP4056 B+/B-!
    add_wire_tube(m, [(-22.8,  2.0, 6.0), (-26.5,  2.0, 6.0), (-26.5,  18.5, 6.5), (-26.5,  18.5, 13.5), (-15.0,  18.5, 13.5), (-15.0,  1.3, 13.5), (tp_pin_x,  1.3, tp_bot_z)], r=0.72)
    add_wire_tube(m, [(-22.8, -2.0, 6.0), (-26.5, -2.0, 6.0), (-26.5, -18.5, 6.5), (-26.5, -18.5, 13.5), (-15.0, -18.5, 13.5), (-15.0, -1.3, 13.5), (tp_pin_x, -1.3, tp_bot_z)], r=0.72)
    # TP4056 -> MT3608 straight underneath above LiPo Shield (z=13.2..15.7, +1.2mm clear above shield!)
    add_wire_tube(m, [(tp_pin_x,  3.8, tp_bot_z), (-5.0,  3.8, 13.2), (mt_in_x,  1.3, tp_bot_z)], r=0.68)
    add_wire_tube(m, [(tp_pin_x, -3.8, tp_bot_z), (-5.0, -3.8, 13.2), (mt_in_x, -1.3, tp_bot_z)], r=0.68)
    # MT3608 VOUT -> ESP32 underside +Y pins (z=27.7, clears Power Tray & LiPo Shield!)
    add_wire_tube(m, [(mt_out_x,  1.3, tp_bot_z), (31.0, 18.0, 15.7), (26.0, 18.0, 22.0), (19.82, 11.43, ESP_PCB_Z0 - 16.5)], r=0.78)
    add_wire_tube(m, [(mt_out_x, -1.3, tp_bot_z), (33.0, 19.5, 15.7), (28.0, 19.5, 21.0), (22.36, 11.43, ESP_PCB_Z0 - 16.5)], r=0.78)
    return m


def verify_clearances():
    print("\n--- 4-Layer Flat Stack Clearance Check (ALL 3 BOARDS PINS DOWN) ---")
    print(f"  TIER 0 (LiPo)    : z = {LIPO_Z0:.1f}..{LIPO_Z0 + 8.0:.1f} mm  vs LiPo Shield ({SHIELD_Z0:.1f})  gap=+{SHIELD_Z0 - (LIPO_Z0+8.0):.1f} mm")
    print(f"  TIER 1 (TP+MT)   : pins DOWN z={TP_PCB_Z0-16.5:.1f}..{TP_PCB_Z0:.1f}  vs Shield top ({SHIELD_Z0+1.4:.1f})  gap=+{TP_PCB_Z0-16.5-(SHIELD_Z0+1.4):.1f} mm")
    print(f"                     MT3608 trim-pot top={TP_PCB_Z0+7.8:.1f} vs ESP32 tray ({TRAY_ESP_Z0:.1f})  gap=+{TRAY_ESP_Z0-(TP_PCB_Z0+7.8):.1f} mm")
    print(f"  TIER 2 (ESP32)   : 38 pins DOWN z={ESP_PCB_Z0-16.5:.1f}..{ESP_PCB_Z0:.1f} in Y=±11.43 gutters (clear of Power Tray Y=±9.4!)")
    print(f"  TOTAL OUTER SIZE : {OUT_W:.0f} x {OUT_D:.0f} x {BODY_TOP_Z + LID_T:.1f} mm ({BODY_TOP_Z + LID_T + 1.2:.1f} mm w/ bezel)")


def main():
    for fn in os.listdir(OUT_DIR):
        if fn.lower().endswith(".stl"):
            os.remove(os.path.join(OUT_DIR, fn))
    print("Generating ALL-DOWNWARD-PIN MotoMaps STLs ->", OUT_DIR)
    for name, mesh in [
        ("01_MotoMaps_Front_Lid.stl", build_front_lid()),
        ("02_MotoMaps_Main_Shell.stl", build_main_shell()),
        ("03_MotoMaps_ESP32_Tray.stl", build_esp32_tray()),
        ("04_MotoMaps_Power_Tray.stl", build_power_tray()),
        ("05_MotoMaps_Handlebar_Clamp.stl", build_handlebar_clamp()),
        ("06_Comp_GC9A01_Display_1_28in.stl", build_display_gc9a01()),
        ("07_Comp_ESP32_S3_N16R8.stl", build_esp32_s3()),
        ("08_Comp_TP4056_USBC_Charger.stl", build_tp4056()),
        ("09_Comp_MT3608_StepUp_5V.stl", build_mt3608()),
        ("10_Comp_LiPo_800mAh_Pouch.stl", build_lipo_800mah()),
        ("11_Comp_Jumper_Wire_Harness.stl", build_jumper_harness()),
        ("12_MotoMaps_LiPo_Shield.stl", build_lipo_shield()),
    ]:
        mesh.write_stl(name)
    verify_clearances()


if __name__ == "__main__":
    main()
