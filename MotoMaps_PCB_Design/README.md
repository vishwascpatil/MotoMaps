# MotoMaps Custom PCB Design Package — v1 (Cheapest Production-Ready)

Ready-to-handoff specification package for a PCB designer (KiCad / EasyEDA / Altium) to draw, route, and send directly to **JLCPCB / LionCircuits** for fabrication and **single-sided SMT assembly**.

Designed to fit **exact `Ø44.0 × 1.6 mm` round PCB** inside `MotoMaps_3D_Design/pcb-enclosure-stl/` (`Ø58.0 × 22.4 mm` updated puck envelope).

---

## 1. Chip Selection — Is `ESP32-C3` the Best Cheapest Choice?

**YES — `ESP32-C3-MINI-1-N4` is the exact sweet spot.** We verified this directly against MotoMaps' real firmware (`main/main.c`, `components/ble_nav/ble_nav.c`, `components/gc9a01/gc9a01.c`):

| Option | Total SRAM | Flash | Native USB? | Cost @ 100 pcs | Verdict |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ESP32-S3-MINI-1-N8` | 512 KB (+PSRAM opt) | 8 MB | Yes | ~$3.65 | **Overkill** — wastes ~$1.20/unit + higher power |
| **`ESP32-C3-MINI-1-N4`** ✅ | **400 KB** | **4 MB built-in** | **Yes (no CH340!)** | **~$2.45** *(~$2.25 @ 1k)* | **BEST CHOICE for v1!** Drop-in for existing firmware, pre-certified antenna, zero RF tuning, lower battery drain |
| `ESP32-C2` (`ESP8684-MINI-1-H4`) | 272 KB | 4 MB | **No** (needs CH340N ~$0.25 + UART) | ~$0.95 + $0.25 = ~$1.20 | **Too tight on RAM** (~135 KB free after NimBLE vs `115.2 KB` framebuffer + `9.4 KB` DMA strip = only ~10 KB left for BLE frames!). Only viable if you rewrite firmware to direct strip-streaming (no framebuffer). Good **v2 cost-down** target at 5k+ units. |
| `ESP32-C3-FH4` (bare QFN32) | 400 KB | 4 MB | Yes | ~$1.50 + XTAL/passives/RF | Cheaper only at **5k–10k+ pcs**; requires 40 MHz crystal, RF matching, and FCC/WPC RF testing. Not worth it for first batch! |

### Firmware RAM Proof (`main/main.c` + `components/ble_nav/ble_nav.c`)
- As currently written (for S3 w/ 8 MB PSRAM), the firmware allocates `115.2 KB` (`fb`) + `9.4 KB` (`dma_strip`) + `3 × 64 KB` (`rle_copy` + `s_rx_buf` + `s_ready_buf`) = **`313.9 KB`**, because `BLE_NAV_MAX_FRAME_BYTES` was set generously to `65536`.
- Real MotoMaps RLE frames are **`~4–8 KB`** (`~6.2 KB` with 3D buildings!).
- Lowering `BLE_NAV_MAX_FRAME_BYTES` to **`16384` (16 KB)** (and decoding directly from `s_ready_buf`) cuts buffer RAM to **`157 KB`**, leaving **~70–90 KB free heap headroom on `ESP32-C3`** with NimBLE BLE 5.0 running! See [FIRMWARE_C3_MIGRATION.md](FIRMWARE_C3_MIGRATION.md).

---

## 2. Three Big Cost Cuts vs. the Breadboard Prototype

1. **Eliminated `MT3608` 5V Boost + `AMS1117` Linear Drop** — breadboard boosted `3.7 V → 5 V → 3.3 V`, wasting **~40% of battery as heat**! Replaced with a single **`AP2112K-3.3TRG1` (`$0.08`, 250 mV dropout, 600 mA)**.
2. **Eliminated `CH340 / CP2102` USB-to-UART IC** — `ESP32-C3` has **native USB Serial/JTAG** on `GPIO18/GPIO19`, saving **~$0.40** and huge board area!
3. **Single-Sided SMT (`B.Cu` only)** + **Bare `GC9A01` FPC Panel** (instead of 7-pin breakout board) + **Direct `BAT+/BAT-` Solder Pads** + **Dual-use `GPIO9` (`BOOT` + User Button)** — cuts SMT setup fee in half and saves ~$2/display!

---

## 3. Estimated Total Cost per Complete Pod (USD / INR)

| Item | 5-pc Prototype | 100-pc Batch | 1,000-pc Run |
| :--- | :---: | :---: | :---: |
| Bare 2-layer `Ø44 mm` PCB | ~$0.40 | ~$0.20 | ~$0.12 |
| SMT Electronic Components (`BOM_JLCPCB_LCSC.csv`) | ~$3.90 | ~$3.12 | ~$2.72 |
| SMT Assembly + Setup NRE (amortized) | ~$3.20 | ~$0.35 | ~$0.15 |
| **Assembled PCB Subtotal** | **~$7.50 (₹640)** | **~$3.67 (₹310)** | **~$2.99 (₹255)** |
| Bare `1.28"` GC9A01 FPC Panel *(external)* | ~$3.00 | ~$2.10 | ~$1.35 |
| `800 mAh` LiPo Pouch w/ PCM *(external)* | ~$2.20 | ~$1.60 | ~$1.10 |
| 3D-Printed PETG Enclosure *(or injection later)* | ~$1.20 | ~$0.80 | ~$0.35 (mold) |
| **Total Electronics + Display + Battery** | **~$12.70 (~₹1,080)** | **~$7.37 (~₹625)** | **~$5.44 (~₹460)** |

