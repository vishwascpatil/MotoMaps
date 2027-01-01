#include <math.h>
#include <stdio.h>
#include "ble_nav.h"
#include "demo_route.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_psram.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "gc9a01.h"
#include "nav_renderer.h"
#include "sdkconfig.h"

static const char *TAG = "motomaps";

#ifdef CONFIG_MOTOMAPS_SPI_HOST_SPI3
#define MOTOMAPS_SPI_HOST SPI3_HOST
#else
#define MOTOMAPS_SPI_HOST SPI2_HOST
#endif

#ifdef CONFIG_MOTOMAPS_COLOR_BGR
#define MOTOMAPS_BGR_ORDER true
#else
#define MOTOMAPS_BGR_ORDER false
#endif

#ifdef CONFIG_MOTOMAPS_INVERT_COLORS
#define MOTOMAPS_INVERT_COLORS true
#else
#define MOTOMAPS_INVERT_COLORS false
#endif

#ifdef CONFIG_MOTOMAPS_MIRROR_X
#define MOTOMAPS_MIRROR_X true
#else
#define MOTOMAPS_MIRROR_X false
#endif

#ifdef CONFIG_MOTOMAPS_MIRROR_Y
#define MOTOMAPS_MIRROR_Y true
#else
#define MOTOMAPS_MIRROR_Y false
#endif

#ifdef CONFIG_MOTOMAPS_SWAP_XY
#define MOTOMAPS_SWAP_XY true
#else
#define MOTOMAPS_SWAP_XY false
#endif

static float lerp_f(float a, float b, float t)
{
    return a + (b - a) * t;
}

static float lerp_angle_deg(float a, float b, float t)
{
    float diff = b - a;
    while (diff > 180.0f)  diff -= 360.0f;
    while (diff < -180.0f) diff += 360.0f;
    float out = a + diff * t;
    while (out >= 360.0f) out -= 360.0f;
    while (out < 0.0f)    out += 360.0f;
    return out;
}

static void log_boot_banner(void)
{
    size_t psram_size = esp_psram_get_size();
    ESP_LOGI(TAG, "==========================================");
    ESP_LOGI(TAG, " MotoMaps v2 (BLE Live Map Receiver)      ");
    ESP_LOGI(TAG, "==========================================");
    ESP_LOGI(TAG, "PSRAM detected: %u bytes", (unsigned)psram_size);
    ESP_LOGI(TAG, "Pins: SCL=%d SDA=%d CS=%d DC=%d RST=%d | SPI=%d MHz",
             CONFIG_MOTOMAPS_PIN_SCL, CONFIG_MOTOMAPS_PIN_SDA,
             CONFIG_MOTOMAPS_PIN_CS, CONFIG_MOTOMAPS_PIN_DC,
             CONFIG_MOTOMAPS_PIN_RST, CONFIG_MOTOMAPS_SPI_CLOCK_MHZ);
}

static void run_quick_selftest(gc9a01_handle_t lcd, uint16_t *fb)
{
    nav_render_selftest(fb, 0, NULL);
    gc9a01_flush_framebuffer(lcd, fb);
    vTaskDelay(pdMS_TO_TICKS(350));

    nav_render_selftest(fb, 1, NULL);
    gc9a01_flush_framebuffer(lcd, fb);
    vTaskDelay(pdMS_TO_TICKS(350));

    nav_render_selftest(fb, 2, NULL);
    gc9a01_flush_framebuffer(lcd, fb);
    vTaskDelay(pdMS_TO_TICKS(350));

    nav_render_selftest(fb, 3, "BLE READY");
    gc9a01_flush_framebuffer(lcd, fb);
    vTaskDelay(pdMS_TO_TICKS(1200));
}

