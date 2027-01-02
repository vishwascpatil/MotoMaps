# MotoMaps PCB Enclosure v2 — STL Set (`pcb-enclosure-stl`)

Parametric watertight enclosure engineered around the custom round **`ESP32-C3-MINI-1-N4` PCB** (`Ø58.0 × 22.4 mm` puck, `Ø52.0 mm` inner cavity, `3.6 mm` `B.Cu` component bay clearing the `2.4 mm` module by `+1.2 mm`).
Regenerate & auto-verify anytime: `python ../generate_pcb_enclosure_stls.py`

## What Was Fixed (v1 → v2)
- **Fixed inverted normals on 5 of 6 STLs** — all 6 are now outward-winding, watertight, zero-error 2-manifold meshes (`nm=0, open=0, wm=0, za=0`).
- **Fixed battery wall crash** — `42 × 25 mm` diagonal is `48.88 mm`, which clipped the old `Ø46.4 mm` cavity by `1.24 mm`/corner; widened to `Ø52.0 mm` ID (`+1.56 mm`/corner clearance).
- **Fixed USB-C & button cutouts** — added real through-wall `10.8 × 5.0 mm` USB-C (`-Y`) and `6.0 × 4.2 mm` button (`+X`) ports directly in the shell mesh.
- **Added PCB support pillars** — 4 vertical corner pillars clear the LiPo by `+4.17 mm` radially and hold the PCB `+1.20 mm` above the battery with an `Ø44.7 mm` centering step.
- **Added real Lid retention & weather seal** — telescopic spigot (`Ø48.3 mm`), 4 snap-click latches + shell pockets, `+Y` pry notch, chamfered `Ø33→Ø35 mm` window, and recessed `1.9 × 1.15 mm` O-ring groove (`1.5 mm` silicone cord).
- **Made Handlebar Clamp actually installable** — split C-clamp (`Ø22.4 mm` ID, `4.4 mm` gap, `M4` bolt ears) + quarter-turn bayonet lug matching the snap-on Back Plate socket (`2.2 mm` engagement/wing).

## Print Order & Orientation (ALL flat, zero supports)
1. **`03_Dummy_PCB.stl`** (PCB bottom down) + **`04_Dummy_Battery.stl`** (flat down) — fit-check first!
2. **`02_Main_Shell.stl`** (bottom down) + **`01_Front_Lid.stl`** (top bezel face down)
3. **`06_Back_Plate.stl`** (socket face down, snap arms up) + **`05_Handlebar_Clamp.stl`** (on its side for hoop strength)

## Print Settings
- **PETG or ASA** (avoid PLA for sun/heat), `0.2 mm` layers, `4 walls`, `30%` infill, no supports.
- **Seal:** `1.5 mm` silicone O-ring cord in the shell rim groove.
- **Clamp hardware:** 1× `M4 × 25 mm` stainless bolt + nut.
