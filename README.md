# MotoMaps Firmware (ESP32-S3 N16R8 + 1.28" GC9A01)

Round 2-wheeler navigation display firmware built with **ESP-IDF v6.1.1** (same toolchain as `H2O_Smart_Bottle`).

Currently running **Phase 1: Hardcoded Bangalore Demo** (breadboard bring-up & UI validation before adding BLE and the mobile app).

---

## 1. Breadboard Wiring (7-Pin GC9A01 Display)

> **Important:** Wire everything while **USB is unplugged**. Connect `VCC` to **3V3** (not 5V).

| Display Pin | ESP32-S3 N16R8 Pin | Wire Role |
| :--- | :--- | :--- |
| **VCC** | **3V3** | 3.3V power (backlight turns on automatically) |
| **GND** | **GND** | Ground |
| **SCL** | **GPIO 12** | SPI Clock (`SCLK`) |
| **SDA** | **GPIO 11** | SPI Data (`MOSI`) |
| **DC** | **GPIO 14** | Data / Command select |
| **CS** | **GPIO 10** | Chip Select |
| **RST** | **GPIO 9** | Hardware Reset |

---

## 2. Step-by-Step Connection Verification

1. **Before plugging in USB (Safety check):**
   - Double-check `VCC → 3V3` and `GND → GND` (never swapped).
   - Check that no two adjacent breadboard rows are bridged or shorted.
   - Gently tug each jumper wire to make sure it sits firmly in both headers.
   - *(Optional multimeter check)*: Continuity test confirms `VCC` and `GND` are **not** shorted together.
2. **Power-on check (first 2 seconds):**
   - Plug in USB. The 1.28" backlight should light up (soft glow even before flashing).
   - The ESP32-S3 power LED should turn on; nothing should feel hot.
3. **Serial port & boot check:**
   - Open **IDF v6.1.1 PowerShell** from your Desktop and verify the board appears as a `COM` port.
   - After flashing, the serial monitor prints:
     - `PSRAM detected: 8388608 bytes` (confirms N16R8 module)
     - The exact pin table (`SCL=12, SDA=11, CS=10, DC=14, RST=9`)
     - `GC9A01 ready`
4. **On-screen 6-second self-test (runs automatically at boot):**
   - **RED CHECK** (1 s) → **GREEN CHECK** (1 s) → **BLUE CHECK** (1 s)
   - **Wiring & Orientation Card** (3 s): white outer ring, `TOP` arrow pointing straight up, `RED / GREEN / BLUE` bars, `MOTOMAPS 240x240 OK`.
   - If colors look swapped or screen is upside-down, run `idf.py menuconfig` → **MotoMaps Display Configuration** and toggle `BGR`, `Invert`, `Mirror X/Y`, or `Swap X/Y`.
5. **Hardcoded Bangalore Demo Loop:**
   - Starts on `100ft Rd` with a **blue free route** and **red traffic jam** ahead on `CMH Rd`.
   - Triggers **`REROUTE`** with an amber spinner, dims the old jammed road, and draws the **blue bypass** via `Ulsoor Rd`.
   - Hits a short **red traffic zone** before arriving at `MG Road` (green pin + `ARRIVED` card), then loops.

---

## 3. Build, Flash & Monitor (ESP-IDF v6.1.1)

Open **IDF v6.1.1 PowerShell** from your Desktop, then:

```powershell
cd C:\Users\vishw\Desktop\MotoMaps
idf.py set-target esp32s3
idf.py build
idf.py -p COMx flash monitor
```

Replace `COMx` with your ESP32-S3 port (check in Device Manager → Ports, or run `[System.IO.Ports.SerialPort]::GetPortNames()`).
Press `Ctrl + ]` to exit the monitor.

---

## 4. Quick Troubleshooting

| Symptom | Likely Cause | Fix |
| :--- | :--- | :--- |
| Screen stays completely dark | `VCC` or `GND` loose | Check `VCC → 3V3`, `GND → GND`, test another jumper |
| Backlight glows, screen stays white/blank | `SCL`, `SDA`, `CS`, `DC`, or `RST` loose/swapped | Re-seat wires one by one matching the table above |
| Red & blue are swapped | Panel uses RGB instead of BGR | `idf.py menuconfig` → uncheck `Use BGR color order` |
| Black looks white (inverted colors) | Panel needs INVOFF | `idf.py menuconfig` → uncheck `Enable Display Inversion` |
| Upside-down or sideways | Rotation preference | `idf.py menuconfig` → toggle `Mirror X/Y` or `Swap X/Y` |
| Flicker / garbled pixels | Long/loose breadboard jumper | Lower SPI clock to `10 MHz` in `menuconfig` |
