#ifndef NCG_GUEST_ABI_H
#define NCG_GUEST_ABI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Exact 32-bit ARM EABI (armv7-none-eabihf) guest layout matching NineCockpit SDK 7.1 (API 12..14).
 * Every guest pointer is represented as uint32_t (ncg_gptr_t) so that 64-bit iOS host C structs
 * match 32-bit ARM guest memory layout byte-for-byte.
 */
typedef uint32_t ncg_gptr_t;

#define NCG_W 854
#define NCG_H 480
#define NCG_STRIP 8
#define NCG_STRIPS ((NCG_W + NCG_STRIP - 1) / NCG_STRIP)
#define NCG_SCRATCH (16u * 1024u)
#define NCG_THEME_API 12u

#define NCG_NONE (-9999)
#define NCG_NEVER 1e6f
#define NCG_HIST_N 60
#define NCG_ALERT_MAX 9
#define NCG_HINT_MAX 4
#define NCG_TABBAR_MAX 24
#define NCG_TAB_PUBLIC 255
#define NCG_RIDES 12
#define NCG_MESSAGES 24
#define NCG_TABS_MAX 16
#define NCG_SET_MAX 32
#define NCG_LINE_PENDING (-1)

/* Change bitmask (ncg_model_t.changed) */
enum {
    NCG_M_SPEED    = 1u << 0,
    NCG_M_OVER     = 1u << 1,
    NCG_M_GEAR     = 1u << 2,
    NCG_M_LIGHTS   = 1u << 3,
    NCG_M_RIDE     = 1u << 4,
    NCG_M_POWER    = 1u << 5,
    NCG_M_NITRO    = 1u << 6,
    NCG_M_FULL     = 1u << 7,
    NCG_M_HIST     = 1u << 8,
    NCG_M_BATTERY  = 1u << 9,
    NCG_M_CHARGE   = 1u << 10,
    NCG_M_TRIP     = 1u << 11,
    NCG_M_TIRE     = 1u << 12,
    NCG_M_CLOCK    = 1u << 13,
    NCG_M_ENV      = 1u << 14,
    NCG_M_MEDIA    = 1u << 15,
    NCG_M_LYRIC    = 1u << 16,
    NCG_M_NAV      = 1u << 17,
    NCG_M_CALL     = 1u << 18,
    NCG_M_ALERT    = 1u << 19,
    NCG_M_HINT     = 1u << 20,
    NCG_M_PAGE     = 1u << 21,
    NCG_M_FOCUS    = 1u << 22,
    NCG_M_PERSONAL = 1u << 23,
    NCG_M_CAST     = 1u << 24,
    NCG_M_ALL      = (1u << 25) - 1u
};

/* Lights bitmask */
enum {
    NCG_L_LEFT          = 1u << 0,
    NCG_L_RIGHT         = 1u << 1,
    NCG_L_LOW           = 1u << 2,
    NCG_L_HIGH          = 1u << 3,
    NCG_L_BRAKE         = 1u << 4,
    NCG_L_READY         = 1u << 5,
    NCG_L_PARK          = 1u << 6,
    NCG_L_CHARGING      = 1u << 7,
    NCG_L_BT            = 1u << 8,
    NCG_L_TCS_OFF       = 1u << 9,
    NCG_L_HAZARD        = 1u << 10,
    NCG_L_AUTO          = 1u << 11,
    NCG_L_HEADLOCK      = 1u << 12,
    NCG_L_CRUISE        = 1u << 13,
    NCG_L_POSITION      = 1u << 14,
    NCG_L_STAND         = 1u << 15,
    NCG_L_TIRE          = 1u << 16,
    NCG_L_REVERSE       = 1u << 17,
    NCG_L_HOLD          = 1u << 18,
    NCG_L_AUTOHIGH      = 1u << 19,
    NCG_L_STANDBY       = 1u << 20,
    NCG_L_HDC           = 1u << 21,
    NCG_L_SAFELOCK      = 1u << 22,
    NCG_L_REPAIR        = 1u << 23,
    NCG_L_EBRAKE_OFF    = 1u << 24,
    NCG_L_REGEN_LIMITED = 1u << 25,
    NCG_L_POWER_LIMITED = 1u << 26
};

