#include "ble_nav.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "nvs_flash.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

static const char *TAG = "ble_nav";

/*
 * UUIDs (big-endian strings -> little-endian byte arrays for NimBLE):
 *   Service: 7d800001-4a1c-4f2b-9b63-6d6f746f6d61
 *   RX Char: 7d800002-4a1c-4f2b-9b63-6d6f746f6d61
 *   TX Char: 7d800003-4a1c-4f2b-9b63-6d6f746f6d61
 */
static const ble_uuid128_t s_svc_uuid = BLE_UUID128_INIT(
    0x61, 0x6d, 0x6f, 0x74, 0x6f, 0x6d, 0x63, 0x9b,
    0x2b, 0x4f, 0x1c, 0x4a, 0x01, 0x00, 0x80, 0x7d
);
static const ble_uuid128_t s_chr_rx_uuid = BLE_UUID128_INIT(
    0x61, 0x6d, 0x6f, 0x74, 0x6f, 0x6d, 0x63, 0x9b,
    0x2b, 0x4f, 0x1c, 0x4a, 0x02, 0x00, 0x80, 0x7d
);
static const ble_uuid128_t s_chr_tx_uuid = BLE_UUID128_INIT(
    0x61, 0x6d, 0x6f, 0x74, 0x6f, 0x6d, 0x63, 0x9b,
    0x2b, 0x4f, 0x1c, 0x4a, 0x03, 0x00, 0x80, 0x7d
);

/* Shared 16-color palette (native little-endian RGB565 matching MotoMaps Flutter app) */
static inline uint16_t p565(uint8_t r, uint8_t g, uint8_t b)
{
    return (uint16_t)(((uint16_t)(r & 0xF8) << 8) |
                      ((uint16_t)(g & 0xFC) << 3) |
                      ((uint16_t)(b >> 3)));
}

static uint16_t s_palette565[16];

static void init_palette(void)
{
    s_palette565[0]  = p565(8, 10, 14);     /* Void background */
    s_palette565[1]  = p565(18, 22, 30);    /* HUD dark fill */
    s_palette565[2]  = p565(34, 40, 50);    /* Track / dim casing */
    s_palette565[3]  = p565(66, 74, 86);    /* Minor road */
    s_palette565[4]  = p565(104, 114, 128); /* Alt route / muted text */
    s_palette565[5]  = p565(172, 180, 192); /* Major road */
    s_palette565[6]  = p565(225, 232, 240); /* Off-white / border */
    s_palette565[7]  = p565(255, 255, 255); /* Pure white */
    s_palette565[8]  = p565(36, 132, 255);  /* Google Blue (free route) */
    s_palette565[9]  = p565(16, 48, 98);    /* Dark blue casing */
    s_palette565[10] = p565(255, 48, 48);   /* Traffic Red (jam) */
    s_palette565[11] = p565(110, 20, 24);   /* Dark red casing */
    s_palette565[12] = p565(255, 186, 0);   /* Amber (rerouting / slow) */
    s_palette565[13] = p565(34, 197, 94);   /* Green (pin / arrived) */
    s_palette565[14] = p565(0, 0, 0);       /* Pure black outline */
    s_palette565[15] = p565(48, 210, 245);  /* Cyan BLE accent */
}

/* RX opcodes */
#define OP_FRAME_BEGIN 0x01
#define OP_FRAME_DATA  0x02
#define OP_FRAME_END   0x03
#define OP_MODE_CMD    0x04

/* TX status codes */
#define ST_ACK          0x01
#define ST_NACK         0x02
#define ST_READY        0x03
#define ST_MODE_CHANGED 0x04

static uint8_t s_own_addr_type;
static uint16_t s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
static uint16_t s_tx_val_handle = 0;
static char s_mac_suffix[12] = "----";

static volatile ble_nav_mode_t s_mode = BLE_NAV_MODE_WAIT;
static uint8_t s_last_status[4] = {ST_READY, 0, BLE_NAV_MODE_WAIT, 0};

/* Double-buffered compressed frame memory (allocated in PSRAM when available) */
static SemaphoreHandle_t s_frame_mutex = NULL;
static uint8_t *s_rx_buf = NULL;
static uint8_t *s_ready_buf = NULL;

static bool s_rx_active = false;
static uint8_t s_rx_frame_id = 0;
static uint8_t s_rx_flags = 0;
static size_t s_rx_expected_len = 0;
static uint16_t s_rx_expected_crc = 0;

static bool s_has_ready = false;
static uint8_t s_ready_frame_id = 0;
static uint8_t s_ready_flags = 0;
static size_t s_ready_len = 0;

static uint8_t s_pkt_scratch[520];

static void start_advertising(void);

