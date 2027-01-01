idf_component_register(
    SRCS "main.c"
    INCLUDE_DIRS "."
    REQUIRES gc9a01 nav_renderer ble_nav esp_driver_spi
    PRIV_REQUIRES freertos log esp_timer esp_psram
)
