# MotoMaps PCB v1 — Complete Schematic & Netlist Specification

All designators match [BOM_JLCPCB_LCSC.csv](BOM_JLCPCB_LCSC.csv). Target chip: **`ESP32-C3-MINI-1-N4`** (official Espressif pin table).

---

## Block 1: USB-C Connector & ESD Protection (`J1`, `U4`, `R1`, `R2`)

| From | Net Name | To | Rule / Notes |
| :--- | :--- | :--- | :--- |
| `J1` A4/A9/B4/B9 (`VBUS`) | `VBUS` | `U4` pin 5 (`VBUS`), `U2` pin 4 (`VCC`), `D1` anode, `Q1` gate, `R8` (`10k`), `C1` (`10uF`) | Tie all 4 VBUS pads together (`≥ 0.6 mm` trace) |
| `J1` A1/A12/B1/B12 + Shield | `GND` | Ground plane | Tie shield tabs directly to GND via short vias |
| `J1` A5 (`CC1`) | `USB_CC1` | `R1` (`5.1 kΩ`) → `GND` | **CRITICAL**: Without 5.1 kΩ, USB-C PD chargers output 0 V! |
| `J1` B5 (`CC2`) | `USB_CC2` | `R2` (`5.1 kΩ`) → `GND` | Separate resistor (do NOT tie CC1 & CC2 together) |
| `J1` A7/B7 (`D-`) | `USB_DN` | `U4` pin 1 & pin 6 → `U1` **Pad 26 (`GPIO18 / USB_D-`)** | Route differential pair side-by-side (`< 0.5 mm` skew) |
| `J1` A6/B6 (`D+`) | `USB_DP` | `U4` pin 3 & pin 4 → `U1` **Pad 27 (`GPIO19 / USB_D+`)** | Keep short `< 20 mm` over solid GND |
| `U4` pin 2 (`GND`) | `GND` | Ground plane | Place `U4` right next to `J1` |

---

## Block 2: LiPo Charger & True Load-Sharing Power Path (`U2`, `Q1`, `D1`, `LED1`, `LED2`, `J3`)

> **Why load sharing matters:** Without `Q1` + `D1`, the ESP32 drawing power during charging fools `TP4056`'s `C/10` termination detector — causing overcharge wear or never reaching green `STDBY`. Adding `AO3401A` + `SS14` + `10 kΩ` costs only **$0.05**.

| Component / Pin | Net Name | Connects To | Notes |
| :--- | :--- | :--- | :--- |
| `U2` pin 4 (`VCC`) & pin 8 (`CE`) | `VBUS` | `VBUS` rail + `C1` (`10uF`) | Tie `CE` high to `VBUS` so charger runs whenever USB-C plugged in |
| `U2` pin 1 (`TEMP`), pin 3 (`GND`), EP (pin 9) | `GND` | Ground plane + thermal vias | **Mandatory** GND thermal vias under `ESOP-8` exposed pad! |
| `U2` pin 2 (`PROG`) | `PROG` | `R3` (`2.4 kΩ`) → `GND` | `I_chg = 1200 / 2.4k = 500 mA` (0.62C safe for 800 mAh LiPo) |
| `U2` pin 5 (`BAT`) | `VBAT` | `J3` pad 1 (`BAT+`), `Q1` **Drain**, `R10` (`100k`), `C2` (`10uF`) | Keep `VBAT` trace `≥ 0.6 mm` wide |
| `U2` pin 7 (`CHRG#`) | `CHRG_N` | `LED1` cathode (Red); anode → `R12` (`1k`) → `VBUS` | Red ON while charging |
| `U2` pin 6 (`STDBY#`) | `STDBY_N` | `LED2` cathode (Green); anode → `R13` (`1k`) → `VBUS` | Green ON when full |
| `D1` (`SS14`) | `VBUS` → `VSYS` | Anode=`VBUS`, Cathode=`VSYS` | USB powers system directly while charging |
| `Q1` (`AO3401A` P-MOS) | Power-path switch | **Gate**=`VBUS` (with `R8 10k` → `GND`), **Drain**=`VBAT`, **Source**=`VSYS` | **Check orientation!** Body diode conducts `BAT→VSYS` when USB unplugged; when `VBUS=5V`, `Q1` turns OFF cleanly! |
| `J3` pad 2 (`BAT-`) | `GND` | Ground plane | Large `2.5 × 3.5 mm` tinned solder pad for LiPo black wire |

---

## Block 3: 3.3V Low-Dropout Regulator (`U3`, `C3`, `C4`, `C6`)

| Pin | Net Name | Connects To | Notes |
| :--- | :--- | :--- | :--- |
| `U3` (`AP2112K-3.3TRG1`) pin 1 (`VIN`) | `VSYS` | `D1` cathode / `Q1` source + `C2` (`10uF` close to pin 1) | `3.0–5.0 V` input |
| `U3` pin 2 (`GND`) | `GND` | Ground plane | Short direct via |
| `U3` pin 3 (`EN`) | `VSYS` | Tie directly to `VSYS` (always on) | Optional future soft-power pin |
| `U3` pin 4 (`NC`) | — | Leave floating | Do not connect |
| `U3` pin 5 (`VOUT`) | `3V3` | `C3` (`10uF`) + `C4` (`22uF` near `U1`) + `C6` (`100nF` at `U1` pin 3) | **≥ 0.6 mm** `3V3` rail |

---

## Block 4: `ESP32-C3-MINI-1-N4` Core (`U1`, `SW1`, `SW2`, `R4–R7`, `C5`, `C9`)

