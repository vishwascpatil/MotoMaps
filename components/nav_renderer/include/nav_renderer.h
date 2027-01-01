#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NAV_FB_WIDTH  240
#define NAV_FB_HEIGHT 240

typedef enum {
    NAV_TRAFFIC_FREE = 0,     /*!< Blue line (clear road) */
    NAV_TRAFFIC_HEAVY = 1,    /*!< Red line (heavy traffic) */
    NAV_TRAFFIC_INACTIVE = 2, /*!< Dim grey (old/alternate route) */
} nav_traffic_t;

typedef enum {
    NAV_TURN_STRAIGHT = 0,
    NAV_TURN_SLIGHT_LEFT,
    NAV_TURN_LEFT,
    NAV_TURN_SLIGHT_RIGHT,
    NAV_TURN_RIGHT,
    NAV_TURN_UTURN,
    NAV_TURN_ARRIVE,
} nav_turn_t;

/** Background street segment in local map meters (x=east, y=north). */
typedef struct {
    float x1;
    float y1;
    float x2;
    float y2;
    uint8_t width_px; /*!< 2=side street, 4=main road */
    bool major;       /*!< true=brighter white-grey, false=subtle dark grey */
} nav_road_seg_t;

/** Active route polyline segment with traffic status (ready to stream over BLE later). */
typedef struct {
    float x1;
    float y1;
    float x2;
    float y2;
    nav_traffic_t traffic;
} nav_route_seg_t;

/** Complete navigation frame state passed to the renderer. */
typedef struct {
    /* Rider position & camera in local map meters */
    float rider_x;
    float rider_y;
    float heading_deg;    /*!< 0=North (+Y), 90=East (+X), clockwise */
    float px_per_meter;   /*!< Zoom level */

    /* Destination marker */
    float dest_x;
    float dest_y;

    /* Map & route geometry */
    const nav_road_seg_t *roads;
    uint16_t road_count;
    const nav_route_seg_t *route;
    uint16_t route_count;

    /* Turn-by-turn HUD */
    nav_turn_t next_turn;
    uint32_t next_turn_m;
    const char *street_name;
    const char *eta_text;      /*!< e.g. "12 MIN" */
    uint16_t remaining_m;
    uint16_t speed_kmh;
    float progress;            /*!< 0.0 to 1.0 around outer bezel ring */

    /* Alerts & flags */
    bool rerouting;
    bool in_heavy_traffic;
    bool arrived;
    bool is_demo;
    uint32_t anim_tick;        /*!< Incremented each frame for spinner/pulse */
} nav_state_t;

/**
 * @brief Render the 4-second power-on wiring & color verification card.
 */
void nav_render_selftest(uint16_t *fb, uint32_t step, const char *status_line);

/**
 * @brief Render the pulsing "READY / BLE: MotoMaps" radar waiting screen.
 */
void nav_render_waiting_ble(uint16_t *fb, bool connected, const char *mac_suffix, uint32_t anim_tick);

/**
 * @brief Render one full Google-Maps-style 240x240 navigation frame.
 */
void nav_render_map_frame(uint16_t *fb, const nav_state_t *state);

#ifdef __cplusplus
}
#endif
