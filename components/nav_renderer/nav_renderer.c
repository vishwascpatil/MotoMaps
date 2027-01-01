#include "nav_renderer.h"

#include <math.h>
#include <stdio.h>
#include <string.h>
#include "font5x7.h"
#include "gc9a01.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define FB_CX  120
#define FB_CY  120
#define MAP_CX 120.0f
#define MAP_CY 144.0f
#define CIRCLE_R2 (119 * 119)

/* Google-Maps-inspired high-contrast dark palette */
#define COL_BG            gc9a01_rgb565(8, 10, 14)
#define COL_BLACK         gc9a01_rgb565(0, 0, 0)
#define COL_WHITE         gc9a01_rgb565(255, 255, 255)
#define COL_OFF_WHITE     gc9a01_rgb565(225, 232, 240)
#define COL_ROAD_MINOR    gc9a01_rgb565(58, 64, 74)
#define COL_ROAD_MAJOR_BG gc9a01_rgb565(45, 50, 60)
#define COL_ROAD_MAJOR    gc9a01_rgb565(168, 176, 188)
#define COL_ROUTE_CASING  gc9a01_rgb565(14, 24, 42)
#define COL_ROUTE_FREE    gc9a01_rgb565(36, 132, 255)  /* Vivid Google Blue */
#define COL_ROUTE_TRAFFIC gc9a01_rgb565(255, 48, 48)   /* Vivid Traffic Red */
#define COL_ROUTE_ALT     gc9a01_rgb565(96, 104, 118)
#define COL_HUD_BG        gc9a01_rgb565(18, 22, 30)
#define COL_HUD_BORDER    gc9a01_rgb565(62, 72, 90)
#define COL_MUTED         gc9a01_rgb565(152, 162, 178)
#define COL_GREEN         gc9a01_rgb565(34, 197, 94)
#define COL_AMBER         gc9a01_rgb565(255, 186, 0)
#define COL_RED           gc9a01_rgb565(255, 40, 40)
#define COL_BLUE          gc9a01_rgb565(30, 120, 255)
#define COL_RING_TRACK    gc9a01_rgb565(34, 40, 50)

static inline void put_px(uint16_t *fb, int x, int y, uint16_t color)
{
    if ((unsigned)x >= NAV_FB_WIDTH || (unsigned)y >= NAV_FB_HEIGHT) {
        return;
    }
    fb[y * NAV_FB_WIDTH + x] = color;
}

static inline void put_px_circle(uint16_t *fb, int x, int y, uint16_t color)
{
    if ((unsigned)x >= NAV_FB_WIDTH || (unsigned)y >= NAV_FB_HEIGHT) {
        return;
    }
    int dx = x - FB_CX;
    int dy = y - FB_CY;
    if (dx * dx + dy * dy <= CIRCLE_R2) {
        fb[y * NAV_FB_WIDTH + x] = color;
    }
}

static void fill_screen(uint16_t *fb, uint16_t color)
{
    for (int i = 0; i < NAV_FB_WIDTH * NAV_FB_HEIGHT; i++) {
        fb[i] = color;
    }
}

static void fill_rect(uint16_t *fb, int x, int y, int w, int h, uint16_t color)
{
    int x0 = (x < 0) ? 0 : x;
    int y0 = (y < 0) ? 0 : y;
    int x1 = (x + w > NAV_FB_WIDTH) ? NAV_FB_WIDTH : (x + w);
    int y1 = (y + h > NAV_FB_HEIGHT) ? NAV_FB_HEIGHT : (y + h);
    for (int py = y0; py < y1; py++) {
        uint16_t *row = &fb[py * NAV_FB_WIDTH];
        for (int px = x0; px < x1; px++) {
            row[px] = color;
        }
    }
}