/* Keys & actions */
enum { NCG_K_ROLLER = 0, NCG_K_BACK = 1, NCG_K_CUSTOM = 2 };
enum { NCG_A_CLICK = 0, NCG_A_LONG = 1, NCG_A_DOUBLE = 2, NCG_A_SCROLL = 3, NCG_A_LEFT = 4, NCG_A_RIGHT = 5 };

/* Setting types */
enum { NCG_SET_RANGE = 0, NCG_SET_BOOL = 1, NCG_SET_CHOICE = 2, NCG_SET_ACTION = 3, NCG_SET_COLOR = 4 };

/* Page kinds */
enum {
    NCG_LP_DASH = 0, NCG_LP_MUSIC = 1, NCG_LP_NAV = 2, NCG_LP_TRIP = 3,
    NCG_LP_VEHICLE = 4, NCG_LP_SETTINGS = 5, NCG_LP_CUSTOM = 6,
    NCG_LP_QUICK = 7, NCG_LP_RIDES = 8, NCG_LP_MESSAGES = 9
};

/* own_parts bitmask */
enum {
    NCG_OWN_SPEED       = 1u << 0,
    NCG_OWN_STATUS      = 1u << 1,
    NCG_OWN_ENERGY      = 1u << 2,
    NCG_OWN_DRIVE       = 1u << 3,
    NCG_OWN_CHARGE      = 1u << 4,
    NCG_OWN_DASH        = 31u,
    NCG_OWN_MINI_MUSIC  = 1u << 5,
    NCG_OWN_NAV_CARD    = 1u << 6,
    NCG_OWN_CALL        = 1u << 7,
    NCG_OWN_ALERT       = 1u << 8,
    NCG_OWN_OVERSPEED   = 1u << 9,
    NCG_OWN_BASIC_HINTS = 1u << 10,
    NCG_OWN_TIPS        = 1u << 11,
    NCG_OWN_ABS_WORK    = 1u << 12,
    NCG_OWN_AUTO_OFF    = 1u << 13,
    NCG_OWN_ALERT_ACK   = 1u << 14,
    NCG_OWN_CAST        = 1u << 15
};

/* Visual shape types */
enum {
    NCG_SHAPE_RECT = 1, NCG_SHAPE_ROUND = 2, NCG_SHAPE_FRAME = 3, NCG_SHAPE_LINE = 4,
    NCG_SHAPE_ARC = 5, NCG_SHAPE_POLY = 6, NCG_SHAPE_MASK = 7, NCG_SHAPE_IMAGE = 8
};

typedef struct {
    uint8_t r, g, b;
} ncg_g_rgb_t;

typedef struct {
    float x, y;
} ncg_g_pt_t;

typedef struct {
    ncg_gptr_t px;
    int16_t w, h;
    int16_t fmt;
} ncg_g_a8_t;

typedef struct {
    ncg_gptr_t px;
    ncg_gptr_t a;
    ncg_gptr_t pal;
    int16_t w, h;
    uint8_t fmt;
} ncg_g_image_t;

typedef struct {
    ncg_g_a8_t m[24];
    int16_t x[24], y[24];
    int16_t count, x0, x1, y0, y1;
} ncg_g_text_t;

typedef struct {
    uint32_t code;
    uint32_t offset;
    int16_t w, h;
    int16_t dx, dy;
    int16_t advance;
    int16_t pad;
} ncg_g_glyph_t;

typedef struct {
    ncg_gptr_t glyphs;
    ncg_gptr_t px;
    int16_t count, ascent, descent;
    int16_t fmt;
} ncg_g_font_t;

typedef struct {
    int16_t r[64], g[64], b[64];
} ncg_g_field_col_t;

typedef struct {
    uint8_t from, to;
    bool active;
    float t;
    float raw;
    float v;
} ncg_g_anim_t;

typedef struct {
    uint32_t size;
    float speed;
    int16_t speed_i;
    int16_t warn_kmh;
    float accel;
    float real_speed;
    float speed_max;
    ncg_gptr_t unit_text;
    bool mph;
    bool overspeed;
    float over_kmh;
    ncg_g_anim_t a_over;
    uint8_t ride;
    float ride_age;
    ncg_g_anim_t a_ride;
    float still;
    bool parked;
    char gear_name[8];
    uint8_t gear_kind;
    char gear_mark;
    bool gear_park;
    int8_t gear_slot;
    int8_t ride_slot;
    uint8_t gear_palette;
    ncg_g_anim_t a_gear;
    float gear_age;
    uint32_t lights;
    bool lights_ok;
    float turn[2];
    uint8_t abs;
    bool abs_work;
    bool fault_ok;
    uint32_t fault;
    float odo_km;
    float tire_bar[2];
    int16_t tire_c[2];
    uint8_t heated;
    uint8_t handle_tip;
    int16_t seat;
    int32_t gyro_status, gyro_count_down, gyro_excpt;
    int32_t imu_status, imu_parking;
    int16_t auto_off_s;
} ncg_g_car_t;

