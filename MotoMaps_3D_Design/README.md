# MotoMaps 3D Design — 4-Layer Flat-Stacked Snap-Fit Pod (All Pins DOWN)

Compact **`78 × 54 × 77.8 mm`** (`79.0 mm` to bezel lip) pod with **ALL 3 boards (`ESP32-S3`, `TP4056`, `MT3608`) mounted flat with pins pointing DOWN** through slotted snap trays, a **solid `1.4 mm` snap-in LiPo Shield plate** protecting the battery, **zero screws, zero switch**, **one snug Type-C cutout (`10.0 × 4.8 mm`)**, and a **7-clip anti-rattle display cradle**:

| Tier | Z (mm) | Component(s) | Clearance / Routing |
| :--- | :--- | :--- | :--- |
| **Tier 3 (Top)** | `71.0..79.0` | `1.28" GC9A01` + **7-clip Front Lid** | 360° bezel seating ring + centering collar (zero rattle) |
| **Tier 2** | `42.0..71.0` | `ESP32-S3` (38-pin, **pins DOWN**) on slotted tray | `2 × (52.5 × 4.0 mm)` slots drop pins `Z=27.7..44.2` in side gutters |
| **Tier 1** | `30.0..42.0` | `TP4056` + `MT3608` (**ALL 8 pins DOWN**) on slotted tray | `3` full slots drop pins `Z=15.7..32.2` (`+3.7 mm` above shield!) |
| **Shield** | `10.6..12.0` | **`12_MotoMaps_LiPo_Shield.stl`** (snap-in) | Solid `1.4 mm` barrier isolating the LiPo from ALL pins above |
| **Tier 0 (Base)** | `2.0..10.0` | `800 mAh LiPo` flat in padded cradle (`-X` notch) | `10 cm` leads easily reach `TP4056` (`6.2 cm` routed path) |

- **Handlebar mount:** Screwless C-snap clamp (`Ø 22.2 mm` bar) with two open `3.0 × 2.9 mm` zip-tie channels and a front thumb-release click latch catching the shell's bottom flange.

Open **http://localhost:5173/** to inspect the live assembly (`Explode`, `Cutaway X/Y/Z`, `Live Dial`, `Click-to-Snap Demo`).

Re-run `python generate_motomaps_stls.py` anytime to regenerate all **12 STLs** in `stl-files/`. Print the **6 enclosure STLs** (`01`–`05` + `12_MotoMaps_LiPo_Shield.stl`) in **PETG** (`0.2 mm` layers, 3–4 walls) for durable snap-click flex and Indian sun heat resistance.