static void fill_circle(uint16_t *fb, int cx, int cy, int r, uint16_t color)
{
    int r2 = r * r;
    int y0 = (cy - r < 0) ? 0 : cy - r;
    int y1 = (cy + r >= NAV_FB_HEIGHT) ? NAV_FB_HEIGHT - 1 : cy + r;
    int x0 = (cx - r < 0) ? 0 : cx - r;
    int x1 = (cx + r >= NAV_FB_WIDTH) ? NAV_FB_WIDTH - 1 : cx + r;
    for (int y = y0; y <= y1; y++) {
        int dy = y - cy;
        for (int x = x0; x <= x1; x++) {
            int dx = x - cx;
            if (dx * dx + dy * dy <= r2) {
                fb[y * NAV_FB_WIDTH + x] = color;
            }
        }
    }
}

static void draw_ring(uint16_t *fb, int cx, int cy, int r_inner, int r_outer, uint16_t color)
{
    int ri2 = r_inner * r_inner;
    int ro2 = r_outer * r_outer;
    int y0 = (cy - r_outer < 0) ? 0 : cy - r_outer;
    int y1 = (cy + r_outer >= NAV_FB_HEIGHT) ? NAV_FB_HEIGHT - 1 : cy + r_outer;
    int x0 = (cx - r_outer < 0) ? 0 : cx - r_outer;
    int x1 = (cx + r_outer >= NAV_FB_WIDTH) ? NAV_FB_WIDTH - 1 : cx + r_outer;
    for (int y = y0; y <= y1; y++) {
        int dy = y - cy;
        for (int x = x0; x <= x1; x++) {
            int dx = x - cx;
            int d2 = dx * dx + dy * dy;
            if (d2 >= ri2 && d2 <= ro2) {
                fb[y * NAV_FB_WIDTH + x] = color;
            }
        }
    }
}

static void draw_round_rect_filled(uint16_t *fb, int x, int y, int w, int h, int r, uint16_t color)
{
    if (r * 2 > w) r = w / 2;
    if (r * 2 > h) r = h / 2;
    fill_rect(fb, x + r, y, w - 2 * r, h, color);
    fill_rect(fb, x, y + r, r, h - 2 * r, color);
    fill_rect(fb, x + w - r, y + r, r, h - 2 * r, color);
    fill_circle(fb, x + r, y + r, r, color);
    fill_circle(fb, x + w - r - 1, y + r, r, color);
    fill_circle(fb, x + r, y + h - r - 1, r, color);
    fill_circle(fb, x + w - r - 1, y + h - r - 1, r, color);
}

static void draw_round_rect_outline(uint16_t *fb, int x, int y, int w, int h, int r, uint16_t color)
{
    /* Clean 1px rounded border */
    draw_round_rect_filled(fb, x, y, w, h, r, color);
    draw_round_rect_filled(fb, x + 1, y + 1, w - 2, h - 2, (r > 1) ? r - 1 : 0, COL_HUD_BG);
}