uint16_t ble_nav_crc16(const uint8_t *data, size_t len)
{
    uint16_t crc = 0xFFFFU;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint16_t)data[i] << 8;
        for (int b = 0; b < 8; b++) {
            if (crc & 0x8000U) {
                crc = (uint16_t)((crc << 1) ^ 0x1021U);
            } else {
                crc = (uint16_t)(crc << 1);
            }
        }
    }
    return crc;
}

static void notify_status(uint8_t status, uint8_t frame_id, uint8_t err_code)
{
    s_last_status[0] = status;
    s_last_status[1] = frame_id;
    s_last_status[2] = (uint8_t)s_mode;
    s_last_status[3] = err_code;

    if (s_conn_handle == BLE_HS_CONN_HANDLE_NONE || s_tx_val_handle == 0) {
        return;
    }
    struct os_mbuf *om = ble_hs_mbuf_from_flat(s_last_status, sizeof(s_last_status));
    if (om != NULL) {
        (void)ble_gatts_notify_custom(s_conn_handle, s_tx_val_handle, om);
    }
}

static uint16_t read_u16_le(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t read_u32_le(const uint8_t *p)
{
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static void handle_rx_packet(const uint8_t *pkt, uint16_t len)
{
    if (len < 1 || s_rx_buf == NULL || s_ready_buf == NULL) {
        return;
    }

    uint8_t op = pkt[0];
    if (op == OP_FRAME_BEGIN) {
        if (len < 9) {
            notify_status(ST_NACK, (len >= 2) ? pkt[1] : 0, 1);
            return;
        }
        uint8_t fid = pkt[1];
        uint8_t flags = pkt[2];
        uint32_t total_len = read_u32_le(&pkt[3]);
        uint16_t crc = read_u16_le(&pkt[7]);

        if (total_len == 0 || total_len > BLE_NAV_MAX_FRAME_BYTES) {
            ESP_LOGW(TAG, "Reject FRAME_BEGIN id=%u bad len=%lu", fid, (unsigned long)total_len);
            notify_status(ST_NACK, fid, 2);
            s_rx_active = false;
            return;
        }

        s_rx_active = true;
        s_rx_frame_id = fid;
        s_rx_flags = flags;
        s_rx_expected_len = (size_t)total_len;
        s_rx_expected_crc = crc;
        memset(s_rx_buf, 0, s_rx_expected_len);
        return;
    }

    if (op == OP_FRAME_DATA) {
        if (!s_rx_active || len < 4) {
            return;
        }
        if (pkt[1] != s_rx_frame_id) {
            return;
        }
        uint16_t offset = read_u16_le(&pkt[2]);
        size_t payload_len = (size_t)(len - 4);
        if ((size_t)offset + payload_len > s_rx_expected_len) {
            ESP_LOGW(TAG, "FRAME_DATA overflow id=%u off=%u plen=%u exp=%u",
                     s_rx_frame_id, offset, (unsigned)payload_len, (unsigned)s_rx_expected_len);
            s_rx_active = false;
            notify_status(ST_NACK, pkt[1], 3);
            return;
        }
        memcpy(&s_rx_buf[offset], &pkt[4], payload_len);
        return;
    }

    if (op == OP_FRAME_END) {
        if (!s_rx_active || len < 2 || pkt[1] != s_rx_frame_id) {
            notify_status(ST_NACK, (len >= 2) ? pkt[1] : 0, 4);
            return;
        }
        s_rx_active = false;

        uint16_t calc_crc = ble_nav_crc16(s_rx_buf, s_rx_expected_len);
        if (calc_crc != s_rx_expected_crc) {
            ESP_LOGW(TAG, "CRC mismatch id=%u len=%u got=0x%04X exp=0x%04X",
                     s_rx_frame_id, (unsigned)s_rx_expected_len, calc_crc, s_rx_expected_crc);
            notify_status(ST_NACK, s_rx_frame_id, 5);
            return;
        }

        if (xSemaphoreTake(s_frame_mutex, pdMS_TO_TICKS(50)) == pdTRUE) {
            memcpy(s_ready_buf, s_rx_buf, s_rx_expected_len);
            s_ready_len = s_rx_expected_len;
            s_ready_flags = s_rx_flags;
            s_ready_frame_id = s_rx_frame_id;
            s_has_ready = true;
            xSemaphoreGive(s_frame_mutex);
        }

        s_mode = BLE_NAV_MODE_LIVE;
        notify_status(ST_ACK, s_rx_frame_id, 0);
        return;
    }

    if (op == OP_MODE_CMD && len >= 2) {
        uint8_t next_mode = pkt[1];
        if (next_mode <= (uint8_t)BLE_NAV_MODE_DEMO) {
            s_mode = (ble_nav_mode_t)next_mode;
            s_rx_active = false;
            ESP_LOGI(TAG, "Mode changed via BLE -> %u", (unsigned)next_mode);
            notify_status(ST_MODE_CHANGED, 0, 0);
        }
    }
}

static int gatt_access_rx(uint16_t conn_handle, uint16_t attr_handle,
                          struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)conn_handle;
    (void)attr_handle;
    (void)arg;

    if (ctxt->op != BLE_GATT_ACCESS_OP_WRITE_CHR) {
        return BLE_ATT_ERR_UNLIKELY;
    }

    uint16_t om_len = OS_MBUF_PKTLEN(ctxt->om);
    if (om_len > sizeof(s_pkt_scratch)) {
        return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }

    uint16_t copied = 0;
    int rc = ble_hs_mbuf_to_flat(ctxt->om, s_pkt_scratch, om_len, &copied);
    if (rc != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }

    handle_rx_packet(s_pkt_scratch, copied);
    return 0;
}

static int gatt_access_tx(uint16_t conn_handle, uint16_t attr_handle,
                          struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    (void)conn_handle;
    (void)attr_handle;
    (void)arg;

    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        int rc = os_mbuf_append(ctxt->om, s_last_status, sizeof(s_last_status));
        return (rc == 0) ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
    }
    return BLE_ATT_ERR_UNLIKELY;
}

