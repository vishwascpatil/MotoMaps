#include "gc9a01.h"

#include <stdlib.h>
#include <string.h>
#include "driver/gpio.h"
#include "esp_heap_caps.h"
#include "esp_lcd_panel_io.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static const char *TAG = "gc9a01";

/* 20 lines * 240 px * 2 bytes = 9,600 bytes internal DMA buffer */
#define GC9A01_STRIP_LINES  20
#define GC9A01_STRIP_PIXELS (GC9A01_WIDTH * GC9A01_STRIP_LINES)

struct gc9a01_dev {
    spi_host_device_t spi_host;
    int pin_rst;
    esp_lcd_panel_io_handle_t io;
    uint16_t *dma_strip;
};

typedef struct {
    uint8_t cmd;
    const uint8_t *data;
    uint8_t len;
    uint16_t delay_ms;
} gc9a01_init_cmd_t;

/* Standard GC9A01A initialization table (240x240 round TFT) */
static const uint8_t s_c_eb[] = {0x14};
static const uint8_t s_c_84[] = {0x40};
static const uint8_t s_c_85[] = {0xFF};
static const uint8_t s_c_86[] = {0xFF};
static const uint8_t s_c_87[] = {0xFF};
static const uint8_t s_c_88[] = {0x0A};
static const uint8_t s_c_89[] = {0x21};
static const uint8_t s_c_8a[] = {0x00};
static const uint8_t s_c_8b[] = {0x80};
static const uint8_t s_c_8c[] = {0x01};
static const uint8_t s_c_8d[] = {0x01};
static const uint8_t s_c_8e[] = {0xFF};
static const uint8_t s_c_8f[] = {0xFF};
static const uint8_t s_c_b6[] = {0x00, 0x20};
static const uint8_t s_c_3a[] = {0x05}; /* 16-bit/pixel RGB565 */
static const uint8_t s_c_90[] = {0x08, 0x08, 0x08, 0x08};
static const uint8_t s_c_bd[] = {0x06};
static const uint8_t s_c_bc[] = {0x00};
static const uint8_t s_c_ff[] = {0x60, 0x01, 0x04};
static const uint8_t s_c_c3[] = {0x13};
static const uint8_t s_c_c4[] = {0x13};
static const uint8_t s_c_c9[] = {0x22};
static const uint8_t s_c_be[] = {0x11};
static const uint8_t s_c_e1[] = {0x10, 0x0E};
static const uint8_t s_c_df[] = {0x21, 0x0C, 0x02};
static const uint8_t s_c_f0[] = {0x45, 0x09, 0x08, 0x08, 0x26, 0x2A};
static const uint8_t s_c_f1[] = {0x43, 0x70, 0x72, 0x36, 0x37, 0x6F};
static const uint8_t s_c_f2[] = {0x45, 0x09, 0x08, 0x08, 0x26, 0x2A};
static const uint8_t s_c_f3[] = {0x43, 0x70, 0x72, 0x36, 0x37, 0x6F};
static const uint8_t s_c_ed[] = {0x1B, 0x0B};
static const uint8_t s_c_ae[] = {0x77};
static const uint8_t s_c_cd[] = {0x63};
static const uint8_t s_c_70[] = {0x07, 0x07, 0x04, 0x0E, 0x0F, 0x09, 0x07, 0x08, 0x03};
static const uint8_t s_c_e8[] = {0x34};
static const uint8_t s_c_62[] = {0x18, 0x0D, 0x71, 0xED, 0x70, 0x70, 0x18, 0x0F, 0x71, 0xEF, 0x70, 0x70};
static const uint8_t s_c_63[] = {0x18, 0x11, 0x71, 0xF1, 0x70, 0x70, 0x18, 0x13, 0x71, 0xF3, 0x70, 0x70};
static const uint8_t s_c_64[] = {0x28, 0x29, 0xF1, 0x01, 0xF1, 0x00, 0x07};
static const uint8_t s_c_66[] = {0x3C, 0x00, 0xCD, 0x67, 0x45, 0x45, 0x10, 0x00, 0x00, 0x00};
static const uint8_t s_c_67[] = {0x00, 0x3C, 0x00, 0x00, 0x00, 0x01, 0x54, 0x10, 0x32, 0x98};
static const uint8_t s_c_74[] = {0x10, 0x85, 0x80, 0x00, 0x00, 0x4E, 0x00};
static const uint8_t s_c_98[] = {0x3E, 0x07};