typedef struct {
    uint32_t size;
    bool power_ok;
    float power;
    float power_max;
    float power_min;
    float out, regen;
    float ratio;
    bool regen_on;
    float peak;
    uint8_t hist_n;
    int16_t hist_out[NCG_HIST_N], hist_in[NCG_HIST_N];
    int16_t hist_speed[NCG_HIST_N];
    int8_t regen_set;
    bool allowed;
    uint8_t full_level;
    float full_age;
    float full_kick_age;
    ncg_g_anim_t a_full;
    uint8_t nitro_src;
    uint8_t nitro_state;
    bool nitro_live;
    bool nitro_on;
    bool nitro_ready;
    float nitro_level;
    float nitro_cool;
    float nitro_age;
    float nitro_progress;
    float nitro_len;
    float burst_age;
    ncg_g_anim_t a_nitro;
} ncg_g_drive_t;

typedef struct {
    uint32_t size;
    int16_t pct;
    float range_km;
    uint8_t temp;
    uint8_t packs;
    uint8_t pack_in_use;
    uint8_t pack_slot[3];
    int16_t pack_pct[3];
    bool charging, full;
    bool trickle;
    bool charger_bad;
    int32_t charge_min;
    bool charge_est;
    float full_age;
} ncg_g_battery_t;

typedef struct {
    uint32_t size;
    int32_t seconds;
    float km;
    float avg, top;
    float wh, wh_per_km;
} ncg_g_trip_t;

typedef struct {
    uint32_t size;
    int16_t clock_min;
    int16_t year;
    uint8_t month, day;
    int16_t sunrise_min, sunset_min;
    bool sun_ok;
    uint8_t phase;
    float phase_t;
    float daylight;
    bool night;
    float temp_c;
    uint8_t weather;
    int16_t weather_code;
    uint8_t weather_lv;
    ncg_g_anim_t a_wx;
    uint8_t strike;
    int16_t uvi;
    int16_t weather_warn;
    int32_t light;
    uint8_t gsm, gps;
} ncg_g_env_t;

typedef struct {
    uint32_t size;
    bool link;
    bool session;
    bool playing;
    bool lyric_on;
    bool lyric_idle;
    char title[64], artist[64];
    float title_age;
    char lyric[64], lyric_prev[64];
    float lyric_age;
    ncg_g_anim_t a_lyric;
    int32_t pos_s, len_s;
    uint32_t cover_id;
    int16_t volume;
    bool card;
    ncg_g_anim_t a_card;
    float skip_age;
    int8_t skip_dir;
} ncg_g_media_t;

typedef struct {
    uint32_t size;
    bool on;
    uint8_t turn;
    uint8_t card;
    uint8_t lights;
    int32_t step_m;
    int32_t left_m, left_s, total_m;
    char road[64];
    float road_age;
} ncg_g_nav_t;

typedef struct {
    uint32_t size;
    uint8_t state;
    float age;
    ncg_g_anim_t anim;
    int32_t seconds;
    char name[64], number[24];
    int16_t volume;
} ncg_g_call_t;

typedef struct {
    uint8_t kind;
    uint8_t level;
    bool fresh;
    bool acked;
    int32_t param;
    float age;
    char text[32];
} ncg_g_alert_t;

typedef struct {
    uint8_t id;
    bool fresh;
    int16_t arg;
    float age, life;
    char text[64];
} ncg_g_hint_t;

typedef struct {
    uint32_t size;
    uint8_t n;
    int8_t top;
    int8_t danger;
    uint8_t last_level;
    ncg_g_alert_t item[NCG_ALERT_MAX];
    ncg_g_anim_t a_top;
    char last_text[32];
    uint8_t hint_n;
    ncg_g_hint_t hint[NCG_HINT_MAX];
    ncg_g_anim_t a_hint;
} ncg_g_alerts_t;