/* Rounded-cap capsule line segment clipped to circle screen */
static void draw_capsule_line(uint16_t *fb, float x0, float y0, float x1, float y1,
                              float radius, uint16_t color, bool dashed)
{
    float min_x = (x0 < x1 ? x0 : x1) - radius - 1.0f;
    float max_x = (x0 > x1 ? x0 : x1) + radius + 1.0f;
    float min_y = (y0 < y1 ? y0 : y1) - radius - 1.0f;
    float max_y = (y0 > y1 ? y0 : y1) + radius + 1.0f;

    if (max_x < 0.0f || min_x >= NAV_FB_WIDTH || max_y < 0.0f || min_y >= NAV_FB_HEIGHT) {
        return;
    }

    int ix0 = (min_x < 0.0f) ? 0 : (int)floorf(min_x);
    int ix1 = (max_x >= NAV_FB_WIDTH) ? NAV_FB_WIDTH - 1 : (int)ceilf(max_x);
    int iy0 = (min_y < 0.0f) ? 0 : (int)floorf(min_y);
    int iy1 = (max_y >= NAV_FB_HEIGHT) ? NAV_FB_HEIGHT - 1 : (int)ceilf(max_y);

    float vx = x1 - x0;
    float vy = y1 - y0;
    float len2 = vx * vx + vy * vy;
    float inv_len2 = (len2 > 0.0001f) ? (1.0f / len2) : 0.0f;
    float seg_len = sqrtf(len2);
    float r2 = radius * radius;

    for (int py = iy0; py <= iy1; py++) {
        int dy_c = py - FB_CY;
        int dy_c2 = dy_c * dy_c;
        if (dy_c2 > CIRCLE_R2) {
            continue;
        }
        float fy = (float)py;
        uint16_t *row = &fb[py * NAV_FB_WIDTH];
        for (int px = ix0; px <= ix1; px++) {
            int dx_c = px - FB_CX;
            if (dx_c * dx_c + dy_c2 > CIRCLE_R2) {
                continue;
            }
            float fx = (float)px;
            float t = (len2 > 0.0001f) ? ((fx - x0) * vx + (fy - y0) * vy) * inv_len2 : 0.0f;
            if (t < 0.0f) t = 0.0f;
            if (t > 1.0f) t = 1.0f;

            if (dashed && seg_len > 1.0f) {
                int dash_idx = (int)((t * seg_len) / 8.0f);
                if (dash_idx & 1) {
                    continue;
                }
            }

            float cx = x0 + t * vx;
            float cy = y0 + t * vy;
            float ddx = fx - cx;
            float ddy = fy - cy;
            if (ddx * ddx + ddy * ddy <= r2) {
                row[px] = color;
            }
        }
    }
}

static void fill_triangle(uint16_t *fb, int x0, int y0, int x1, int y1, int x2, int y2, uint16_t color)
{
    int min_x = x0; if (x1 < min_x) min_x = x1; if (x2 < min_x) min_x = x2;
    int max_x = x0; if (x1 > max_x) max_x = x1; if (x2 > max_x) max_x = x2;
    int min_y = y0; if (y1 < min_y) min_y = y1; if (y2 < min_y) min_y = y2;
    int max_y = y0; if (y1 > max_y) max_y = y1; if (y2 > max_y) max_y = y2;

    if (min_x < 0) min_x = 0;
    if (min_y < 0) min_y = 0;
    if (max_x >= NAV_FB_WIDTH) max_x = NAV_FB_WIDTH - 1;
    if (max_y >= NAV_FB_HEIGHT) max_y = NAV_FB_HEIGHT - 1;

    int area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
    if (area == 0) {
        return;
    }

    for (int y = min_y; y <= max_y; y++) {
        for (int x = min_x; x <= max_x; x++) {
            int w0 = (x1 - x0) * (y - y0) - (y1 - y0) * (x - x0);
            int w1 = (x2 - x1) * (y - y1) - (y2 - y1) * (x - x1);
            int w2 = (x0 - x2) * (y - y2) - (y0 - y2) * (x - x2);
            if ((area > 0 && w0 >= 0 && w1 >= 0 && w2 >= 0) ||
                (area < 0 && w0 <= 0 && w1 <= 0 && w2 <= 0)) {
                put_px_circle(fb, x, y, color);
            }
        }
    }
}

static void draw_char(uint16_t *fb, int x, int y, char c, int scale, uint16_t color)
{
    if (c < 0x20 || c > 0x7E) {
        c = '?';
    }
    const uint8_t *glyph = s_font5x7[(int)c - 0x20];
    for (int col = 0; col < 5; col++) {
        uint8_t bits = glyph[col];
        for (int row = 0; row < 7; row++) {
            if (bits & (1U << row)) {
                fill_rect(fb, x + col * scale, y + row * scale, scale, scale, color);
            }
        }
    }
}

static int text_width(const char *s, int scale)
{
    if (s == NULL || s[0] == '\0') {
        return 0;
    }
    size_t n = strlen(s);
    return (int)(n * 6 * scale - scale);
}