static const gc9a01_init_cmd_t s_init_cmds[] = {
    {0xEF, NULL,   0, 0},
    {0xEB, s_c_eb, sizeof(s_c_eb), 0},
    {0xFE, NULL,   0, 0},
    {0xEF, NULL,   0, 0},
    {0xEB, s_c_eb, sizeof(s_c_eb), 0},
    {0x84, s_c_84, sizeof(s_c_84), 0},
    {0x85, s_c_85, sizeof(s_c_85), 0},
    {0x86, s_c_86, sizeof(s_c_86), 0},
    {0x87, s_c_87, sizeof(s_c_87), 0},
    {0x88, s_c_88, sizeof(s_c_88), 0},
    {0x89, s_c_89, sizeof(s_c_89), 0},
    {0x8A, s_c_8a, sizeof(s_c_8a), 0},
    {0x8B, s_c_8b, sizeof(s_c_8b), 0},
    {0x8C, s_c_8c, sizeof(s_c_8c), 0},
    {0x8D, s_c_8d, sizeof(s_c_8d), 0},
    {0x8E, s_c_8e, sizeof(s_c_8e), 0},
    {0x8F, s_c_8f, sizeof(s_c_8f), 0},
    {0xB6, s_c_b6, sizeof(s_c_b6), 0},
    {0x3A, s_c_3a, sizeof(s_c_3a), 0},
    {0x90, s_c_90, sizeof(s_c_90), 0},
    {0xBD, s_c_bd, sizeof(s_c_bd), 0},
    {0xBC, s_c_bc, sizeof(s_c_bc), 0},
    {0xFF, s_c_ff, sizeof(s_c_ff), 0},
    {0xC3, s_c_c3, sizeof(s_c_c3), 0},
    {0xC4, s_c_c4, sizeof(s_c_c4), 0},
    {0xC9, s_c_c9, sizeof(s_c_c9), 0},
    {0xBE, s_c_be, sizeof(s_c_be), 0},
    {0xE1, s_c_e1, sizeof(s_c_e1), 0},
    {0xDF, s_c_df, sizeof(s_c_df), 0},
    {0xF0, s_c_f0, sizeof(s_c_f0), 0},
    {0xF1, s_c_f1, sizeof(s_c_f1), 0},
    {0xF2, s_c_f2, sizeof(s_c_f2), 0},
    {0xF3, s_c_f3, sizeof(s_c_f3), 0},
    {0xED, s_c_ed, sizeof(s_c_ed), 0},
    {0xAE, s_c_ae, sizeof(s_c_ae), 0},
    {0xCD, s_c_cd, sizeof(s_c_cd), 0},
    {0x70, s_c_70, sizeof(s_c_70), 0},
    {0xE8, s_c_e8, sizeof(s_c_e8), 0},
    {0x62, s_c_62, sizeof(s_c_62), 0},
    {0x63, s_c_63, sizeof(s_c_63), 0},
    {0x64, s_c_64, sizeof(s_c_64), 0},
    {0x66, s_c_66, sizeof(s_c_66), 0},
    {0x67, s_c_67, sizeof(s_c_67), 0},
    {0x74, s_c_74, sizeof(s_c_74), 0},
    {0x98, s_c_98, sizeof(s_c_98), 0},
    {0x35, NULL,   0, 0}, /* TEON */
};

static inline uint16_t swap16(uint16_t v)
{
    return (uint16_t)((v << 8) | (v >> 8));
}

