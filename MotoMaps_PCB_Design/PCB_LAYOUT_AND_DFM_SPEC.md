# MotoMaps PCB v1 — Layout, Mechanical & DFM Specification

Import [MotoMaps_PCB_Outline.dxf](MotoMaps_PCB_Outline.dxf) directly into KiCad / EasyEDA (`Edge.Cuts`) so the board mates cleanly inside `MotoMaps_3D_Design/pcb-enclosure-stl/`.

---

## 1. Board Stackup & Fabrication Parameters (Lowest Cost JLCPCB Spec)
- **Shape:** `Ø44.0 mm` circular board with `2.0 × 1.2 mm` anti-rotation alignment notch at **`+Y` (12 o'clock)** (matches `02_Main_Shell.stl` / `03_Dummy_PCB.stl`).
- **Thickness:** `1.6 mm` FR-4 (`±10%`).
- **Layers:** **2-Layer** (`F.Cu` + `B.Cu`), `1 oz` copper.
- **Assembly:** **SINGLE-SIDED SMT on `B.Cu` ONLY** (saves ~50% SMT setup fee!). `F.Cu` has **NO** raised components — only the flat `Ø35.6 mm` silkscreen target ring for mounting the bare `GC9A01` panel with thin VHB foam tape, and an **FPC feed slot / top `J2` pad** (if `J2` must be on `F.Cu` for short ribbon, hand-solder or 2-sided — *preferred: slot at `−Y` or `−X` passing the FPC tail cleanly to `J2` placed on `B.Cu` so assembly stays 100% single-sided!!*).
- **Surface Finish:** Lead-free HASL (cheapest, fine for `0.5 mm` pitch FPC; ENIG optional for mass production).
- **Solder Mask:** Matte Black or Green (`Green` is fastest/cheapest at JLCPCB with zero extra charge!).
- **Silkscreen:** White, label `MotoMaps C3 v1.0`, `BAT+`, `BAT-`, `USB`, `BTN`, `+Y TOP`.

---

## 2. Exact Coordinate Map (Origin `0, 0` = Board Center, `+Y` = 12 o'clock / TOP)

| Part | Side | Center `(X, Y)` mm | Rotation | Max Height (Z) | Placement Rule |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **`U1` `ESP32-C3-MINI-1-N4`** | `B.Cu` | `(0.0, +11.6)` | `0°` (Ant UP) | **`2.4 mm`** | Body `X=±6.6, Y=+3.3..+19.9` (`+1.03 mm` inside Ø44!). Antenna occupies `Y=+15.4..+19.9`; **NO COPPER/TRACES/VIAS on BOTH layers** inside `X=±8.5, Y=+15.4..+22.0`! |
| **`J1` `USB-C 16-pin`** | `B.Cu` | `(0.0, −19.2)` | `0°` (mouth `-Y`) | **`3.16 mm`** | Front lip aligns cleanly inside `02_Main_Shell.stl`'s `10.8 × 5.0 mm` `-Y` cutout (completely clear of LiPo `Y=±12.5`!). |
| **`U4` `USBLC6-2SC6`** | `B.Cu` | `(0.0, −12.6)` | `0°` | `1.1 mm` | Immediately behind `J1` D+/D- pins. |
| **`R1, R2` (`5.1 kΩ`)** | `B.Cu` | `(±6.4, −16.8)` | `90°` | `0.55 mm` | Immediately next to `J1` CC1 / CC2 pins. |
| **`SW1` (`TS-1187` Side Button)** | `B.Cu` | `(+19.0, 0.0)` | `90°` (actuator `+X`) | `2.0 mm` | Actuator faces `+X` (`X=+21..+24 mm`) aligned with `02_Main_Shell.stl`'s `6.0 × 4.2 mm` `+X` button slot! |
| **`U2` `TP4056` + `R3` (`2.4k`)** | `B.Cu` | `(−11.8, −5.8)` | `0°` | `1.75 mm` | Keep close to `J1` VBUS; add **6× `0.3 mm` thermal vias** under EP to GND! |
| **`Q1` (`AO3401A`)** | `B.Cu` | `(−11.5, +1.6)` | `0°` | `1.15 mm` | Power-path switch between `VBAT` and `VSYS`. |
| **`D1` (`SS14`)** | `B.Cu` | `(−13.8, +6.6)` | `0°` | `2.15 mm` | Direct path `VBUS → D1 → VSYS`. |
| **`U3` `AP2112K-3.3` + `C3/C4`** | `B.Cu` | `(+11.2, +1.2)` | `0°` | `1.4 mm` | Place `C4` (`22uF`) + `C6` (`100nF`) within `3 mm` of `U1` pin 3 (`3V3`). |
| **`Q2` (`AO3400A`) + `R9/R14/R15`** | `B.Cu` | `(+11.2, −5.8)` | `0°` | `1.1 mm` | Next to `J2` `LEDK` pin 2. |
| **`J2` (`12-Pin 0.5mm FPC`)** | `B.Cu` | `(0.0, −6.2)` | Match panel | `2.0 mm` | **Preferred:** `8.8 × 1.8 mm` rounded FPC feed slot at `(0.0, −2.5)` lets panel ribbon fold onto `B.Cu` → **100% single-sided SMT!** |
| **`J3` (`BAT+/BAT-` Solder Pads)** | `B.Cu` | `(+11.6/+15.0, +8.8)` | — | `1.0 mm` (wire) | Large `2.5 × 3.5 mm` pads; clear of antenna keepout (`+4.85 mm` gap!). |
| **`LED1/LED2` (CHRG/STDBY)** | `B.Cu` | `(−8.0/−10.2, −14.2)` | — | `0.8 mm` | Near USB-C slot so charging glow peeks near port! |

> **Height Budget vs Enclosure (`02_Main_Shell.stl`):**
> `B.Cu` tallest part is `J1` (`3.16 mm` at `Y = -18.6`, completely clear of the `42 × 25 mm` LiPo which occupies `Y = ±12.5 mm`). Over the LiPo footprint, tallest part is `U1` (`2.4 mm`) → **`PCB_Z0 = 12.0 mm`** leaves **`+1.2 mm` air gap** between `U1` shield bottom (`z = 9.6`) and `6 mm` LiPo top (`z = 8.4`)! *(Ensure `MotoMaps_3D_Design/generate_pcb_enclosure_stls.py` uses `PCB_Z0 = 12.0` before final 3D printing!)*

---

## 3. Routing & DFM Rules (JLCPCB 2-Layer Standard — Zero Extra Fees)
- **Min trace / space:** `0.15 mm / 0.15 mm` (`6 mil / 6 mil`) — well above JLCPCB's `0.127 mm` min.
- **Signal traces:** `0.20 mm` (`8 mil`).
- **Power traces (`VBUS`, `VBAT`, `VSYS`, `3V3`):** `0.60 mm – 0.80 mm` (`24–32 mil`).
- **Via size:** `0.60 mm` outer pad / `0.30 mm` drill (free standard tier).
- **Edge clearance:** Keep all copper & pads **≥ 1.0 mm** inside the `Ø44.0 mm` outline (except `J1` edge pads & `U1` antenna edge).
- **USB differential pair (`USB_DP`, `USB_DN`):** `0.25 mm` trace, `0.20 mm` gap, length-match within **`0.5 mm`**, keep away from `LCD_SCL` (`GPIO6`) and `LED` lines.
- **Solid Ground Pour:** Pour `GND` across **all unused area on BOTH `F.Cu` and `B.Cu`** (*except* the `U1` antenna keepout rectangle on BOTH layers!), stitched with vias every `~8 mm`.
- **SPI Clock (`LCD_SCL`, 20–40 MHz):** Keep short, direct, away from `USB_DP/DN` and `VBAT_ADC`.
- **No Copper Under `GC9A01` Metal Back?:** Keep solder mask fully intact across `F.Cu` under the `Ø35.6 mm` display area so nothing shorts against the LCD steel bezel!

---

## 4. Panelization & Ordering Deliverables to Ask Your PCB Designer For
Ask the designer to hand back **ALL 6 files**:
1. Editable **KiCad 8/9** (or EasyEDA Pro) source project (`.kicad_pro`, `.kicad_sch`, `.kicad_pcb`).
2. **Gerber + Drill `.zip`** (`JLCPCB` 2-layer spec).
3. **BOM `.csv`** with verified in-stock LCSC `C...` part numbers (no obsolete parts).
4. **CPL / Pick-and-Place `.csv`** (verify `U1`, `U2`, `Q1`, `Q2`, `D1`, `U3`, `U4`, `J1`, `J2` rotation offsets in JLCPCB's 3D viewer!).
5. **DRC Report** (`0 errors, 0 unconnected nets`).
6. **STEP 3D model (`.step`)** exported so we can test-fit it inside `MotoMaps_3D_Design/pcb-enclosure-stl/` before spending ₹2,500 on fab!