static void draw_text(uint16_t *fb, int x, int y, const char *s, int scale, uint16_t color)
{
    if (s == NULL) {
        return;
    }
    int cx = x;
    for (size_t i = 0; s[i] != '\0'; i++) {
        draw_char(fb, cx, y, s[i], scale, color);
        cx += 6 * scale;
    }
}

static void draw_text_centered(uint16_t *fb, int cx, int y, const char *s, int scale, uint16_t color)
{
    int w = text_width(s, scale);
    draw_text(fb, cx - w / 2, y, s, scale, color);
}

static void draw_progress_arc(uint16_t *fb, float progress, uint16_t active_color)
{
    if (progress < 0.0f) progress = 0.0f;
    if (progress > 1.0f) progress = 1.0f;

    /* Subtle dark full ring around the 240px bezel */
    draw_ring(fb, FB_CX, FB_CY, 115, 118, COL_RING_TRACK);

    /* Clockwise arc from 12 o'clock */
    int steps = (int)(progress * 260.0f);
    for (int i = 0; i <= steps; i++) {
        float ang = (-90.0f + (float)i * (360.0f / 260.0f)) * (float)(M_PI / 180.0);
        float px = (float)FB_CX + cosf(ang) * 116.5f;
        float py = (float)FB_CY + sinf(ang) * 116.5f;
        fill_circle(fb, (int)lroundf(px), (int)lroundf(py), 2, active_color);
    }
}

static void draw_spinner_arc(uint16_t *fb, int cx, int cy, int r, uint32_t tick, uint16_t color)
{
    float start_deg = (float)((tick * 24U) % 360U);
    for (int i = 0; i < 20; i++) {
        float ang = (start_deg + (float)i * 8.0f) * (float)(M_PI / 180.0);
        int px = (int)lroundf((float)cx + cosf(ang) * (float)r);
        int py = (int)lroundf((float)cy + sinf(ang) * (float)r);
        fill_circle(fb, px, py, 2, color);
    }
}

static void world_to_screen(const nav_state_t *st, float wx, float wy,
                            float sin_h, float cos_h, float *sx, float *sy)
{
    float dx = wx - st->rider_x;
    float dy = wy - st->rider_y;
    /* Right vector = (cos_h, -sin_h); Forward vector = (sin_h, cos_h) */
    float right = dx * cos_h - dy * sin_h;
    float fwd   = dx * sin_h + dy * cos_h;
    *sx = MAP_CX + right * st->px_per_meter;
    *sy = MAP_CY - fwd * st->px_per_meter;
}

static void draw_turn_icon(uint16_t *fb, int cx, int cy, nav_turn_t turn, uint16_t color)
{
    switch (turn) {
    case NAV_TURN_STRAIGHT:
        draw_capsule_line(fb, cx, cy + 12, cx, cy - 8, 2.5f, color, false);
        fill_triangle(fb, cx, cy - 14, cx - 7, cy - 4, cx + 7, cy - 4, color);
        break;

    case NAV_TURN_LEFT:
        draw_capsule_line(fb, cx + 4, cy + 12, cx + 4, cy - 4, 2.5f, color, false);
        draw_capsule_line(fb, cx + 4, cy - 4, cx - 6, cy - 4, 2.5f, color, false);
        fill_triangle(fb, cx - 13, cy - 4, cx - 3, cy - 11, cx - 3, cy + 3, color);
        break;

    case NAV_TURN_RIGHT:
        draw_capsule_line(fb, cx - 4, cy + 12, cx - 4, cy - 4, 2.5f, color, false);
        draw_capsule_line(fb, cx - 4, cy - 4, cx + 6, cy - 4, 2.5f, color, false);
        fill_triangle(fb, cx + 13, cy - 4, cx + 3, cy - 11, cx + 3, cy + 3, color);
        break;

    case NAV_TURN_SLIGHT_LEFT:
        draw_capsule_line(fb, cx + 3, cy + 12, cx + 3, cy + 1, 2.5f, color, false);
        draw_capsule_line(fb, cx + 3, cy + 1, cx - 5, cy - 7, 2.5f, color, false);
        fill_triangle(fb, cx - 10, cy - 12, cx - 9, cy - 1, cx + 1, cy - 9, color);
        break;

    case NAV_TURN_SLIGHT_RIGHT:
        draw_capsule_line(fb, cx - 3, cy + 12, cx - 3, cy + 1, 2.5f, color, false);
        draw_capsule_line(fb, cx - 3, cy + 1, cx + 5, cy - 7, 2.5f, color, false);
        fill_triangle(fb, cx + 10, cy - 12, cx + 9, cy - 1, cx - 1, cy - 9, color);
        break;

    case NAV_TURN_UTURN:
        draw_capsule_line(fb, cx + 5, cy + 12, cx + 5, cy - 4, 2.2f, color, false);
        draw_capsule_line(fb, cx + 5, cy - 4, cx - 5, cy - 4, 2.2f, color, false);
        draw_capsule_line(fb, cx - 5, cy - 4, cx - 5, cy + 5, 2.2f, color, false);
        fill_triangle(fb, cx - 5, cy + 12, cx - 11, cy + 2, cx + 1, cy + 2, color);
        break;

    case NAV_TURN_ARRIVE:
        fill_circle(fb, cx, cy - 2, 9, COL_GREEN);
        fill_circle(fb, cx, cy - 2, 4, COL_WHITE);
        fill_triangle(fb, cx, cy + 13, cx - 6, cy + 3, cx + 6, cy + 3, COL_GREEN);
        break;
    }
}