static esp_err_t hw_reset(int pin_rst)
{
    if (pin_rst < 0) {
        return ESP_OK;
    }
    gpio_config_t io_conf = {
        .pin_bit_mask = (1ULL << pin_rst),
        .mode = GPIO_MODE_OUTPUT,
        .pull_up_en = GPIO_PULLUP_DISABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    esp_err_t err = gpio_config(&io_conf);
    if (err != ESP_OK) {
        return err;
    }
    gpio_set_level((gpio_num_t)pin_rst, 1);
    vTaskDelay(pdMS_TO_TICKS(10));
    gpio_set_level((gpio_num_t)pin_rst, 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level((gpio_num_t)pin_rst, 1);
    vTaskDelay(pdMS_TO_TICKS(120));
    return ESP_OK;
}

static esp_err_t set_window(esp_lcd_panel_io_handle_t io, uint16_t x0, uint16_t y0, uint16_t x1, uint16_t y1)
{
    uint8_t col_data[4] = {
        (uint8_t)(x0 >> 8), (uint8_t)(x0 & 0xFF),
        (uint8_t)(x1 >> 8), (uint8_t)(x1 & 0xFF),
    };
    uint8_t row_data[4] = {
        (uint8_t)(y0 >> 8), (uint8_t)(y0 & 0xFF),
        (uint8_t)(y1 >> 8), (uint8_t)(y1 & 0xFF),
    };
    esp_err_t err = esp_lcd_panel_io_tx_param(io, 0x2A, col_data, sizeof(col_data));
    if (err != ESP_OK) {
        return err;
    }
    return esp_lcd_panel_io_tx_param(io, 0x2B, row_data, sizeof(row_data));
}

esp_err_t gc9a01_init(const gc9a01_config_t *config, gc9a01_handle_t *out_handle)
{
    if (config == NULL || out_handle == NULL) {
        return ESP_ERR_INVALID_ARG;
    }

    ESP_LOGI(TAG, "Init GC9A01: host=%d SCL=%d SDA=%d CS=%d DC=%d RST=%d clk=%lu Hz",
             (int)config->spi_host, config->pin_scl, config->pin_sda,
             config->pin_cs, config->pin_dc, config->pin_rst,
             (unsigned long)config->spi_clock_hz);

    struct gc9a01_dev *dev = calloc(1, sizeof(*dev));
    if (dev == NULL) {
        return ESP_ERR_NO_MEM;
    }
    dev->spi_host = config->spi_host;
    dev->pin_rst = config->pin_rst;

    dev->dma_strip = heap_caps_malloc(GC9A01_STRIP_PIXELS * sizeof(uint16_t),
                                      MALLOC_CAP_DMA | MALLOC_CAP_INTERNAL);
    if (dev->dma_strip == NULL) {
        free(dev);
        return ESP_ERR_NO_MEM;
    }

    spi_bus_config_t bus_cfg = {
        .sclk_io_num = config->pin_scl,
        .mosi_io_num = config->pin_sda,
        .miso_io_num = -1,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .max_transfer_sz = GC9A01_STRIP_PIXELS * (int)sizeof(uint16_t) + 16,
    };

    esp_err_t err = spi_bus_initialize(config->spi_host, &bus_cfg, SPI_DMA_CH_AUTO);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "spi_bus_initialize failed: %s", esp_err_to_name(err));
        goto fail_strip;
    }

    esp_lcd_panel_io_spi_config_t io_cfg = {
        .cs_gpio_num = (gpio_num_t)config->pin_cs,
        .dc_gpio_num = (gpio_num_t)config->pin_dc,
        .spi_mode = 0,
        .pclk_hz = config->spi_clock_hz,
        .trans_queue_depth = 2,
        .lcd_cmd_bits = 8,
        .lcd_param_bits = 8,
    };

    err = esp_lcd_new_panel_io_spi((esp_lcd_spi_bus_handle_t)config->spi_host, &io_cfg, &dev->io);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "esp_lcd_new_panel_io_spi failed: %s", esp_err_to_name(err));
        goto fail_bus;
    }

    err = hw_reset(config->pin_rst);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "Hardware reset failed: %s", esp_err_to_name(err));
        goto fail_io;
    }

    /* Send panel init commands (before sleep-out) */
    for (size_t i = 0; i < sizeof(s_init_cmds) / sizeof(s_init_cmds[0]); i++) {
        err = esp_lcd_panel_io_tx_param(dev->io, s_init_cmds[i].cmd,
                                        s_init_cmds[i].data, s_init_cmds[i].len);
        if (err != ESP_OK) {
            ESP_LOGE(TAG, "Init cmd 0x%02X failed: %s", s_init_cmds[i].cmd, esp_err_to_name(err));
            goto fail_io;
        }
        if (s_init_cmds[i].delay_ms > 0) {
            vTaskDelay(pdMS_TO_TICKS(s_init_cmds[i].delay_ms));
        }
    }

    /* Configure orientation & color order (MADCTL 0x36) */
    uint8_t madctl = 0;
    if (config->bgr_order) madctl |= 0x08;
    if (config->mirror_x)  madctl |= 0x40;
    if (config->mirror_y)  madctl |= 0x80;
    if (config->swap_xy)   madctl |= 0x20;
    err = esp_lcd_panel_io_tx_param(dev->io, 0x36, &madctl, 1);
    if (err != ESP_OK) {
        goto fail_io;
    }

    /* Display inversion: GC9A01 IPS round panels normally require 0x21 (INVON) */
    uint8_t inv_cmd = config->invert_colors ? 0x21 : 0x20;
    err = esp_lcd_panel_io_tx_param(dev->io, inv_cmd, NULL, 0);
    if (err != ESP_OK) {
        goto fail_io;
    }

    /* Sleep Out & Display On only after orientation/inversion are configured */
    err = esp_lcd_panel_io_tx_param(dev->io, 0x11, NULL, 0);
    if (err != ESP_OK) {
        goto fail_io;
    }
    vTaskDelay(pdMS_TO_TICKS(120));

    err = esp_lcd_panel_io_tx_param(dev->io, 0x29, NULL, 0);
    if (err != ESP_OK) {
        goto fail_io;
    }
    vTaskDelay(pdMS_TO_TICKS(20));

    ESP_LOGI(TAG, "GC9A01 ready (MADCTL=0x%02X, invert=%d)", madctl, (int)config->invert_colors);
    *out_handle = dev;
    return ESP_OK;

