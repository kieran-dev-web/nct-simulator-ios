#ifndef NCT_SIMULATOR_CORE_H
#define NCT_SIMULATOR_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NCT_SIM_W 854
#define NCT_SIM_H 480
#define NCT_SIM_MAX_SETTINGS 32
#define NCT_SIM_MAX_OPTIONS 16
#define NCT_SIM_MAX_TABS 16

typedef struct NCTSimContext NCTSimContext;

/*
 * Native host callbacks implemented in Swift (CoreText rendering, storage, UI events).
 */
typedef bool (*NCTRenderLineFn)(
    void *user_data,
    const char *utf8,
    int32_t px,
    int32_t max_w,
    uint8_t *out_col_a8,
    uint32_t out_capacity,
    int16_t *out_w,
    int16_t *out_h,
    int16_t *out_base,
    bool *out_missing
);

typedef int32_t (*NCTMeasureTextFn)(
    void *user_data,
    const char *utf8,
    int32_t px
);

typedef void (*NCTLogFn)(void *user_data, const char *text);
typedef void (*NCTToastFn)(void *user_data, int32_t level, const char *title, const char *detail);
typedef void (*NCTActionFn)(void *user_data, int32_t what, int32_t arg);
typedef int32_t (*NCTLoadFileFn)(void *user_data, const char *name, uint8_t *buf, uint32_t size);
typedef int32_t (*NCTSaveFileFn)(void *user_data, const char *name, const uint8_t *buf, uint32_t size);

typedef struct {
    void *user_data;
    NCTRenderLineFn render_line;
    NCTMeasureTextFn measure_text;
    NCTLogFn on_log;
    NCTToastFn on_toast;
    NCTActionFn on_action;
    NCTLoadFileFn on_load_file;
    NCTSaveFileFn on_save_file;
} NCTSimCallbacks;

typedef struct {
    char id[32];
    char label[64];
    char group[48];
    char note[128];
    char unit[16];
    int32_t type;
    int32_t min_val;
    int32_t max_val;
    int32_t def_val;
    int32_t step;
    int32_t parent;
    int32_t option_count;
    char options[NCT_SIM_MAX_OPTIONS][32];
} NCTSimSettingMeta;

typedef struct {
    uint8_t id;
    uint8_t kind;
    uint8_t items;
    bool focus;
    bool hidden;
    char title[48];
} NCTSimTabMeta;

typedef enum {
    NCT_SIM_QUALITY_NATIVE = 0, /* 原画: 100% strips/frame */
    NCT_SIM_QUALITY_SMOOTH = 1, /* 流畅: 2-phase strip interlacing (54 strips/frame) */
    NCT_SIM_QUALITY_TURBO  = 2, /* 极速: 4-phase strip interlacing (27 strips/frame) + 30Hz update */
    NCT_SIM_QUALITY_AUTO   = 3  /* 自动: 动态调节隔行相数与负载以稳住 60 FPS */
} NCTSimQualityMode;

typedef enum {
    NCT_SIM_ENGINE_AUTO = 0, /* 自动: 检测到 JIT 权限优先用 JIT，否则自动降级 TCI */
    NCT_SIM_ENGINE_TCI  = 1, /* 零 JIT (TCI): 无需任何权限，全设备兼容 */
    NCT_SIM_ENGINE_JIT  = 2  /* 强制 JIT: 需先通过 TrollStore/StikDebug/SideJIT 开启 */
} NCTSimEngineMode;

typedef struct {
    bool cs_debugged;
    bool map_jit_ok;
    bool jit_available;
} NCTSimJITStatus;

typedef struct {
    uint32_t api_version;
    uint32_t own_parts;
    uint32_t image_bytes;
    uint32_t bss_bytes;
    uint32_t reloc_count;
    uint32_t alloc_bytes;
    uint32_t fast_alloc_bytes;
    uint32_t hle_hook_count;
    bool two_segment;
    bool using_jit;
    char name[64];
    char display_name[64];
    char author[64];
    char version[32];
    char terms_title[64];
    char terms_summary[160];
    uint8_t home_tab_id;
    int32_t tab_count;
    NCTSimTabMeta tabs[NCT_SIM_MAX_TABS];
    int32_t setting_count;
    NCTSimSettingMeta settings[NCT_SIM_MAX_SETTINGS];
} NCTSimThemeInfo;