static void draw_rider_puck(uint16_t *fb)
{
    int cx = (int)MAP_CX;
    int cy = (int)MAP_CY;

    /* Subtle dark halo so puck pops cleanly over blue or red lines */
    fill_circle(fb, cx, cy, 13, COL_BLACK);
    draw_ring(fb, cx, cy, 11, 13, COL_WHITE);
    fill_circle(fb, cx, cy, 11, gc9a01_rgb565(16, 24, 38));

    /* Forward navigation chevron pointing straight up */
    fill_triangle(fb, cx, cy - 8, cx - 7, cy + 6, cx + 7, cy + 6, COL_WHITE);
    fill_triangle(fb, cx, cy + 2, cx - 6, cy + 7, cx + 6, cy + 7, gc9a01_rgb565(16, 24, 38));
    fill_triangle(fb, cx, cy - 6, cx - 3, cy + 1, cx + 3, cy + 1, COL_ROUTE_FREE);
}

static void format_distance(uint32_t meters, char *out, size_t out_len)
{
    if (meters >= 1000U) {
        snprintf(out, out_len, "%.1f km", (double)meters / 1000.0);
    } else {
        uint32_t rounded = ((meters + 5U) / 10U) * 10U;
        if (rounded == 0 && meters > 0) rounded = meters;
        snprintf(out, out_len, "%lu m", (unsigned long)rounded);
    }
}

