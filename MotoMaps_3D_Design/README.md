# MotoMaps 3D Design — Round PCB Puck Enclosure v2 (`pcb-enclosure-stl`)

Interactive Three.js viewer for the **Ø58.0 × 22.4 mm** (`Ø52.0 mm` ID) watertight MotoMaps PCB enclosure in `pcb-enclosure-stl/` (synced with `../MotoMaps_PCB_Design/`).

| Part | Key Dimensions & Function |
| :--- | :--- |
| `01_Front_Lid.stl` | Ø58.0 × 4.6 mm · Ø33→35 chamfered window, Ø48.3 spigot, 4 snap-click latches, `+Y` pry notch |
| `02_Main_Shell.stl` | Ø58.0 OD / Ø52.0 ID × 20.0 mm · `3.6 mm` B.Cu bay (`C3-MINI`), USB-C (`-Y`), button (`+X`), O-ring groove, 4 PCB pillars |
| `03_Dummy_PCB.stl` | Ø44.0 × 1.6 mm fit-check mock + USB-C block, button nub, Ø35.6 GC9A01 glass mock |
| `04_Dummy_Battery.stl` | 42 × 25 × 6.0 mm chamfered pouch + 2 mm PCM tab (`+1.56 mm`/corner clearance) |
| `05_Handlebar_Clamp.stl` | Split C-clamp (Ø22.4 ID, 24 mm wide, M4 bolt ears) + quarter-turn male bayonet lug |
| `06_Back_Plate.stl` | Ø58.0 × 5.6 mm waterproof snap adapter (4 snap arms + anti-rotation keys) + 45° female bayonet socket |

## Commands
- Regenerate & verify STLs: `python generate_pcb_enclosure_stls.py`
- Run viewer: `npm run dev` (**http://localhost:5173/**)
- Build viewer: `npm run build`