static const struct ble_gatt_svc_def s_gatt_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &s_svc_uuid.u,
        .characteristics = (struct ble_gatt_chr_def[]) {
            {
                .uuid = &s_chr_rx_uuid.u,
                .access_cb = gatt_access_rx,
                .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP,
            },
            {
                .uuid = &s_chr_tx_uuid.u,
                .access_cb = gatt_access_tx,
                .val_handle = &s_tx_val_handle,
                .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
            },
            {0},
        },
    },
    {0},
};

static int gap_event_cb(struct ble_gap_event *event, void *arg)
{
    (void)arg;
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status == 0) {
            s_conn_handle = event->connect.conn_handle;
            s_rx_active = false;
            ESP_LOGI(TAG, "Phone connected (handle=%u)", (unsigned)s_conn_handle);
            /* Request snappy connection interval (15..30 ms) for low-latency map frames */
            struct ble_gap_upd_params params = {
                .itvl_min = 12, /* 15 ms */
                .itvl_max = 24, /* 30 ms */
                .latency = 0,
                .supervision_timeout = 400,
                .min_ce_len = 0,
                .max_ce_len = 0,
            };
            (void)ble_gap_update_params(s_conn_handle, &params);
            notify_status(ST_READY, 0, 0);
        } else {
            ESP_LOGW(TAG, "BLE connect failed; status=%d", event->connect.status);
            start_advertising();
        }
        break;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "Phone disconnected (reason=%d)", event->disconnect.reason);
        s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
        s_rx_active = false;
        if (s_mode == BLE_NAV_MODE_LIVE) {
            s_mode = BLE_NAV_MODE_WAIT;
        }
        start_advertising();
        break;

    case BLE_GAP_EVENT_MTU:
        ESP_LOGI(TAG, "MTU updated: %u bytes", (unsigned)event->mtu.value);
        break;

    case BLE_GAP_EVENT_ADV_COMPLETE:
        start_advertising();
        break;

    default:
        break;
    }
    return 0;
}

static void start_advertising(void)
{
    struct ble_hs_adv_fields fields;
    memset(&fields, 0, sizeof(fields));
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.uuids128 = (ble_uuid128_t *)&s_svc_uuid;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;

    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv_set_fields failed: rc=%d", rc);
        return;
    }

    struct ble_hs_adv_fields rsp_fields;
    memset(&rsp_fields, 0, sizeof(rsp_fields));
    const char *name = ble_svc_gap_device_name();
    rsp_fields.name = (const uint8_t *)name;
    rsp_fields.name_len = (uint8_t)strlen(name);
    rsp_fields.name_is_complete = 1;

    rc = ble_gap_adv_rsp_set_fields(&rsp_fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv_rsp_set_fields failed: rc=%d", rc);
        return;
    }

    struct ble_gap_adv_params adv_params;
    memset(&adv_params, 0, sizeof(adv_params));
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;

    rc = ble_gap_adv_start(s_own_addr_type, NULL, BLE_HS_FOREVER,
                           &adv_params, gap_event_cb, NULL);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_gap_adv_start failed: rc=%d", rc);
        return;
    }
    ESP_LOGI(TAG, "Advertising as '%s' (%s)", name, s_mac_suffix);
}