fail_io:
    esp_lcd_panel_io_del(dev->io);
fail_bus:
    spi_bus_free(config->spi_host);
fail_strip:
    heap_caps_free(dev->dma_strip);
    free(dev);
    return err;
}

esp_err_t gc9a01_flush_framebuffer(gc9a01_handle_t handle, const uint16_t *fb)
{
    if (handle == NULL || fb == NULL) {
        return ESP_ERR_INVALID_ARG;
    }

    for (uint16_t y = 0; y < GC9A01_HEIGHT; y += GC9A01_STRIP_LINES) {
        uint16_t lines = GC9A01_STRIP_LINES;
        if (y + lines > GC9A01_HEIGHT) {
            lines = (uint16_t)(GC9A01_HEIGHT - y);
        }
        size_t px_count = (size_t)GC9A01_WIDTH * lines;

        /* set_window calls tx_param, which drains any pending DMA tx_color first,
           making dma_strip safe to refill immediately afterward. */
        esp_err_t err = set_window(handle->io, 0, y, GC9A01_WIDTH - 1, (uint16_t)(y + lines - 1));
        if (err != ESP_OK) {
            return err;
        }

        const uint16_t *src = &fb[(size_t)y * GC9A01_WIDTH];
        uint16_t *dst = handle->dma_strip;
        for (size_t i = 0; i < px_count; i++) {
            dst[i] = swap16(src[i]);
        }

        err = esp_lcd_panel_io_tx_color(handle->io, 0x2C, dst, px_count * sizeof(uint16_t));
        if (err != ESP_OK) {
            return err;
        }
    }

    /* Drain final strip transfer so fb/strip are idle before returning */
    return esp_lcd_panel_io_tx_param(handle->io, 0x00, NULL, 0);
}

esp_err_t gc9a01_fill_solid(gc9a01_handle_t handle, uint16_t color)
{
    if (handle == NULL) {
        return ESP_ERR_INVALID_ARG;
    }
    uint16_t be_color = swap16(color);
    for (size_t i = 0; i < GC9A01_STRIP_PIXELS; i++) {
        handle->dma_strip[i] = be_color;
    }

    for (uint16_t y = 0; y < GC9A01_HEIGHT; y += GC9A01_STRIP_LINES) {
        uint16_t lines = GC9A01_STRIP_LINES;
        if (y + lines > GC9A01_HEIGHT) {
            lines = (uint16_t)(GC9A01_HEIGHT - y);
        }
        esp_err_t err = set_window(handle->io, 0, y, GC9A01_WIDTH - 1, (uint16_t)(y + lines - 1));
        if (err != ESP_OK) {
            return err;
        }
        err = esp_lcd_panel_io_tx_color(handle->io, 0x2C, handle->dma_strip,
                                        (size_t)GC9A01_WIDTH * lines * sizeof(uint16_t));
        if (err != ESP_OK) {
            return err;
        }
    }

    return esp_lcd_panel_io_tx_param(handle->io, 0x00, NULL, 0);
}

esp_err_t gc9a01_deinit(gc9a01_handle_t handle)
{
    if (handle == NULL) {
        return ESP_ERR_INVALID_ARG;
    }
    esp_lcd_panel_io_del(handle->io);
    spi_bus_free(handle->spi_host);
    heap_caps_free(handle->dma_strip);
    free(handle);
    return ESP_OK;
}
