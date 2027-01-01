idf_component_register(
    SRCS "ble_nav.c"
    INCLUDE_DIRS "include"
    REQUIRES bt nvs_flash freertos
    PRIV_REQUIRES log esp_psram
)