static void render_demo_frame(uint16_t *fb, int64_t demo_start_us, uint32_t tick, int *last_phase)
{
    const size_t wp_count = sizeof(s_demo_path) / sizeof(s_demo_path[0]);
    const float seg_duration_s = 1.9f;
    const float total_travel_s = (float)(wp_count - 1) * seg_duration_s;
    const float cycle_s = total_travel_s + 3.5f;

    float elapsed_s = (float)(esp_timer_get_time() - demo_start_us) / 1000000.0f;
    float t_cycle = fmodf(elapsed_s, cycle_s);

    float rider_x, rider_y, heading_deg, progress;
    bool arrived = false;
    size_t seg_idx = 0;

    if (t_cycle >= total_travel_s) {
        rider_x = s_demo_path[wp_count - 1].x;
        rider_y = s_demo_path[wp_count - 1].y;
        heading_deg = s_demo_path[wp_count - 1].heading_deg;
        progress = 1.0f;
        arrived = true;
        seg_idx = wp_count - 1;
    } else {
        float pos = t_cycle / seg_duration_s;
        seg_idx = (size_t)pos;
        if (seg_idx >= wp_count - 1) seg_idx = wp_count - 2;
        float frac = pos - (float)seg_idx;

        rider_x = lerp_f(s_demo_path[seg_idx].x, s_demo_path[seg_idx + 1].x, frac);
        rider_y = lerp_f(s_demo_path[seg_idx].y, s_demo_path[seg_idx + 1].y, frac);
        heading_deg = lerp_angle_deg(s_demo_path[seg_idx].heading_deg,
                                     s_demo_path[seg_idx + 1].heading_deg, frac);
        progress = t_cycle / total_travel_s;
    }

    nav_state_t st = {
        .rider_x = rider_x,
        .rider_y = rider_y,
        .heading_deg = heading_deg,
        .px_per_meter = 0.85f,
        .dest_x = -190.0f,
        .dest_y = 20.0f,
        .roads = s_blr_roads,
        .road_count = (uint16_t)(sizeof(s_blr_roads) / sizeof(s_blr_roads[0])),
        .is_demo = true,
        .progress = progress,
        .arrived = arrived,
        .anim_tick = tick,
    };

    int phase = 0;
    if (arrived) {
        phase = 5;
        st.route = s_route_alternate;
        st.route_count = (uint16_t)(sizeof(s_route_alternate) / sizeof(s_route_alternate[0]));
        st.next_turn = NAV_TURN_ARRIVE;
        st.street_name = "MG ROAD BLR";
        st.eta_text = "0m";
        st.remaining_m = 0;
        st.speed_kmh = 0;
    } else if (t_cycle < 2.2f) {
        phase = 0;
        st.route = s_route_initial;
        st.route_count = (uint16_t)(sizeof(s_route_initial) / sizeof(s_route_initial[0]));
        st.next_turn = NAV_TURN_LEFT;
        st.next_turn_m = 140;
        st.street_name = "CMH RD (JAM)";
        st.eta_text = "14m";
        st.remaining_m = 2100;
        st.speed_kmh = 28;
    } else if (t_cycle < 5.0f) {
        phase = 1;
        st.rerouting = true;
        st.route = s_route_rerouting;
        st.route_count = (uint16_t)(sizeof(s_route_rerouting) / sizeof(s_route_rerouting[0]));
        st.eta_text = "--";
        st.remaining_m = 1950;
        st.speed_kmh = 26;
    } else if (seg_idx < 4) {
        phase = 2;
        st.route = s_route_alternate;
        st.route_count = (uint16_t)(sizeof(s_route_alternate) / sizeof(s_route_alternate[0]));
        st.next_turn = NAV_TURN_LEFT;
        st.next_turn_m = (uint32_t)fmaxf(20.0f, 185.0f - rider_y);
        st.street_name = "ULSOOR RD";
        st.eta_text = "9m";
        st.remaining_m = 1650;
        st.speed_kmh = 34;
    } else if (seg_idx < 7) {
        phase = 3;
        st.route = s_route_alternate;
        st.route_count = (uint16_t)(sizeof(s_route_alternate) / sizeof(s_route_alternate[0]));
        st.next_turn = NAV_TURN_LEFT;
        st.next_turn_m = (uint32_t)fmaxf(20.0f, fabsf(rider_x - (-190.0f)));
        st.street_name = "TRINITY LINK";
        st.eta_text = "6m";
        st.remaining_m = 980;
        st.speed_kmh = 36;
    } else {
        phase = 4;
        bool in_red = (rider_y <= 98.0f && rider_y >= 52.0f);
        st.in_heavy_traffic = in_red;
        st.route = s_route_alternate;
        st.route_count = (uint16_t)(sizeof(s_route_alternate) / sizeof(s_route_alternate[0]));
        st.next_turn = NAV_TURN_STRAIGHT;
        st.next_turn_m = (uint32_t)fmaxf(10.0f, rider_y - 20.0f);
        st.street_name = in_red ? "TRAFFIC JAM" : "MG ROAD BLR";
        st.eta_text = in_red ? "4m" : "1m";
        st.remaining_m = (uint16_t)fmaxf(20.0f, (rider_y - 20.0f) * 3.0f);
        st.speed_kmh = in_red ? 12 : 30;
    }

    if (last_phase != NULL && phase != *last_phase) {
        ESP_LOGI(TAG, "Demo phase %d", phase);
        *last_phase = phase;
    }

    nav_render_map_frame(fb, &st);
}