*(Prices exclude shipping, GST/IGST customs ~18%, and final packing. Expect ~₹1,500–₹2,800 shipping+customs on a 5-pc JLCPCB India order.)*

---

## 4. Files in This Designer Handoff Package

| File | Purpose |
| :--- | :--- |
| [BOM_JLCPCB_LCSC.csv](BOM_JLCPCB_LCSC.csv) | Exact JLCPCB / LCSC part numbers, tiers, quantities & cost |
| [SCHEMATIC_NETLIST_SPEC.md](SCHEMATIC_NETLIST_SPEC.md) | Complete pin-by-pin schematic netlist (6 blocks, zero ambiguity) |
| [PCB_LAYOUT_AND_DFM_SPEC.md](PCB_LAYOUT_AND_DFM_SPEC.md) | `Ø44 mm` placement coords, antenna keepout, trace widths & DFM checklist |
| [FIRMWARE_C3_MIGRATION.md](FIRMWARE_C3_MIGRATION.md) | Exact 4-step firmware switch from S3 to C3 (pin map + 16 KB RLE buffer) |
| [MotoMaps_PCB_Outline.dxf](MotoMaps_PCB_Outline.dxf) | Importable AutoCAD R12 DXF board outline (`Ø44 mm` + notch + port markers) |
| [MotoMaps_PCB_Layout_v1.png](MotoMaps_PCB_Layout_v1.png) | Visual 1:1 layout blueprint (`B.Cu` SMT + `F.Cu` display + keepout) |
| [MotoMaps_PCB_Schematic_Block.png](MotoMaps_PCB_Schematic_Block.png) | Color-coded electrical block schematic diagram |

---

## 5. Questions to Confirm With Your PCB Designer / Display Supplier Before Ordering
1. **Verify your exact bare `GC9A01` panel FPC pinout & contact side** (`12-pin` bottom-contact vs top-contact vs `18-pin`!) — the designer must match `J2` to the **exact panel SKU you buy**.
2. **Confirm your `800 mAh` LiPo pouch has a built-in PCM protection PCB** (tiny narrow strip under yellow Kapton tape at the wires). If buying bare unprotected cells, ask the designer to add `DW01A + FS8205A` (~$0.09 extra).
3. **Confirm exact USB-C & button protrusion vs. `MotoMaps_3D_Design/pcb-enclosure-stl/`** — both folders share the exact `Ø44.0 mm` PCB, `USB-C` at `-Y`, `SW1` at `+X`, and `+Y` orientation notch.