/* High-level vehicle & scenario input pushed from Swift UI every frame */
typedef struct {
    float speed_kmh;
    int16_t warn_kmh;
    bool mph;
    int8_t gear_slot;       /* 0..8: E C F A X1 X2 ES D S, -1 unknown */
    char gear_mark;         /* 'P', 'R', 'H', or 0 */
    char gear_name[8];
    uint8_t gear_kind;
    uint8_t ride_state;     /* 0 standby, 1 parked, 2 riding, 3 charging */
    bool parked;

    float power_w;
    float power_max;
    float power_min;
    int8_t regen_set;
    uint8_t full_level;
    bool nitro_on;
    bool nitro_ready;
    float nitro_level;

    int16_t battery_pct;
    float range_km;
    uint8_t battery_temp;
    bool charging;
    bool battery_full;
    int32_t charge_min;

    float odo_km;
    float trip_km;
    int32_t trip_seconds;
    float trip_avg;
    float trip_top;
    float trip_wh;
    float tire_bar_front;
    float tire_bar_rear;
    int16_t tire_c_front;
    int16_t tire_c_rear;

    uint32_t lights;
    uint8_t abs_state;
    bool abs_work;
    uint32_t fault_code;

    int16_t clock_min;
    int16_t year;
    uint8_t month;
    uint8_t day;
    float temp_c;
    uint8_t weather;
    uint8_t weather_lv;
    bool night;
    int16_t uvi;
    uint8_t gsm;
    uint8_t gps;

    bool media_link;
    bool media_playing;
    char media_title[64];
    char media_artist[64];
    char media_lyric[64];
    char media_lyric_prev[64];
    int32_t media_pos_s;
    int32_t media_len_s;
    uint32_t media_cover_id;
    int16_t media_volume;
    bool media_card;

    bool nav_on;
    uint8_t nav_turn;
    uint8_t nav_card;
    uint8_t nav_lights;
    int32_t nav_step_m;
    int32_t nav_left_m;
    int32_t nav_left_s;
    int32_t nav_total_m;
    char nav_road[64];

    uint8_t call_state;
    int32_t call_seconds;
    char call_name[64];
    char call_number[24];

    bool alert_active;
    uint8_t alert_kind;
    uint8_t alert_level;
    int32_t alert_param;
    char alert_text[32];

    bool minimal_mode;
    bool high_contrast;
    uint8_t text_size;
} NCTSimInput;

typedef struct {
    uint32_t frame_index;
    uint32_t dirty_strips;
    uint64_t update_us;
    uint64_t draw_us;
    uint64_t total_us;
    float live_speed_kmh;
    uint8_t current_page;
    bool in_focus;
    uint8_t active_tab_index;
    bool had_error;
    char error_message[160];
} NCTSimFrameStats;

/* Runtime JIT capability probe */
void nct_sim_probe_jit_status(NCTSimJITStatus *out_status);

/* Lifecycle */
NCTSimContext *nct_sim_create(
    const uint8_t *nct_data,
    size_t nct_size,
    int32_t worker_count,
    const NCTSimCallbacks *callbacks,
    char *error_buf,
    size_t error_buf_size
);

NCTSimContext *nct_sim_create_ex(
    const uint8_t *nct_data,
    size_t nct_size,
    int32_t worker_count,
    int32_t engine_mode,
    const NCTSimCallbacks *callbacks,
    char *error_buf,
    size_t error_buf_size
);

void nct_sim_destroy(NCTSimContext *ctx);

/* Metadata & settings */
bool nct_sim_get_info(const NCTSimContext *ctx, NCTSimThemeInfo *out_info);
int32_t nct_sim_get_setting(const NCTSimContext *ctx, int32_t index);
void nct_sim_set_setting(NCTSimContext *ctx, int32_t index, int32_t value);

/* Navigation & key input */
void nct_sim_send_key(NCTSimContext *ctx, uint8_t key, uint8_t action, int8_t delta);
void nct_sim_select_tab_index(NCTSimContext *ctx, int32_t tab_index);
void nct_sim_set_quality_mode(NCTSimContext *ctx, int32_t mode);

/* Simulation step & RGBA8888 / BGRA8888 framebuffer render */
bool nct_sim_render_frame(
    NCTSimContext *ctx,
    const NCTSimInput *input,
    float dt,
    bool force_full,
    uint8_t *out_rgba,
    NCTSimFrameStats *out_stats
);

bool nct_sim_render_frame_ex(
    NCTSimContext *ctx,
    const NCTSimInput *input,
    float dt,
    bool force_full,
    uint8_t *out_pixels,
    int32_t out_stride,
    bool bgra,
    NCTSimFrameStats *out_stats
);

#ifdef __cplusplus
}
#endif

#endif /* NCT_SIMULATOR_CORE_H */