typedef struct {
    uint8_t count, active;
    bool custom;
    bool focus;
    float pos;
    uint8_t kind[NCG_TABBAR_MAX];
    uint8_t id[NCG_TABBAR_MAX];
} ncg_g_tabbar_t;

typedef struct {
    uint32_t size;
    uint8_t page;
    int8_t page_dir;
    ncg_g_anim_t a_page;
    uint8_t public_page;
    float public_k;
    bool focus;
    ncg_g_anim_t a_focus;
    uint8_t item;
    ncg_g_anim_t a_item;
    int8_t pick;
    float idle_age;
    ncg_g_tabbar_t tabs;
    float vol_age;
    int8_t vol_dir;
    uint32_t system_cards;
    uint32_t pages;
} ncg_g_ui_t;

typedef struct {
    uint32_t metres, seconds;
    int32_t drawn_wh, recovered_wh;
    int16_t peak_out, peak_in;
    int16_t max_speed, average_speed;
    int16_t start, end;
    uint16_t abnormal;
    bool estimated;
} ncg_g_ride_t;

typedef struct {
    bool alert;
    uint8_t code, level;
    int32_t param;
    bool unread, active, solved;
    uint8_t count;
    int16_t first, last, ended;
    char text[48];
} ncg_g_message_t;

typedef struct {
    uint32_t size;
    bool riding;
    ncg_g_ride_t now;
    uint8_t ride_n, message_n;
    ncg_g_ride_t ride[NCG_RIDES];
    ncg_g_message_t message[NCG_MESSAGES];
} ncg_g_history_t;

typedef struct {
    uint8_t kind;
    bool valid;
    char label[24], value[64], unit[12];
    float ratio;
} ncg_g_dash_item_t;

typedef struct {
    uint32_t size;
    ncg_g_dash_item_t slot[2];
    uint8_t text_size;
    bool contrast;
    bool minimal;
    uint8_t bar_style;
    bool menu_own;
    float menu;
    uint8_t boot_mode;
    bool native_boot;
    float boot;
    uint8_t park_mode;
    uint32_t park_rgb;
    uint8_t unread;
} ncg_g_personal_t;

typedef struct {
    uint32_t size;
    uint8_t state;
    bool control;
    ncg_g_anim_t a_live;
    uint16_t w, h;
    uint32_t seq;
    ncg_gptr_t px;
} ncg_g_cast_t;

typedef struct {
    uint32_t size, id;
    int32_t x, y, w, h;
    ncg_g_rgb_t color, secondary;
    uint8_t alpha, level;
    float time, speed, angle, value;
    uint32_t seed;
    uint16_t period, width;
    ncg_gptr_t text;
    ncg_gptr_t samples;
    uint16_t count, index;
} ncg_g_visual_item_t;

typedef struct {
    uint32_t size, id;
    float x, y, w, h, radius, width, start, end;
    ncg_g_rgb_t color;
    uint8_t alpha;
    ncg_gptr_t points;
    int32_t count;
    ncg_gptr_t mask;
    ncg_gptr_t image;
} ncg_g_visual_shape_t;

typedef struct {
    uint32_t api, size;
    ncg_gptr_t shape;
    ncg_gptr_t measure;
    ncg_gptr_t text;
} ncg_g_visual_t;

typedef struct {
    uint32_t size;
    uint32_t frame;
    float dt;
    uint32_t changed;
    ncg_gptr_t car;
    ncg_gptr_t drive;
    ncg_gptr_t battery;
    ncg_gptr_t trip;
    ncg_gptr_t env;
    ncg_gptr_t media;
    ncg_gptr_t nav;
    ncg_gptr_t call;
    ncg_gptr_t alert;
    ncg_gptr_t ui;
    ncg_gptr_t personal;
    ncg_gptr_t history;
    ncg_gptr_t visual;
    ncg_gptr_t cast;
} ncg_g_model_t;

typedef struct {
    int32_t x0;
    int32_t y0, y1;
    int32_t core;
    ncg_gptr_t r, g, b;
    ncg_gptr_t scratch;
    uint32_t scratch_size;
} ncg_g_strip_t;

typedef struct {
    uint32_t rows[NCG_STRIPS];
} ncg_g_dirty_t;

typedef struct {
    uint32_t index;
    float t;
    float dt;
    bool full;
    uint8_t load;
    ncg_gptr_t m;
} ncg_g_frame_t;

