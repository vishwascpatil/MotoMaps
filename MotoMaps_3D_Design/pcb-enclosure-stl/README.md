# MotoMaps PCB Enclosure — STL set

Enclosure designed directly around the final custom PCB (no ESP32-S3 dev board).
Regenerate anytime: `python3 ../generate_pcb_enclosure_stls.py`

## Stack (bottom to top)
Battery 800mAh (42x25x6) -> Dummy/real PCB Ø44x1.6 -> 1.28" display -> Front lid (Ø33 window)
Shell: Ø52 outer, Ø46.4 inner, 13mm deep. Total puck ~Ø52 x 18mm.

## Print order (fit-check first!)
1. `03_Dummy_PCB.stl` + `04_Dummy_Battery.stl` — print these first
2. `02_Main_Shell.stl` + `01_Front_Lid.stl` — test-fit dummies inside
3. `06_Back_Plate.stl`, `05_Handlebar_Clamp.stl`

## Settings
PETG or ASA (not PLA — bike sun/heat), 0.2mm layers, 4 walls, 30% infill.
Lid and shell flat side down, no supports. Clamp on its side.

## Notes
- USB-C and button cutouts: mark from dummy PCB tab position, drill/file shell
  wall to size after first print (exact position locks with final PCB layout).
- Seal: 1.5mm silicone O-ring cord in lid land groove for splash resistance.