void nav_render_selftest(uint16_t *fb, uint32_t step, const char *status_line)
{
    if (step == 0) {
        fill_screen(fb, COL_RED);
        draw_ring(fb, FB_CX, FB_CY, 115, 119, COL_WHITE);
        draw_text_centered(fb, FB_CX, 108, "RED CHECK", 2, COL_WHITE);
        return;
    }
    if (step == 1) {
        fill_screen(fb, gc9a01_rgb565(0, 200, 0));
        draw_ring(fb, FB_CX, FB_CY, 115, 119, COL_WHITE);
        draw_text_centered(fb, FB_CX, 108, "GREEN CHECK", 2, COL_BLACK);
        return;
    }
    if (step == 2) {
        fill_screen(fb, COL_BLUE);
        draw_ring(fb, FB_CX, FB_CY, 115, 119, COL_WHITE);
        draw_text_centered(fb, FB_CX, 108, "BLUE CHECK", 2, COL_WHITE);
        return;
    }

    /* Step 3+: Full wiring & orientation verification card */
    fill_screen(fb, COL_BLACK);
    draw_ring(fb, FB_CX, FB_CY, 115, 119, COL_WHITE);

    /* TOP arrow pointing strictly to 12 o'clock */
    fill_triangle(fb, FB_CX, 10, FB_CX - 10, 26, FB_CX + 10, 26, COL_WHITE);
    draw_text_centered(fb, FB_CX, 32, "TOP", 2, COL_WHITE);

    /* RGB order bars */
    draw_round_rect_filled(fb, 36, 62, 168, 22, 6, COL_RED);
    draw_text_centered(fb, FB_CX, 66, "RED", 2, COL_WHITE);

    draw_round_rect_filled(fb, 36, 90, 168, 22, 6, gc9a01_rgb565(0, 200, 0));
    draw_text_centered(fb, FB_CX, 94, "GREEN", 2, COL_BLACK);

    draw_round_rect_filled(fb, 36, 118, 168, 22, 6, COL_BLUE);
    draw_text_centered(fb, FB_CX, 122, "BLUE", 2, COL_WHITE);

    /* Bottom info */
    draw_text_centered(fb, FB_CX, 154, "MOTOMAPS", 2, COL_OFF_WHITE);
    draw_text_centered(fb, FB_CX, 178, (status_line != NULL) ? status_line : "240x240 OK", 1, COL_GREEN);
    draw_text_centered(fb, FB_CX, 194, "SCL12 SDA11 CS10", 1, COL_MUTED);
    draw_text_centered(fb, FB_CX, 206, "DC14 RST9 3V3", 1, COL_MUTED);
}

void nav_render_waiting_ble(uint16_t *fb, bool connected, const char *mac_suffix, uint32_t anim_tick)
{
    fill_screen(fb, COL_BG);

    uint16_t accent = connected ? COL_GREEN : gc9a01_rgb565(48, 210, 245);
    int pulse_r = 28 + (int)((anim_tick * 3U) % 58U);
    if (pulse_r <= 112) {
        draw_ring(fb, FB_CX, FB_CY, pulse_r - 1, pulse_r,
                  connected ? gc9a01_rgb565(18, 96, 52) : gc9a01_rgb565(18, 66, 98));
    }

    draw_ring(fb, FB_CX, FB_CY, 114, 118, COL_RING_TRACK);
    draw_ring(fb, FB_CX, FB_CY, 115, 117, accent);

    /* Center emblem */
    fill_circle(fb, FB_CX, 74, 20, COL_HUD_BG);
    draw_ring(fb, FB_CX, 74, 18, 20, accent);
    fill_triangle(fb, FB_CX, 62, FB_CX - 9, 80, FB_CX + 9, 80, accent);
    fill_triangle(fb, FB_CX, 74, FB_CX - 7, 81, FB_CX + 7, 81, COL_HUD_BG);

    draw_text_centered(fb, FB_CX, 108, "MOTOMAPS", 2, COL_WHITE);
    draw_round_rect_outline(fb, 46, 134, 148, 28, 12, accent);
    draw_text_centered(fb, FB_CX, 144,
                       connected ? "PHONE CONNECTED" : "BLE: MotoMaps",
                       1, connected ? COL_GREEN : accent);

    draw_text_centered(fb, FB_CX, 174,
                       connected ? "ENTER DESTINATION" : "OPEN FLUTTER APP",
                       1, COL_OFF_WHITE);

    if (mac_suffix != NULL) {
        char id_buf[24];
        snprintf(id_buf, sizeof(id_buf), "ID %s", mac_suffix);
        draw_text_centered(fb, FB_CX, 192, id_buf, 1, COL_MUTED);
    }
}

