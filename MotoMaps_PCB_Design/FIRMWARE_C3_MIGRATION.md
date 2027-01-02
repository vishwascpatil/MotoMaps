# Firmware Migration Checklist: `ESP32-S3` → `ESP32-C3` Custom PCB

Only **4 tiny edits** are needed in the existing MotoMaps firmware (`main/`, `components/`, `sdkconfig.defaults`) to run on the custom `ESP32-C3-MINI-1-N4` PCB — zero protocol changes needed in `MotoMaps_MobileApp`!

---

## 1. Create `partitions_4mb.csv` (for 4 MB built-in Flash)
```csv
# Name,   Type, SubType, Offset,   Size,     Flags
nvs,      data, nvs,     0x9000,   0x6000,
otadata,  data, ota,     0xf000,   0x2000,
phy_init, data, phy,     0x11000,  0x1000,
ota_0,    app,  ota_0,   0x20000,  0x1B0000,
ota_1,    app,  ota_1,   0x1D0000, 0x1B0000,
```
*(Gives dual-bank OTA updates inside 4 MB flash with ~1.7 MB per app slot — typical MotoMaps BLE+GC9A01 binary is ~650–850 KB!)*

---

## 2. Create `sdkconfig.c3` (Target + Pin Map + No PSRAM)
```ini
CONFIG_IDF_TARGET="esp32c3"
CONFIG_ESPTOOLPY_FLASHSIZE_4MB=y
CONFIG_ESPTOOLPY_FLASHSIZE="4MB"
CONFIG_ESPTOOLPY_FLASHMODE_DIO=y
CONFIG_ESPTOOLPY_FLASHFREQ_80M=y

# No PSRAM on ESP32-C3
CONFIG_SPIRAM=n

CONFIG_PARTITION_TABLE_CUSTOM=y
CONFIG_PARTITION_TABLE_CUSTOM_FILENAME="partitions_4mb.csv"

# Native USB Serial/JTAG Console (zero CH340 needed!)
CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y

# GC9A01 Hardware SPI2 (IO_MUX native pins -> 40 MHz clean!)
CONFIG_MOTOMAPS_SPI_HOST_SPI2=y
CONFIG_MOTOMAPS_PIN_SCL=6
CONFIG_MOTOMAPS_PIN_SDA=7
CONFIG_MOTOMAPS_PIN_CS=10
CONFIG_MOTOMAPS_PIN_DC=4
CONFIG_MOTOMAPS_PIN_RST=3
CONFIG_MOTOMAPS_SPI_CLOCK_MHZ=40
CONFIG_MOTOMAPS_COLOR_BGR=y
CONFIG_MOTOMAPS_INVERT_COLORS=y

# NimBLE BLE 5.0 (same UUIDs & MTU 512!)
CONFIG_BT_ENABLED=y
CONFIG_BT_BLE_ENABLED=y
CONFIG_BT_BLUEDROID_ENABLED=n
CONFIG_BT_NIMBLE_ENABLED=y
CONFIG_BT_NIMBLE_MAX_CONNECTIONS=1
CONFIG_BT_NIMBLE_ATT_PREFERRED_MTU=512
```

---

## 3. Shrink `BLE_NAV_MAX_FRAME_BYTES` (Saves **144 KB** Internal SRAM!)
In `components/ble_nav/include/ble_nav.h`:
```c
// Before (S3 with 8 MB PSRAM):
// #define BLE_NAV_MAX_FRAME_BYTES 65536U

// After (C3 400 KB internal SRAM — real RLE frames are ~4-8 KB!):
#define BLE_NAV_MAX_FRAME_BYTES 16384U
```
- Buffer memory check on `ESP32-C3`:
  - `fb` (`240 × 240 × 2`): `115,200 B`
  - `dma_strip` (`20 × 240 × 2`): `9,600 B`
  - `s_rx_buf` + `s_ready_buf` + `rle_copy` (`3 × 16,384`): `49,152 B`
  - **Total = `173,952 B` (169.9 KB)** → comfortably fits inside ~240 KB available heap after NimBLE + FreeRTOS!
- *(Bonus: if you want even more headroom, decode straight from `s_ready_buf` under mutex and drop `rle_copy`, freeing another `16 KB`!)*

---

## 4. Enable Hardware Extras (Backlight PWM, Battery ADC, Side Button)
- **Backlight PWM (`GPIO5`):** Configure `LEDC` channel (`5 kHz`, 8-bit) driving `Q2` (`AO3400A`) gate — `100%` duty in day mode, `30%` duty in night mode, `0%` in standby!
- **Battery Voltage (`GPIO0 / ADC1_CH0`):** Read `mV` via `esp_adc_oneshot` + `adc_cali`, multiply by `2.0` (`100k/100k` divider) → maps `3.30–4.20 V` directly to `0–100%` battery!
- **Side Button (`GPIO9`):** Active-low input (internal pull-up enabled) — short press toggles Day/Night or dim brightness; long press (`3 s`) enters deep sleep (`~10 µA`!).

Build command once board arrives:
```bash
idf.py set-target esp32c3
idf.py -D SDKCONFIG_DEFAULTS=sdkconfig.c3 build flash monitor
```
*(No USB-to-UART drivers required — plugs straight into laptop via USB-C!)*