| `U1` Pad # | Module Name | Net Name | Connection & Rule |
| :---: | :--- | :--- | :--- |
| **3** | `3V3` | `3V3` | `C4` (`22uF`) + `C6` (`100nF`) placed `< 3 mm` from Pad 3 |
| **1, 2, 11, 17, 25, 28, 29, 32–53** | `GND` / EP | `GND` | Solid GND pour + thermal stitching vias under center EP |
| **8** | `EN` (`CHIP_EN`) | `EN` | `R4` (`10 kΩ`) → `3V3`, `C5` (`1 µF`) → `GND`, `SW2` → `GND` (optional/DNP + `TP_EN` pad) |
| **12** | `GPIO0` | `VBAT_ADC` | Junction of `R10` (`100k`→`VBAT`) & `R11` (`100k`→`GND`) + `C8` (`100nF`→`GND`) (`ADC1_CH0`, safe w/ BLE!) |
| **13** | `GPIO1` | `TP_GPIO1` | Spare test pad (future buzzer / hall sensor / ambient light) |
| **14** | `GPIO2` | `STR_GPIO2` | **Strapping pin**: `R5` (`10 kΩ`) → `3V3` (keep high at boot!) |
| **15** | `GPIO3` | `LCD_RST` | `J2` pin 11 (`RESET`, active low) |
| **16** | `GPIO10` | `LCD_CS` | `J2` pin 8 (`CS`, native `FSPICS0`) |
| **18** | `GPIO4` | `LCD_DC` | `J2` pin 7 (`D/C`) |
| **19** | `GPIO5` | `LCD_BL_PWM` | `R14` (`100 Ω`) → `Q2` gate (`R9 10k` → `GND` keeps backlight OFF during boot!) |
| **20** | `GPIO6` | `LCD_SCL` | `J2` pin 9 (`SCL`, native `FSPICLK`!) |
| **21** | `GPIO7` | `LCD_SDA` | `J2` pin 10 (`SDA`, native `FSPID` / MOSI!) |
| **22** | `GPIO8` | `STR_GPIO8` | **Strapping pin**: `R6` (`10 kΩ`) → `3V3` (**critical** for ROM download mode!) |
| **23** | `GPIO9` | `BTN_BOOT` | `SW1` (side button at `+X`) → `GND` + `R7` (`10 kΩ`) → `3V3` + `C9` (`100nF` max, `10nF` preferred!) |
| **26** | `GPIO18` | `USB_DN` | Native USB `D-` via `U4` |
| **27** | `GPIO19` | `USB_DP` | Native USB `D+` via `U4` |
| **30** | `RXD0` (`GPIO20`) | `TP_RX` | Unpopulated debug test pad (`1.2 mm` Ø) |
| **31** | `TXD0` (`GPIO21`) | `TP_TX` | Unpopulated debug test pad (`1.2 mm` Ø) |

> **Boot / Flash Tip:** Hold `SW1` (side button) while plugging in USB-C (or tapping `SW2`/`TP_EN`) to enter USB download mode manually — **though ESP32-C3's native USB Serial/JTAG auto-resets via `esptool` automatically!**

---

## Block 5: Bare `1.28"` Round `GC9A01` Display (`J2`, `Q2`, `R9`, `R14`, `R15`, `C7`)

**Standard 12-Pin `0.5 mm` FPC Pinout** *(confirm against your exact supplier datasheet before ordering PCB!)*:

| `J2` Pin | Symbol | Net Name | Connection |
| :---: | :--- | :--- | :--- |
| 1 | `GND` | `GND` | Ground plane |
| 2 | `LEDK` | `LEDK` | `R15` (`10 Ω`) → **`Q2` (`AO3400A`) Drain** (`Q2` Source → `GND`) |
| 3 | `LEDA` | `3V3` | `3V3` rail (if panel expects 3.0 V typical @ ~30 mA, `R15 = 10 Ω` drops ~0.3 V cleanly!) |
| 4 | `VDD` | `3V3` | `3V3` rail + `C7` (`100nF`) close to `J2` |
| 5 | `GND` | `GND` | Ground plane |
| 6 | `GND` | `GND` | Ground plane |
| 7 | `D/C` | `LCD_DC` | `U1` Pad 18 (`GPIO4`) |
| 8 | `CS` | `LCD_CS` | `U1` Pad 16 (`GPIO10`) |
| 9 | `SCL` | `LCD_SCL` | `U1` Pad 20 (`GPIO6`) |
| 10 | `SDA` | `LCD_SDA` | `U1` Pad 21 (`GPIO7`) |
| 11 | `RESET` | `LCD_RST` | `U1` Pad 15 (`GPIO3`) |
| 12 | `GND` | `GND` | Ground plane |

> **FPC Variant Note:** Some suppliers ship **18-pin** bare GC9A01 panels (exposing `TE` and parallel RGB pins). Tie unused parallel pins per panel datasheet (`IM[3:0]` configured for 4-wire SPI). **Do NOT fabricate `J2` until the exact panel PDF datasheet is verified!**

---

## Block 6: Required Test Pads (Bottom Side `B.Cu`, `1.2 mm` Ø Gold Pads)
- `TP_3V3` (`3V3`), `TP_GND` (`GND`), `TP_VBAT` (`VBAT`), `TP_VBUS` (`VBUS`)
- `TP_EN` (`EN`), `TP_BOOT` (`GPIO9`), `TP_TX` (`GPIO21`), `TP_RX` (`GPIO20`), `TP_GPIO1` (`GPIO1`)