void nav_render_map_frame(uint16_t *fb, const nav_state_t *state)
{
    fill_screen(fb, COL_BG);

    float rad = state->heading_deg * (float)(M_PI / 180.0);
    float sin_h = sinf(rad);
    float cos_h = cosf(rad);

    /* Layer 1: Subtle black-and-white style background street network */
    if (state->roads != NULL) {
        /* Pass 1a: minor streets */
        for (uint16_t i = 0; i < state->road_count; i++) {
            const nav_road_seg_t *r = &state->roads[i];
            if (r->major) continue;
            float x0, y0, x1, y1;
            world_to_screen(state, r->x1, r->y1, sin_h, cos_h, &x0, &y0);
            world_to_screen(state, r->x2, r->y2, sin_h, cos_h, &x1, &y1);
            draw_capsule_line(fb, x0, y0, x1, y1, (float)r->width_px * 0.5f, COL_ROAD_MINOR, false);
        }
        /* Pass 1b: major road dark casing + white-grey core */
        for (uint16_t i = 0; i < state->road_count; i++) {
            const nav_road_seg_t *r = &state->roads[i];
            if (!r->major) continue;
            float x0, y0, x1, y1;
            world_to_screen(state, r->x1, r->y1, sin_h, cos_h, &x0, &y0);
            world_to_screen(state, r->x2, r->y2, sin_h, cos_h, &x1, &y1);
            draw_capsule_line(fb, x0, y0, x1, y1, (float)r->width_px * 0.5f + 1.5f, COL_ROAD_MAJOR_BG, false);
            draw_capsule_line(fb, x0, y0, x1, y1, (float)r->width_px * 0.5f, COL_ROAD_MAJOR, false);
        }
    }

    /* Layer 2: Inactive / alternate route (dashed grey) */
    if (state->route != NULL) {
        for (uint16_t i = 0; i < state->route_count; i++) {
            const nav_route_seg_t *s = &state->route[i];
            if (s->traffic != NAV_TRAFFIC_INACTIVE) continue;
            float x0, y0, x1, y1;
            world_to_screen(state, s->x1, s->y1, sin_h, cos_h, &x0, &y0);
            world_to_screen(state, s->x2, s->y2, sin_h, cos_h, &x1, &y1);
            draw_capsule_line(fb, x0, y0, x1, y1, 3.0f, COL_ROUTE_ALT, true);
        }

        /* Layer 3a: Active route dark casing for sharp contrast */
        for (uint16_t i = 0; i < state->route_count; i++) {
            const nav_route_seg_t *s = &state->route[i];
            if (s->traffic == NAV_TRAFFIC_INACTIVE) continue;
            float x0, y0, x1, y1;
            world_to_screen(state, s->x1, s->y1, sin_h, cos_h, &x0, &y0);
            world_to_screen(state, s->x2, s->y2, sin_h, cos_h, &x1, &y1);
            draw_capsule_line(fb, x0, y0, x1, y1, 6.2f, COL_ROUTE_CASING, false);
        }

        /* Layer 3b: Free (blue) vs Heavy Traffic (red) active line */
        for (uint16_t i = 0; i < state->route_count; i++) {
            const nav_route_seg_t *s = &state->route[i];
            if (s->traffic == NAV_TRAFFIC_INACTIVE) continue;
            float x0, y0, x1, y1;
            world_to_screen(state, s->x1, s->y1, sin_h, cos_h, &x0, &y0);
            world_to_screen(state, s->x2, s->y2, sin_h, cos_h, &x1, &y1);
            uint16_t col = (s->traffic == NAV_TRAFFIC_HEAVY) ? COL_ROUTE_TRAFFIC : COL_ROUTE_FREE;
            draw_capsule_line(fb, x0, y0, x1, y1, 4.4f, col, state->rerouting);
        }
    }

    /* Layer 4: Destination pin if within view */
    float dx, dy;
    world_to_screen(state, state->dest_x, state->dest_y, sin_h, cos_h, &dx, &dy);
    if (dx >= -15.0f && dx <= NAV_FB_WIDTH + 15.0f && dy >= -15.0f && dy <= NAV_FB_HEIGHT + 15.0f) {
        int ix = (int)lroundf(dx);
        int iy = (int)lroundf(dy);
        fill_circle(fb, ix, iy, 9, COL_BLACK);
        fill_circle(fb, ix, iy, 7, COL_GREEN);
        fill_circle(fb, ix, iy, 3, COL_WHITE);
    }

    /* Layer 5: Rider navigation arrow puck */
    draw_rider_puck(fb);

    /* Layer 6: Top HUD Turn Card / Rerouting Banner (sized to stay inside round bezel) */
    if (state->rerouting) {
        draw_round_rect_outline(fb, 47, 28, 146, 46, 14, COL_AMBER);
        draw_spinner_arc(fb, 65, 51, 8, state->anim_tick, COL_AMBER);
        const char *dots = "";
        uint32_t d = (state->anim_tick / 3U) % 4U;
        if (d == 1) dots = ".";
        else if (d == 2) dots = "..";
        else if (d == 3) dots = "...";
        char sub_buf[20];
        snprintf(sub_buf, sizeof(sub_buf), "FINDING PATH%s", dots);
        draw_text(fb, 81, 36, "REROUTE", 2, COL_AMBER);
        draw_text(fb, 81, 56, sub_buf, 1, COL_OFF_WHITE);
    } else if (state->arrived) {
        draw_round_rect_outline(fb, 47, 28, 146, 46, 14, COL_GREEN);
        draw_turn_icon(fb, 66, 51, NAV_TURN_ARRIVE, COL_GREEN);
        draw_text(fb, 83, 36, "ARRIVED", 2, COL_GREEN);
        draw_text(fb, 83, 56, (state->street_name != NULL) ? state->street_name : "MG ROAD", 1, COL_WHITE);
    } else {
        uint16_t accent = state->in_heavy_traffic ? COL_ROUTE_TRAFFIC : COL_ROUTE_FREE;
        draw_round_rect_outline(fb, 47, 28, 146, 46, 14, accent);
        draw_turn_icon(fb, 66, 51, state->next_turn, COL_WHITE);

        char dist_buf[16];
        format_distance(state->next_turn_m, dist_buf, sizeof(dist_buf));
        draw_text(fb, 83, 36, dist_buf, 2, COL_WHITE);

        const char *street = (state->street_name != NULL) ? state->street_name : "ON ROUTE";
        draw_text(fb, 83, 56, street, 1, state->in_heavy_traffic ? COL_ROUTE_TRAFFIC : COL_MUTED);
    }

    /* Layer 7: Bottom compact ETA + remaining + speed pill */
    draw_round_rect_outline(fb, 47, 182, 146, 28, 12, COL_HUD_BORDER);

    uint16_t dot_col = COL_ROUTE_FREE;
    if (state->arrived) dot_col = COL_GREEN;
    else if (state->rerouting) dot_col = COL_AMBER;
    else if (state->in_heavy_traffic) dot_col = COL_ROUTE_TRAFFIC;
    fill_circle(fb, 60, 196, 4, dot_col);

    char rem_buf[16];
    if (state->remaining_m >= 1000U) {
        snprintf(rem_buf, sizeof(rem_buf), "%.1fk", (double)state->remaining_m / 1000.0);
    } else {
        snprintf(rem_buf, sizeof(rem_buf), "%um", (unsigned)state->remaining_m);
    }

    char hud_bottom[32];
    snprintf(hud_bottom, sizeof(hud_bottom), "%s %s %ukm/h",
             (state->eta_text != NULL) ? state->eta_text : "--",
             rem_buf,
             (unsigned)state->speed_kmh);
    draw_text_centered(fb, 126, 193, hud_bottom, 1, COL_WHITE);

    if (state->is_demo) {
        draw_text_centered(fb, FB_CX, 216, "DEMO", 1, COL_MUTED);
    }

    /* Layer 8: Outer circular progress ring */
    uint16_t ring_col = COL_ROUTE_FREE;
    if (state->arrived) ring_col = COL_GREEN;
    else if (state->rerouting) ring_col = COL_AMBER;
    else if (state->in_heavy_traffic) ring_col = COL_ROUTE_TRAFFIC;
    draw_progress_arc(fb, state->progress, ring_col);
}
