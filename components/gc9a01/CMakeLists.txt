idf_component_register(
    SRCS "gc9a01.c"
    INCLUDE_DIRS "include"
    REQUIRES esp_lcd esp_driver_spi esp_driver_gpio
    PRIV_REQUIRES freertos esp_timer log
)
