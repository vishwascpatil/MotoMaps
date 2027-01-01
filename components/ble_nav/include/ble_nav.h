#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * MotoMaps BLE v1 GATT Protocol
 *   Device Name : "MotoMaps"
 *   Service UUID: 7d800001-4a1c-4f2b-9b63-6d6f746f6d61
 *   RX Char UUID: 7d800002-4a1c-4f2b-9b63-6d6f746f6d61 (Write / WriteNoRsp)
 *   TX Char UUID: 7d800003-4a1c-4f2b-9b63-6d6f746f6d61 (Read / Notify)
 *
 * RX packet opcodes:
 *   0x01 FRAME_BEGIN : [0x01, frame_id_u8, flags_u8, total_len_u32_le, crc16_u16_le]
 *   0x02 FRAME_DATA  : [0x02, frame_id_u8, offset_u16_le, payload...]
 *   0x03 FRAME_END   : [0x03, frame_id_u8]
 *   0x04 MODE_CMD    : [0x04, mode_u8] (0=WAIT, 1=LIVE, 2=DEMO)
 *
 * TX status notification (4 bytes):
 *   [status_u8, frame_id_u8, mode_u8, error_u8]
 *   status: 0x01=ACK, 0x02=NACK, 0x03=CONNECTED/READY, 0x04=MODE_CHANGED
 */

#define BLE_NAV_MAX_FRAME_BYTES 65536U

typedef enum {
    BLE_NAV_MODE_WAIT = 0,
    BLE_NAV_MODE_LIVE = 1,
    BLE_NAV_MODE_DEMO = 2,
} ble_nav_mode_t;

typedef struct {
    uint8_t frame_id;
    uint8_t flags;
    size_t len;
    uint8_t *data;
} ble_nav_frame_t;

/** Initialize NimBLE stack and begin advertising as "MotoMaps". */
esp_err_t ble_nav_init(void);

/** True if a phone is currently connected over BLE. */
bool ble_nav_is_connected(void);

/** Current display mode requested by the phone (or auto-switched on frame arrival). */
ble_nav_mode_t ble_nav_get_mode(void);

/** Returns a short suffix of the device BT address (e.g. "81:0C") for display. */
const char *ble_nav_get_mac_suffix(void);

/**
 * @brief Non-blocking fetch of the latest completed compressed map frame.
 *
 * Copies frame bytes into out_buf (size >= BLE_NAV_MAX_FRAME_BYTES).
 * Returns true if a new frame was copied.
 */
bool ble_nav_take_frame(uint8_t *out_buf, size_t out_cap, size_t *out_len,
                        uint8_t *out_flags, uint8_t *out_frame_id);

/**
 * @brief Decode a 16-color extended-RLE 240x240 buffer into native RGB565 fb.
 */
esp_err_t ble_nav_decode_rle16(const uint8_t *rle, size_t rle_len, uint16_t *fb_rgb565);

/** CRC-16/CCITT-FALSE used for BLE frame verification. */
uint16_t ble_nav_crc16(const uint8_t *data, size_t len);

#ifdef __cplusplus
}
#endif
