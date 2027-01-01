#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"
#include "driver/spi_master.h"

#ifdef __cplusplus
extern "C" {
#endif

#define GC9A01_WIDTH  240
#define GC9A01_HEIGHT 240

/** Convert 8-bit R, G, B (0..255) to native little-endian RGB565. */
static inline uint16_t gc9a01_rgb565(uint8_t r, uint8_t g, uint8_t b)
{
    return (uint16_t)(((uint16_t)(r & 0xF8) << 8) |
                      ((uint16_t)(g & 0xFC) << 3) |
                      ((uint16_t)(b >> 3)));
}

typedef struct {
    spi_host_device_t spi_host;
    int pin_scl;
    int pin_sda;
    int pin_cs;
    int pin_dc;
    int pin_rst;
    uint32_t spi_clock_hz;
    bool bgr_order;     /*!< True for standard GC9A01 panels (MADCTL BGR bit) */
    bool invert_colors; /*!< True for standard GC9A01 panels (INVON 0x21) */
    bool mirror_x;      /*!< Flip horizontally if text looks mirrored */
    bool mirror_y;      /*!< Flip vertically if upside-down */
    bool swap_xy;       /*!< Rotate 90 degrees by swapping X/Y */
} gc9a01_config_t;

typedef struct gc9a01_dev *gc9a01_handle_t;

/**
 * @brief Initialize SPI bus, panel IO, reset pin, and GC9A01 display registers.
 */
esp_err_t gc9a01_init(const gc9a01_config_t *config, gc9a01_handle_t *out_handle);

/**
 * @brief Flush a full 240x240 native RGB565 framebuffer to the display.
 *
 * Byte-swapping to big-endian SPI wire order is handled internally using a
 * small internal DMA-capable strip buffer, so fb may live in PSRAM or SRAM.
 */
esp_err_t gc9a01_flush_framebuffer(gc9a01_handle_t handle, const uint16_t *fb);

/**
 * @brief Fill the entire 240x240 display with a single solid RGB565 color.
 */
esp_err_t gc9a01_fill_solid(gc9a01_handle_t handle, uint16_t color);

/**
 * @brief Release display resources and SPI bus.
 */
esp_err_t gc9a01_deinit(gc9a01_handle_t handle);

#ifdef __cplusplus
}
#endif