static void on_sync(void)
{
    int rc = ble_hs_util_ensure_addr(0);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_hs_util_ensure_addr failed: rc=%d", rc);
        return;
    }
    rc = ble_hs_id_infer_auto(0, &s_own_addr_type);
    if (rc != 0) {
        ESP_LOGE(TAG, "ble_hs_id_infer_auto failed: rc=%d", rc);
        return;
    }

    uint8_t addr[6] = {0};
    ble_hs_id_copy_addr(s_own_addr_type, addr, NULL);
    snprintf(s_mac_suffix, sizeof(s_mac_suffix), "%02X:%02X", addr[1], addr[0]);
    ESP_LOGI(TAG, "BLE address: %02X:%02X:%02X:%02X:%02X:%02X",
             addr[5], addr[4], addr[3], addr[2], addr[1], addr[0]);

    start_advertising();
}

static void ble_host_task(void *param)
{
    (void)param;
    nimble_port_run();
    nimble_port_freertos_deinit();
}

esp_err_t ble_nav_init(void)
{
    init_palette();

    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "nvs_flash_init failed: %s", esp_err_to_name(err));
        return err;
    }

    s_frame_mutex = xSemaphoreCreateMutex();
    if (s_frame_mutex == NULL) {
        return ESP_ERR_NO_MEM;
    }

    s_rx_buf = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (s_rx_buf == NULL) {
        s_rx_buf = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    }
    s_ready_buf = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (s_ready_buf == NULL) {
        s_ready_buf = heap_caps_malloc(BLE_NAV_MAX_FRAME_BYTES, MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT);
    }
    if (s_rx_buf == NULL || s_ready_buf == NULL) {
        ESP_LOGE(TAG, "Failed to allocate BLE frame buffers");
        return ESP_ERR_NO_MEM;
    }

    int rc = nimble_port_init();
    if (rc != ESP_OK) {
        ESP_LOGE(TAG, "nimble_port_init failed: rc=%d", rc);
        return ESP_FAIL;
    }

    ble_svc_gap_init();
    ble_svc_gatt_init();

    rc = ble_svc_gap_device_name_set("MotoMaps");
    if (rc != 0) {
        ESP_LOGE(TAG, "device_name_set failed: rc=%d", rc);
        return ESP_FAIL;
    }

    rc = ble_gatts_count_cfg(s_gatt_svcs);
    if (rc != 0) {
        return ESP_FAIL;
    }
    rc = ble_gatts_add_svcs(s_gatt_svcs);
    if (rc != 0) {
        return ESP_FAIL;
    }

    ble_hs_cfg.sync_cb = on_sync;
    nimble_port_freertos_init(ble_host_task);

    ESP_LOGI(TAG, "NimBLE GATT server initialized (MotoMaps BLE v1)");
    return ESP_OK;
}

bool ble_nav_is_connected(void)
{
    return (s_conn_handle != BLE_HS_CONN_HANDLE_NONE);
}

ble_nav_mode_t ble_nav_get_mode(void)
{
    return s_mode;
}

const char *ble_nav_get_mac_suffix(void)
{
    return s_mac_suffix;
}

bool ble_nav_take_frame(uint8_t *out_buf, size_t out_cap, size_t *out_len,
                        uint8_t *out_flags, uint8_t *out_frame_id)
{
    if (out_buf == NULL || s_frame_mutex == NULL || !s_has_ready) {
        return false;
    }

    bool got = false;
    if (xSemaphoreTake(s_frame_mutex, pdMS_TO_TICKS(10)) == pdTRUE) {
        if (s_has_ready && s_ready_len <= out_cap) {
            memcpy(out_buf, s_ready_buf, s_ready_len);
            if (out_len != NULL) *out_len = s_ready_len;
            if (out_flags != NULL) *out_flags = s_ready_flags;
            if (out_frame_id != NULL) *out_frame_id = s_ready_frame_id;
            s_has_ready = false;
            got = true;
        }
        xSemaphoreGive(s_frame_mutex);
    }
    return got;
}

esp_err_t ble_nav_decode_rle16(const uint8_t *rle, size_t rle_len, uint16_t *fb_rgb565)
{
    if (rle == NULL || fb_rgb565 == NULL) {
        return ESP_ERR_INVALID_ARG;
    }

    const size_t total_px = 240U * 240U;
    size_t px = 0;
    size_t i = 0;

    while (i < rle_len && px < total_px) {
        uint8_t b = rle[i++];
        uint8_t cnt = (uint8_t)(b >> 4);
        uint8_t col = (uint8_t)(b & 0x0FU);
        size_t run = cnt;

        if (cnt == 0) {
            if (i >= rle_len) {
                return ESP_ERR_INVALID_SIZE;
            }
            run = 16U + (size_t)rle[i++];
        }

        uint16_t rgb = s_palette565[col];
        if (px + run > total_px) {
            run = total_px - px;
        }
        for (size_t k = 0; k < run; k++) {
            fb_rgb565[px++] = rgb;
        }
    }

    if (px < total_px) {
        uint16_t bg = s_palette565[0];
        while (px < total_px) {
            fb_rgb565[px++] = bg;
        }
    }
    return ESP_OK;
}
