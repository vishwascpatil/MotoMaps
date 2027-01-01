#pragma once

#include "nav_renderer.h"

/*
 * Hardcoded demo map inspired by East Bangalore:
 *   Start (0, 0): 100ft Rd Indiranagar
 *   Original path: North on 100ft Rd -> West on CMH Rd (heavy RED traffic!) -> South to MG Rd
 *   Reroute path:  Turn right onto Old Madras Link -> West on Ulsoor Rd (clear BLUE) -> MG Rd
 *
 * Units: approximate local meters (x = East, y = North).
 */

static const nav_road_seg_t s_blr_roads[] = {
    /* Major arterial roads (white-grey with dark casing) */
    {   0.0f,  -80.0f,    0.0f,  260.0f, 5, true  }, /* 100ft Road */
    {-260.0f,   70.0f,  160.0f,   70.0f, 5, true  }, /* CMH Road */
    {-260.0f,  185.0f,  180.0f,  185.0f, 5, true  }, /* Old Madras / Ulsoor Link */
    {-190.0f,  -70.0f, -190.0f,  260.0f, 5, true  }, /* Ulsoor / MG Rd connector */
    {-320.0f,   20.0f, -130.0f,   20.0f, 5, true  }, /* MG Road */
    {  90.0f,  -60.0f,   90.0f,  260.0f, 4, true  }, /* 12th Main */

    /* Secondary cross streets (subtle grey grid) */
    { -95.0f,  -60.0f,  -95.0f,  250.0f, 3, false }, /* 80ft / side street */
    {-240.0f,  125.0f,  160.0f,  125.0f, 3, false }, /* Defence Colony cross */
    {-240.0f,   10.0f,  140.0f,   10.0f, 3, false }, /* Inner Ring link */
    { -48.0f,  -40.0f,  -48.0f,  220.0f, 2, false }, /* Cross lane A */
    {  46.0f,  -40.0f,   46.0f,  220.0f, 2, false }, /* Cross lane B */
    {-145.0f,   20.0f, -145.0f,  225.0f, 2, false }, /* Cross lane C */
    {-220.0f,  225.0f,  150.0f,  225.0f, 2, false }, /* North residential lane */
    { -95.0f,   70.0f,    0.0f,  185.0f, 2, false }, /* Diagonal cut-through */
    {-190.0f,  185.0f, -120.0f,  125.0f, 2, false }, /* Ulsoor curve */
    {  90.0f,   70.0f,  150.0f,  125.0f, 2, false }, /* East connector */
};

/* Initial route: free BLUE on 100ft Rd, heavy RED traffic jam on CMH Rd */
static const nav_route_seg_t s_route_initial[] = {
    {   0.0f,  -20.0f,    0.0f,   70.0f, NAV_TRAFFIC_FREE  }, /* 100ft Rd - clear blue */
    {   0.0f,   70.0f, -120.0f,   70.0f, NAV_TRAFFIC_HEAVY }, /* CMH Rd - heavy red traffic! */
    {-120.0f,   70.0f, -190.0f,   70.0f, NAV_TRAFFIC_HEAVY }, /* Trinity stretch - red */
    {-190.0f,   70.0f, -190.0f,   20.0f, NAV_TRAFFIC_FREE  }, /* Final turn - blue */
};

/* During REROUTE: old congested path dims out, new bypass previews in blue */
static const nav_route_seg_t s_route_rerouting[] = {
    {   0.0f,   70.0f, -190.0f,   70.0f, NAV_TRAFFIC_INACTIVE }, /* Old CMH Rd (avoided) */
    {   0.0f,   30.0f,    0.0f,  185.0f, NAV_TRAFFIC_FREE     }, /* Continue north */
    {   0.0f,  185.0f, -190.0f,  185.0f, NAV_TRAFFIC_FREE     }, /* Ulsoor Rd - clear */
    {-190.0f,  185.0f, -190.0f,   20.0f, NAV_TRAFFIC_FREE     }, /* Drop south to MG Rd */
};

/* After reroute locks in: smooth bypass with one short red signal near MG Rd */
static const nav_route_seg_t s_route_alternate[] = {
    {   0.0f,   70.0f, -190.0f,   70.0f, NAV_TRAFFIC_INACTIVE }, /* Avoided red CMH Rd */
    {   0.0f,  -20.0f,    0.0f,  185.0f, NAV_TRAFFIC_FREE     }, /* 100ft Rd -> Old Madras */
    {   0.0f,  185.0f, -190.0f,  185.0f, NAV_TRAFFIC_FREE     }, /* Ulsoor Rd - clear blue */
    {-190.0f,  185.0f, -190.0f,   95.0f, NAV_TRAFFIC_FREE     }, /* Clear stretch */
    {-190.0f,   95.0f, -190.0f,   55.0f, NAV_TRAFFIC_HEAVY    }, /* Short red junction */
    {-190.0f,   55.0f, -190.0f,   20.0f, NAV_TRAFFIC_FREE     }, /* Final blue arrival */
};

typedef struct {
    float x;
    float y;
    float heading_deg;
} demo_waypoint_t;

/* Smooth rider trajectory along the rerouted path */
static const demo_waypoint_t s_demo_path[] = {
    {   0.0f,    0.0f,   0.0f }, /* 0: Start on 100ft Rd (blue route, red jam ahead) */
    {   0.0f,   45.0f,   0.0f }, /* 1: Approaching CMH Rd traffic -> trigger reroute */
    {   0.0f,   75.0f,   0.0f }, /* 2: Passing CMH Rd on new north bypass */
    {   0.0f,  135.0f,   0.0f }, /* 3: Cruising north on 100ft Rd */
    {   0.0f,  175.0f, 330.0f }, /* 4: Beginning left turn onto Ulsoor Rd */
    { -30.0f,  185.0f, 270.0f }, /* 5: Heading west on Ulsoor Rd (clear blue) */
    {-135.0f,  185.0f, 270.0f }, /* 6: Approaching Ulsoor connector */
    {-180.0f,  185.0f, 240.0f }, /* 7: Turning south toward MG Rd */
    {-190.0f,  150.0f, 180.0f }, /* 8: Heading south (short red signal ahead) */
    {-190.0f,   85.0f, 180.0f }, /* 9: Inside short heavy traffic zone (red!) */
    {-190.0f,   45.0f, 180.0f }, /* 10: Clear final stretch to MG Rd */
    {-190.0f,   20.0f, 180.0f }, /* 11: Arrived at MG Road! */
};