typedef struct {
    uint8_t key;
    uint8_t action;
    int8_t delta;
    uint8_t host;
} ncg_g_key_event_t;

typedef struct {
    ncg_gptr_t px;
    uint32_t size;
    int16_t w, h;
    int16_t base;
    int16_t max_w;
    bool missing;
} ncg_g_line_t;

typedef struct {
    uint32_t version;
    ncg_gptr_t alloc;
    ncg_gptr_t alloc_fast;
    ncg_gptr_t now_us;
    ncg_gptr_t load;
    ncg_gptr_t save;
    ncg_gptr_t log;
    ncg_gptr_t each;
    ncg_gptr_t setting_get;
    ncg_gptr_t setting_set;
    ncg_gptr_t first_open;
    ncg_gptr_t line;
    ncg_gptr_t cover;
    ncg_gptr_t action;
    ncg_gptr_t about;
    ncg_gptr_t sys_get;
    ncg_gptr_t page;
    ncg_gptr_t ui_go;
    ncg_gptr_t toast;
} ncg_g_api_t;

typedef struct {
    uint8_t id;
    bool focus;
    uint8_t kind;
    uint8_t items;
    bool hidden;
    ncg_gptr_t title;
} ncg_g_tab_t;

typedef struct {
    uint8_t key, action, op, arg;
} ncg_g_binding_t;

typedef struct {
    ncg_gptr_t tabs;
    uint8_t count;
    uint8_t home;
    uint8_t binding_count;
    ncg_gptr_t bindings;
    int16_t cards_y;
} ncg_g_layout_t;

typedef struct {
    ncg_gptr_t id;
    ncg_gptr_t label;
    int32_t type;
    int32_t min, max, def;
    ncg_gptr_t options;
    ncg_gptr_t group;
    int32_t parent;
    ncg_gptr_t note;
    int32_t step;
    ncg_gptr_t unit;
} ncg_g_setting_t;

typedef struct {
    uint32_t version;
    bool disabled;
    ncg_gptr_t title, author, lines[6];
    uint32_t accent, background, text;
    ncg_gptr_t draw;
} ncg_g_terms_t;

typedef struct {
    uint32_t api;
    uint32_t need;
    ncg_gptr_t name;
    ncg_gptr_t display_name;
    ncg_gptr_t open;
    ncg_gptr_t update;
    ncg_gptr_t draw;
    ncg_gptr_t key;
    ncg_gptr_t idle;
    ncg_gptr_t close;
    ncg_gptr_t page_event;
    ncg_gptr_t layout;
    uint32_t own_parts;
    ncg_gptr_t settings;
    uint32_t setting_count;
    ncg_gptr_t style;
    ncg_gptr_t terms;
    ncg_gptr_t splash;
} ncg_g_theme_t;

/* Compile-time ABI parity assertions verified against libncg.a machine code */
_Static_assert(sizeof(ncg_g_anim_t) == 16, "ncg_g_anim_t size mismatch");
_Static_assert(offsetof(ncg_g_media_t, lyric) == 0x90, "ncg_g_media_t.lyric offset mismatch");
_Static_assert(offsetof(ncg_g_ui_t, pages) == 0x94, "ncg_g_ui_t.pages offset mismatch");
_Static_assert(offsetof(ncg_g_model_t, ui) == 0x34, "ncg_g_model_t.ui offset mismatch");
_Static_assert(offsetof(ncg_g_model_t, visual) == 0x40, "ncg_g_model_t.visual offset mismatch");
_Static_assert(sizeof(ncg_g_theme_t) == 72, "ncg_g_theme_t size mismatch");
_Static_assert(sizeof(ncg_g_setting_t) == 48, "ncg_g_setting_t size mismatch");
_Static_assert(sizeof(ncg_g_tab_t) == 12, "ncg_g_tab_t size mismatch");
_Static_assert(sizeof(ncg_g_api_t) == 76, "ncg_g_api_t size mismatch");
_Static_assert(offsetof(ncg_g_text_t, count) == 0x180, "ncg_g_text_t.count offset mismatch");
_Static_assert(sizeof(ncg_g_glyph_t) == 20, "ncg_g_glyph_t size mismatch");
_Static_assert(sizeof(ncg_g_font_t) == 16, "ncg_g_font_t size mismatch");

#endif /* NCG_GUEST_ABI_H */