void app_main(void)
{
    log_boot_banner();

    size_t fb_bytes = (size_t)NAV_FB_WIDTH * NAV_FB_HEIGHT * sizeof(uint16_t);
    uint16_t *fb = heap_caps_malloc(fb_bytes, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (fb == NULL) {
        fb = heap_caps_malloc(fb_bytes, MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    }
    uint8_t *rle_copy = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (rle_copy == NULL) {
        rle_copy = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    }
    if (fb == NULL || rle_copy == NULL) {
        ESP_LOGE(TAG, "Out of memory allocating display/BLE buffers");
        return;
    }

    gc9a01_config_t lcd_cfg = {
        .spi_host = MOTOMAPS_SPI_HOST,
        .pin_scl = CONFIG_MOTOMAPS_PIN_SCL,
        .pin_sda = CONFIG_MOTOMAPS_PIN_SDA,
        .pin_cs = CONFIG_MOTOMAPS_PIN_CS,
        .pin_dc = CONFIG_MOTOMAPS_PIN_DC,
        .pin_rst = CONFIG_MOTOMAPS_PIN_RST,
        .spi_clock_hz = (uint32_t)CONFIG_MOTOMAPS_SPI_CLOCK_MHZ * 1000000U,
        .bgr_order = MOTOMAPS_BGR_ORDER,
        .invert_colors = MOTOMAPS_INVERT_COLORS,
        .mirror_x = MOTOMAPS_MIRROR_X,
        .mirror_y = MOTOMAPS_MIRROR_Y,
        .swap_xy = MOTOMAPS_SWAP_XY,
    };

    gc9a01_handle_t lcd = NULL;
    esp_err_t err = gc9a01_init(&lcd_cfg, &lcd);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "GC9A01 init failed: %s", esp_err_to_name(err));
        return;
    }

#ifdef CONFIG_MOTOMAPS_RUN_SELFTEST
    run_quick_selftest(lcd, fb);
#endif

    err = ble_nav_init();
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "ble_nav_init failed: %s", esp_err_to_name(err));
        return;
    }

    ESP_LOGI(TAG, "Ready! Connect MotoMaps_MobileApp to BLE device 'MotoMaps'.");

    int64_t demo_start_us = esp_timer_get_time();
    uint32_t tick = 0;
    uint32_t live_frames = 0;
    int last_phase = -1;
    ble_nav_mode_t prev_mode = BLE_NAV_MODE_WAIT;

    while (true) {
        ble_nav_mode_t mode = ble_nav_get_mode();
        if (mode != prev_mode) {
            if (mode == BLE_NAV_MODE_DEMO) {
                demo_start_us = esp_timer_get_time();
                last_phase = -1;
            }
            ESP_LOGI(TAG, "Display mode -> %d (connected=%d)",
                     (int)mode, (int)ble_nav_is_connected());
            prev_mode = mode;
        }

        if (mode == BLE_NAV_MODE_LIVE) {
            size_t rle_len = 0;
            uint8_t flags = 0;
            uint8_t fid = 0;
            if (ble_nav_take_frame(rle_copy, BLE_NAV_MAX_FRAME_BYTES, &rle_len, &flags, &fid)) {
                int64_t t0 = esp_timer_get_time();
                if (flags == 0x01) {
                    err = ble_nav_decode_rle16(rle_copy, rle_len, fb);
                    if (err == ESP_OK) {
                        err = gc9a01_flush_framebuffer(lcd, fb);
                    }
                    int64_t dt_ms = (esp_timer_get_time() - t0) / 1000;
                    live_frames++;
                    if ((live_frames % 5U) == 1U || err != ESP_OK) {
                        ESP_LOGI(TAG, "BLE frame #%u (id=%u): %u B RLE -> %lld ms (%s)",
                                 (unsigned)live_frames, (unsigned)fid,
                                 (unsigned)rle_len, (long long)dt_ms, esp_err_to_name(err));
                    }
                }
            } else {
                vTaskDelay(pdMS_TO_TICKS(15));
            }
            continue;
        }

        if (mode == BLE_NAV_MODE_DEMO) {
            int64_t t0 = esp_timer_get_time();
            render_demo_frame(fb, demo_start_us, tick++, &last_phase);
            (void)gc9a01_flush_framebuffer(lcd, fb);
            int64_t ms = (esp_timer_get_time() - t0) / 1000;
            if (ms < 85) {
                vTaskDelay(pdMS_TO_TICKS((uint32_t)(85 - ms)));
            }
            continue;
        }

        /* BLE_NAV_MODE_WAIT: pulsing radar screen */
        nav_render_waiting_ble(fb, ble_nav_is_connected(), ble_nav_get_mac_suffix(), tick++);
        (void)gc9a01_flush_framebuffer(lcd, fb);
        vTaskDelay(pdMS_TO_TICKS(80));
    }
}
