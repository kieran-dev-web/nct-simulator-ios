#include "NCTSimulatorCore.h"
#include "NCGGuestABI.h"
#include "NCTUnicornLoader.h"

#include <dispatch/dispatch.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* ============================================================================
 * Fixed Guest Address Map (32-bit ARM Cortex-A7, zero-JIT Unicorn TCI)
 * ============================================================================ */
#define GUEST_SEG1_BASE     0x10000000u
#define GUEST_SEG1_SIZE     (1024u * 1024u)   /* 1 MiB: code/rodata/data + bss + normal alloc */

#define GUEST_SEG2_BASE     0x10200000u       /* Must equal SEG1_BASE + 0x200000 (TAIL offset) */
#define GUEST_SEG2_SIZE     (512u * 1024u)    /* 512 KiB: API 14 second rodata segment */

#define GUEST_FAST_BASE     0x11000000u
#define GUEST_FAST_SIZE     (2048u * 1024u)   /* 2 MiB: alloc_fast high-speed arena */

#define GUEST_MODEL_BASE    0x12000000u
#define GUEST_MODEL_SIZE    (256u * 1024u)    /* 256 KiB: shared model, api, frame, strings, each scratch */

#define GUEST_STRIP_BASE    0x13000000u
#define GUEST_STRIP_SIZE    (64u * 1024u)     /* 64 KiB per worker: ncg_strip_t + r/g/b + 16KB scratch */

#define GUEST_STACK_BASE    0x20000000u
#define GUEST_STACK_SIZE    (64u * 1024u)     /* 64 KiB per worker stack */

#define GUEST_STUB_BASE     0xF0000000u
#define GUEST_STUB_SIZE     (16u * 1024u)     /* 16 KiB (native iOS ARM64 page size) host API trampolines + stubs */

#define GUEST_EACH_STUB_OFF 0x0800u
#define GUEST_RET_SENTINEL  (GUEST_STUB_BASE + 0x0F00u)

#define MAX_WORKERS 4
#define WORKER_TCG_BUF_SIZE (4u * 1024u * 1024u) /* 4 MiB per worker (4 workers = 16 MiB total) */
#define WORKER_JIT_TCG_BUF_SIZE (8u * 1024u * 1024u) /* 8 MiB for single-worker ARM64 JIT */
#define OPEN_INSN_LIMIT   120000000u
#define UPDATE_INSN_LIMIT  60000000u
#define DRAW_INSN_LIMIT     8000000u
#define KEY_INSN_LIMIT     20000000u

/* Stub IDs in [GUEST_STUB_BASE + id * 4] */
enum {
    STUB_ALLOC = 0,
    STUB_ALLOC_FAST = 1,
    STUB_NOW_US = 2,
    STUB_LOAD = 3,
    STUB_SAVE = 4,
    STUB_LOG = 5,
    STUB_SETTING_GET = 6,
    STUB_SETTING_SET = 7,
    STUB_FIRST_OPEN = 8,
    STUB_LINE = 9,
    STUB_COVER = 10,
    STUB_ACTION = 11,
    STUB_ABOUT = 12,
    STUB_SYS_GET = 13,
    STUB_PAGE = 14,
    STUB_UI_GO = 15,
    STUB_TOAST = 16,
    STUB_VIS_SHAPE = 17,
    STUB_VIS_MEASURE = 18,
    STUB_VIS_TEXT = 19,
    STUB_HLE_MEMSET = 20,
    STUB_HLE_DIRTY_ALL = 21,
    STUB_HLE_FILL = 22,
    STUB_HLE_FILL_ROWS = 23,
    STUB_HLE_RECT = 24,
    STUB_HLE_MASK = 25,
    STUB_HLE_MASK_WIN = 26,
    STUB_HLE_GLOW = 27,
    STUB_HLE_ROUND_RECT = 28,
    STUB_HLE_ROUND_FRAME = 29,
    STUB_HLE_ARC = 30,
    STUB_HLE_LINE = 31,
    STUB_HLE_IMAGE = 32,
    STUB_HLE_TEXT_DRAW = 33,
    STUB_HLE_POLY = 34,
    STUB_HLE_TEXT_SET_LONG = 35,
    STUB_HLE_FIELD = 36,
    STUB_COUNT = 37
};

/* Layout of GUEST_MODEL_BASE (shared across all workers) */
typedef struct {
    ncg_g_api_t api;
    ncg_g_visual_t visual;
    ncg_g_model_t model;
    ncg_g_car_t car;
    ncg_g_drive_t drive;
    ncg_g_battery_t battery;
    ncg_g_trip_t trip;
    ncg_g_env_t env;
    ncg_g_media_t media;
    ncg_g_nav_t nav;
    ncg_g_call_t call;
    ncg_g_alerts_t alerts;
    ncg_g_ui_t ui;
    ncg_g_personal_t personal;
    ncg_g_history_t history;
    ncg_g_cast_t cast;
    ncg_g_frame_t frame;
    ncg_g_dirty_t dirty;
    ncg_g_key_event_t key_ev;
    char unit_kmh[16];
    char unit_mph[16];
    char about_text[256];
    /* 64-byte aligned 16 KB scratch for api->each() */
    __attribute__((aligned(64))) uint8_t each_scratch[NCG_SCRATCH];
} GuestModelArena;

/* Layout of GUEST_STRIP_BASE (private per worker) */
typedef struct {
    ncg_g_strip_t strip;
    __attribute__((aligned(64))) uint8_t r[NCG_STRIP * NCG_H]; /* 3840 bytes (multiple of 64!) */
    __attribute__((aligned(64))) uint8_t g[NCG_STRIP * NCG_H];
    __attribute__((aligned(64))) uint8_t b[NCG_STRIP * NCG_H];
    __attribute__((aligned(64))) uint8_t scratch[NCG_SCRATCH]; /* 16384 bytes */
} GuestStripArena;

typedef struct {
    uc_engine *uc;
    uc_hook stub_hook;
    GuestStripArena *strip_mem;
    uint8_t *stack_mem;
    struct NCTSimContext *owner;
    int worker_index;
} WorkerVM;

struct NCTSimContext {
    /* Host-backed shared guest memory (page-aligned for uc_mem_map_ptr) */
    uint8_t *seg1_mem;
    uint8_t *seg2_mem;
    uint8_t *fast_mem;
    GuestModelArena *model_mem;
    uint8_t *stub_mem;

    uint32_t seg1_bump;
    uint32_t seg1_limit;
    uint32_t seg1_alloc_start;
    uint32_t fast_bump;
    uint32_t fast_limit;

    WorkerVM workers[MAX_WORKERS];
    int worker_count;
    NCTUnicornAPI uc_api;

    /* Theme pointers inside guest space */
    uint32_t theme_ptr;
    ncg_g_theme_t theme_copy;
    NCTSimThemeInfo info;
    int32_t setting_values[NCT_SIM_MAX_SETTINGS];
    bool settings_dirty;

    /* Previous frame tracking for change bits & animations */
    bool has_prev_input;
    NCTSimInput prev_input;
    uint32_t frame_index;
    float elapsed_t;
    float hist_accum;
    float ride_age;
    float gear_age;
    float still_age;
    float idle_age;
    float title_age;
    float lyric_age;
    float road_age;
    float nitro_age;
    float full_age;
    float batt_full_age;
    float call_age;
    float alert_age;
    float page_anim_t;
    uint8_t page_from;
    uint8_t current_page;
    int8_t page_dir;
    bool in_focus;
    uint8_t focus_item;
    int8_t pending_pick;
    bool first_open_flag;
    uint8_t turn_phase;
    float turn_timer;

    /* Persistent 854x480 RGBA framebuffer */
    uint8_t *rgba_fb;

    /* Performance & quality control */
    int32_t quality_mode;
    int32_t auto_divisor;
    int32_t auto_cool_frames;
    uint64_t last_frame_us;
    float pending_dt;
    bool fb_is_bgra;
    uint32_t pending_dirty[NCG_STRIPS];
    uint32_t interlace_phase;

    /* Callbacks */
    NCTSimCallbacks cb;
};

/* ============================================================================
 * Helpers
 * ============================================================================ */

static void *alloc_page_aligned(size_t size) {
    void *ptr = NULL;
    if (posix_memalign(&ptr, 16384, size) != 0) {
        return NULL;
    }
    memset(ptr, 0, size);
    return ptr;
}

static uint64_t monotonic_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ull + (uint64_t)ts.tv_nsec / 1000ull;
}

static uint32_t crc32_ieee(const uint8_t *data, size_t len) {
    static uint32_t table[256];
    static bool init = false;
    if (!init) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++) {
                c = (c & 1u) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            }
            table[i] = c;
        }
        init = true;
    }
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc = table[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFFu;
}

static uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint16_t read_u16_le(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void write_u16_le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static void set_err(char *buf, size_t cap, const char *msg) {
    if (buf && cap > 0) {
        snprintf(buf, cap, "%s", msg ? msg : "未知错误");
    }
}

/* Translate a guest pointer into a validated host pointer (nullable). */
static void *guest_to_host(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t addr, size_t min_bytes) {
    if (addr == 0) return NULL;
    if (addr >= GUEST_SEG1_BASE && addr < GUEST_SEG1_BASE + GUEST_SEG1_SIZE) {
        size_t off = addr - GUEST_SEG1_BASE;
        if (off + min_bytes <= GUEST_SEG1_SIZE) return ctx->seg1_mem + off;
    } else if (addr >= GUEST_SEG2_BASE && addr < GUEST_SEG2_BASE + GUEST_SEG2_SIZE) {
        size_t off = addr - GUEST_SEG2_BASE;
        if (off + min_bytes <= GUEST_SEG2_SIZE) return ctx->seg2_mem + off;
    } else if (addr >= GUEST_FAST_BASE && addr < GUEST_FAST_BASE + GUEST_FAST_SIZE) {
        size_t off = addr - GUEST_FAST_BASE;
        if (off + min_bytes <= GUEST_FAST_SIZE) return ctx->fast_mem + off;
    } else if (addr >= GUEST_MODEL_BASE && addr < GUEST_MODEL_BASE + GUEST_MODEL_SIZE) {
        size_t off = addr - GUEST_MODEL_BASE;
        if (off + min_bytes <= GUEST_MODEL_SIZE) return ((uint8_t *)ctx->model_mem) + off;
    } else if (worker && addr >= GUEST_STRIP_BASE && addr < GUEST_STRIP_BASE + GUEST_STRIP_SIZE) {
        size_t off = addr - GUEST_STRIP_BASE;
        if (off + min_bytes <= GUEST_STRIP_SIZE) return ((uint8_t *)worker->strip_mem) + off;
    } else if (worker && addr >= GUEST_STACK_BASE && addr < GUEST_STACK_BASE + GUEST_STACK_SIZE) {
        size_t off = addr - GUEST_STACK_BASE;
        if (off + min_bytes <= GUEST_STACK_SIZE) return worker->stack_mem + off;
    }
    return NULL;
}

static void *guest_to_host_avail(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t addr, size_t *out_avail) {
    if (addr == 0) return NULL;
    if (addr >= GUEST_SEG1_BASE && addr < GUEST_SEG1_BASE + GUEST_SEG1_SIZE) {
        size_t off = addr - GUEST_SEG1_BASE;
        if (out_avail) *out_avail = GUEST_SEG1_SIZE - off;
        return ctx->seg1_mem + off;
    } else if (addr >= GUEST_SEG2_BASE && addr < GUEST_SEG2_BASE + GUEST_SEG2_SIZE) {
        size_t off = addr - GUEST_SEG2_BASE;
        if (out_avail) *out_avail = GUEST_SEG2_SIZE - off;
        return ctx->seg2_mem + off;
    } else if (addr >= GUEST_FAST_BASE && addr < GUEST_FAST_BASE + GUEST_FAST_SIZE) {
        size_t off = addr - GUEST_FAST_BASE;
        if (out_avail) *out_avail = GUEST_FAST_SIZE - off;
        return ctx->fast_mem + off;
    } else if (addr >= GUEST_MODEL_BASE && addr < GUEST_MODEL_BASE + GUEST_MODEL_SIZE) {
        size_t off = addr - GUEST_MODEL_BASE;
        if (out_avail) *out_avail = GUEST_MODEL_SIZE - off;
        return ((uint8_t *)ctx->model_mem) + off;
    } else if (worker && addr >= GUEST_STRIP_BASE && addr < GUEST_STRIP_BASE + GUEST_STRIP_SIZE) {
        size_t off = addr - GUEST_STRIP_BASE;
        if (out_avail) *out_avail = GUEST_STRIP_SIZE - off;
        return ((uint8_t *)worker->strip_mem) + off;
    } else if (worker && addr >= GUEST_STACK_BASE && addr < GUEST_STACK_BASE + GUEST_STACK_SIZE) {
        size_t off = addr - GUEST_STACK_BASE;
        if (out_avail) *out_avail = GUEST_STACK_SIZE - off;
        return worker->stack_mem + off;
    }
    return NULL;
}

static void copy_guest_cstr(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t addr, char *dst, size_t dst_cap) {
    if (!dst || dst_cap == 0) return;
    dst[0] = '\0';
    if (addr == 0) return;
    const char *src = (const char *)guest_to_host(ctx, worker, addr, 1);
    if (!src) return;
    size_t max_scan = dst_cap - 1;
    size_t i = 0;
    while (i < max_scan) {
        if (!guest_to_host(ctx, worker, addr + (uint32_t)i, 1)) break;
        char c = src[i];
        dst[i] = c;
        if (c == '\0') return;
        i++;
    }
    dst[i] = '\0';
}

/* ============================================================================
 * Visual Strip Helpers (used by m->visual->shape / m->visual->text)
 * ============================================================================ */

static inline void blend_pixel(uint8_t *r, uint8_t *g, uint8_t *b, int idx, ncg_g_rgb_t c, int alpha) {
    if (alpha <= 0) return;
    if (alpha >= 255) {
        r[idx] = c.r;
        g[idx] = c.g;
        b[idx] = c.b;
        return;
    }
    int inv = 256 - alpha;
    r[idx] = (uint8_t)((r[idx] * inv + c.r * alpha) >> 8);
    g[idx] = (uint8_t)((g[idx] * inv + c.g * alpha) >> 8);
    b[idx] = (uint8_t)((b[idx] * inv + c.b * alpha) >> 8);
}

static bool handle_visual_shape(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t strip_addr, uint32_t shape_addr) {
    const ncg_g_strip_t *s = (const ncg_g_strip_t *)guest_to_host(ctx, worker, strip_addr, sizeof(ncg_g_strip_t));
    const ncg_g_visual_shape_t *sh = (const ncg_g_visual_shape_t *)guest_to_host(ctx, worker, shape_addr, 48);
    if (!s || !sh || sh->alpha == 0) return false;
    uint8_t *sr = (uint8_t *)guest_to_host(ctx, worker, s->r, NCG_STRIP * NCG_H);
    uint8_t *sg = (uint8_t *)guest_to_host(ctx, worker, s->g, NCG_STRIP * NCG_H);
    uint8_t *sb = (uint8_t *)guest_to_host(ctx, worker, s->b, NCG_STRIP * NCG_H);
    if (!sr || !sg || !sb) return false;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    if (y0 >= y1) return true;

    if (sh->id == NCG_SHAPE_RECT || sh->id == NCG_SHAPE_ROUND || sh->id == NCG_SHAPE_FRAME) {
        float rx = sh->x, ry = sh->y, rw = sh->w, rh = sh->h;
        if (rw <= 0 || rh <= 0) return true;
        int iy0 = (int)floorf(ry);
        int iy1 = (int)ceilf(ry + rh);
        if (iy0 < y0) iy0 = y0;
        if (iy1 > y1) iy1 = y1;
        if (iy0 >= iy1) return true;
        float rad = (sh->id == NCG_SHAPE_RECT) ? 0.0f : sh->radius;
        float max_rad = 0.5f * (rw < rh ? rw : rh);
        if (rad > max_rad) rad = max_rad;
        if (rad < 0.0f) rad = 0.0f;
        float cx = rx + rw * 0.5f;
        float cy = ry + rh * 0.5f;
        float bx = rw * 0.5f - rad;
        float by = rh * 0.5f - rad;
        float stroke = sh->width > 0.0f ? sh->width : 1.0f;

        for (int row = 0; row < NCG_STRIP; row++) {
            int x = s->x0 - row;
            float px = (float)x + 0.5f;
            if (px < rx - 1.0f || px > rx + rw + 1.0f) continue;
            float dx = fabsf(px - cx) - bx;
            for (int y = iy0; y < iy1; y++) {
                float py = (float)y + 0.5f;
                float dy = fabsf(py - cy) - by;
                float d;
                if (rad > 0.0f) {
                    float qx = dx > 0.0f ? dx : 0.0f;
                    float qy = dy > 0.0f ? dy : 0.0f;
                    float out = sqrtf(qx * qx + qy * qy);
                    float inn = dx > dy ? dx : dy;
                    if (inn > 0.0f) inn = 0.0f;
                    d = out + inn - rad;
                } else {
                    float outx = dx > 0.0f ? dx : 0.0f;
                    float outy = dy > 0.0f ? dy : 0.0f;
                    d = (dx > 0.0f || dy > 0.0f) ? sqrtf(outx * outx + outy * outy) : (dx > dy ? dx : dy);
                }
                float cov = 0.0f;
                if (sh->id == NCG_SHAPE_FRAME) {
                    float outer = 0.5f - d;
                    float inner = d + stroke + 0.5f;
                    cov = outer < inner ? outer : inner;
                } else {
                    cov = 0.5f - d;
                }
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                int a = (int)(cov * (float)sh->alpha + 0.5f);
                blend_pixel(sr, sg, sb, row * NCG_H + y, sh->color, a);
            }
        }
        return true;
    }

    if (sh->id == NCG_SHAPE_LINE) {
        float x0 = sh->x, y_0 = sh->y, x1 = sh->w, y_1 = sh->h;
        float vx = x1 - x0, vy = y_1 - y_0;
        float len2 = vx * vx + vy * vy;
        float halfw = (sh->width > 0.0f ? sh->width : 1.0f) * 0.5f;
        float minx = (x0 < x1 ? x0 : x1) - halfw - 1.5f;
        float maxx = (x0 > x1 ? x0 : x1) + halfw + 1.5f;
        int iy0 = (int)floorf((y_0 < y_1 ? y_0 : y_1) - halfw - 1.5f);
        int iy1 = (int)ceilf((y_0 > y_1 ? y_0 : y_1) + halfw + 1.5f);
        if (iy0 < y0) iy0 = y0;
        if (iy1 > y1) iy1 = y1;
        for (int row = 0; row < NCG_STRIP; row++) {
            int x = s->x0 - row;
            float px = (float)x + 0.5f;
            if (px < minx || px > maxx) continue;
            for (int y = iy0; y < iy1; y++) {
                float py = (float)y + 0.5f;
                float t = len2 > 1e-6f ? ((px - x0) * vx + (py - y_0) * vy) / len2 : 0.0f;
                if (t < 0.0f) t = 0.0f;
                if (t > 1.0f) t = 1.0f;
                float dx = px - (x0 + t * vx);
                float dy = py - (y_0 + t * vy);
                float cov = halfw + 0.5f - sqrtf(dx * dx + dy * dy);
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                blend_pixel(sr, sg, sb, row * NCG_H + y, sh->color, (int)(cov * (float)sh->alpha + 0.5f));
            }
        }
        return true;
    }

    return false;
}

static bool handle_visual_text(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t strip_addr, uint32_t item_addr) {
    if (!ctx->cb.render_line) return false;
    const ncg_g_strip_t *s = (const ncg_g_strip_t *)guest_to_host(ctx, worker, strip_addr, sizeof(ncg_g_strip_t));
    const ncg_g_visual_item_t *it = (const ncg_g_visual_item_t *)guest_to_host(ctx, worker, item_addr, sizeof(ncg_g_visual_item_t));
    if (!s || !it || it->alpha == 0 || it->text == 0) return false;
    uint8_t *sr = (uint8_t *)guest_to_host(ctx, worker, s->r, NCG_STRIP * NCG_H);
    uint8_t *sg = (uint8_t *)guest_to_host(ctx, worker, s->g, NCG_STRIP * NCG_H);
    uint8_t *sb = (uint8_t *)guest_to_host(ctx, worker, s->b, NCG_STRIP * NCG_H);
    if (!sr || !sg || !sb) return false;

    /* Quick strip rejection */
    if (it->x + it->w <= s->x0 - NCG_STRIP + 1 || it->x > s->x0) return true;
    if (it->y + it->h <= s->y0 || it->y >= s->y1) return true;

    char utf8[128];
    copy_guest_cstr(ctx, worker, it->text, utf8, sizeof(utf8));
    if (utf8[0] == '\0') return true;

    int32_t px = it->level > 0 ? (int32_t)it->level : 20;
    int32_t max_w = it->w > 0 ? it->w : 320;
    uint32_t cap = (uint32_t)(max_w > 0 ? max_w : 320) * (uint32_t)(px + 16);
    if (cap > 96 * 1024) cap = 96 * 1024;
    uint8_t *buf = (uint8_t *)malloc(cap);
    if (!buf) return false;

    int16_t gw = 0, gh = 0, gbase = 0;
    bool missing = false;
    bool ok = ctx->cb.render_line(ctx->cb.user_data, utf8, px, max_w, buf, cap, &gw, &gh, &gbase, &missing);
    if (ok && gw > 0 && gh > 0) {
        int gx0 = it->x + (it->w - gw) / 2;
        int gy0 = it->y + (it->h - gh) / 2;
        for (int row = 0; row < NCG_STRIP; row++) {
            int x = s->x0 - row;
            int col = x - gx0;
            if (col < 0 || col >= gw) continue;
            const uint8_t *col_px = buf + (size_t)col * (size_t)gh;
            for (int r = 0; r < gh; r++) {
                int y = gy0 + r;
                if (y < s->y0 || y >= s->y1 || y < 0 || y >= NCG_H) continue;
                int a = ((int)col_px[r] * (int)it->alpha) >> 8;
                if (a > 0) {
                    blend_pixel(sr, sg, sb, row * NCG_H + y, it->color, a);
                }
            }
        }
    }
    free(buf);
    return ok;
}

/* ============================================================================
 * Native ARM64 HLE Implementations for Hot SDK libncg.a Functions
 * ============================================================================ */

static inline ncg_g_rgb_t unpack_rgb_word(uint32_t w) {
    ncg_g_rgb_t c;
    c.r = (uint8_t)(w & 0xFFu);
    c.g = (uint8_t)((w >> 8) & 0xFFu);
    c.b = (uint8_t)((w >> 16) & 0xFFu);
    return c;
}

static inline void glow_pixel(uint8_t *r, uint8_t *g, uint8_t *b, int idx, ncg_g_rgb_t c, int gain) {
    if (gain <= 0) return;
    int dr = (int)r[idx] + (((int)c.r * gain) >> 8);
    int dg = (int)g[idx] + (((int)c.g * gain) >> 8);
    int db = (int)b[idx] + (((int)c.b * gain) >> 8);
    r[idx] = (uint8_t)(dr > 255 ? 255 : dr);
    g[idx] = (uint8_t)(dg > 255 ? 255 : dg);
    b[idx] = (uint8_t)(db > 255 ? 255 : db);
}

static bool get_strip_planes(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    const ncg_g_strip_t **out_s,
    uint8_t **out_r,
    uint8_t **out_g,
    uint8_t **out_b
) {
    const ncg_g_strip_t *s = (const ncg_g_strip_t *)guest_to_host(ctx, worker, strip_addr, sizeof(ncg_g_strip_t));
    if (!s) return false;
    uint8_t *sr = (uint8_t *)guest_to_host(ctx, worker, s->r, NCG_STRIP * NCG_H);
    uint8_t *sg = (uint8_t *)guest_to_host(ctx, worker, s->g, NCG_STRIP * NCG_H);
    uint8_t *sb = (uint8_t *)guest_to_host(ctx, worker, s->b, NCG_STRIP * NCG_H);
    if (!sr || !sg || !sb) return false;
    *out_s = s;
    *out_r = sr;
    *out_g = sg;
    *out_b = sb;
    return true;
}

static void hle_fill(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t strip_addr, uint32_t rgb_word) {
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;
    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    if (y0 >= y1) return;
    size_t len = (size_t)(y1 - y0);
    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);
    for (int row = 0; row < NCG_STRIP; row++) {
        size_t off = (size_t)row * NCG_H + (size_t)y0;
        memset(sr + off, c.r, len);
        memset(sg + off, c.g, len);
        memset(sb + off, c.b, len);
    }
}

static void hle_fill_rows(const NCTSimContext *ctx, const WorkerVM *worker, uint32_t strip_addr, uint32_t table_addr) {
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;
    const uint8_t *tbl = (const uint8_t *)guest_to_host(ctx, worker, table_addr, NCG_H * 3u);
    if (!tbl) return;
    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    if (y0 >= y1) return;
    size_t len = (size_t)(y1 - y0);
    for (int row = 0; row < NCG_STRIP; row++) {
        size_t off = (size_t)row * NCG_H + (size_t)y0;
        memcpy(sr + off, tbl + y0, len);
        memcpy(sg + off, tbl + NCG_H + y0, len);
        memcpy(sb + off, tbl + NCG_H * 2 + y0, len);
    }
}

static void hle_rect(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    int32_t x,
    int32_t y,
    int32_t w,
    int32_t h,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (w <= 0 || h <= 0 || alpha <= 0) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;
    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int iy0 = y > y0 ? y : y0;
    int iy1 = (y + h) < y1 ? (y + h) : y1;
    if (iy0 >= iy1) return;
    if (x + w <= s->x0 - NCG_STRIP + 1 || x > s->x0) return;

    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);
    size_t len = (size_t)(iy1 - iy0);
    if (alpha >= 255) {
        for (int row = 0; row < NCG_STRIP; row++) {
            int px = s->x0 - row;
            if (px < x || px >= x + w) continue;
            size_t off = (size_t)row * NCG_H + (size_t)iy0;
            memset(sr + off, c.r, len);
            memset(sg + off, c.g, len);
            memset(sb + off, c.b, len);
        }
    } else {
        int a = alpha > 256 ? 256 : alpha;
        int inv = 256 - a;
        for (int row = 0; row < NCG_STRIP; row++) {
            int px = s->x0 - row;
            if (px < x || px >= x + w) continue;
            size_t base = (size_t)row * NCG_H;
            for (int py = iy0; py < iy1; py++) {
                size_t idx = base + (size_t)py;
                sr[idx] = (uint8_t)((sr[idx] * inv + c.r * a) >> 8);
                sg[idx] = (uint8_t)((sg[idx] * inv + c.g * a) >> 8);
                sb[idx] = (uint8_t)((sb[idx] * inv + c.b * a) >> 8);
            }
        }
    }
}

static const uint8_t *hle_decode_a8_col(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    const ncg_g_a8_t *m,
    int col,
    uint8_t *scratch_col
) {
    if (!m || col < 0 || col >= m->w || m->h <= 0 || m->h > 480 || m->px == 0) return NULL;
    int h = m->h;
    if (m->fmt == 0) { /* NCG_FMT_RAW */
        return (const uint8_t *)guest_to_host(ctx, worker, m->px + (uint32_t)(col * h), (size_t)h);
    }
    if (m->fmt == 2) { /* NCG_FMT_N4 */
        int stride = (h + 1) >> 1;
        const uint8_t *src = (const uint8_t *)guest_to_host(ctx, worker, m->px + (uint32_t)(col * stride), (size_t)stride);
        if (!src) return NULL;
        int y = 0;
        for (int i = 0; i < stride && y < h; i++) {
            uint8_t byte = src[i];
            scratch_col[y++] = (uint8_t)((byte >> 4) * 17u);
            if (y < h) scratch_col[y++] = (uint8_t)((byte & 0xFu) * 17u);
        }
        return scratch_col;
    }
    if (m->fmt == 1) { /* NCG_FMT_Z8 */
        int num_anchors = (m->w + 7) >> 3;
        const uint8_t *base = (const uint8_t *)guest_to_host(ctx, worker, m->px, (size_t)(num_anchors * 2 + 1));
        if (!base) return NULL;
        uint16_t off = read_u16_le(base + (col >> 3) * 2);
        int skip_cols = col & 7;
        const uint8_t *p = base + off;
        /* Verify initial token pointer is in guest memory */
        if (!guest_to_host(ctx, worker, m->px + off, 1)) return NULL;
        for (int c = 0; c <= skip_cols; c++) {
            int y = 0;
            while (y < h) {
                uint8_t tok = *p++;
                if (tok < 0x80u) {
                    int cnt = (int)tok + 1;
                    if (y + cnt > h) cnt = h - y;
                    if (c == skip_cols) memset(scratch_col + y, 0, (size_t)cnt);
                    y += cnt;
                } else if (tok < 0xC0u) {
                    int cnt = (int)(tok - 0x80u) + 1;
                    if (y + cnt > h) cnt = h - y;
                    if (c == skip_cols) memset(scratch_col + y, 255, (size_t)cnt);
                    y += cnt;
                } else {
                    int cnt = (int)(tok - 0xC0u) + 1;
                    int copy_n = (y + cnt > h) ? (h - y) : cnt;
                    if (c == skip_cols) memcpy(scratch_col + y, p, (size_t)copy_n);
                    p += cnt;
                    y += copy_n;
                }
            }
        }
        return scratch_col;
    }
    return NULL;
}

static const uint8_t *hle_decode_z8_seq(
    const uint8_t **io_p,
    const uint8_t *z8_end,
    int h,
    uint8_t *scratch_col,
    bool write_out
) {
    const uint8_t *p = *io_p;
    int y = 0;
    while (y < h) {
        if (p >= z8_end) return NULL;
        uint8_t tok = *p++;
        if (tok < 0x80u) {
            int cnt = (int)tok + 1;
            if (y + cnt > h) cnt = h - y;
            if (write_out) memset(scratch_col + y, 0, (size_t)cnt);
            y += cnt;
        } else if (tok < 0xC0u) {
            int cnt = (int)(tok - 0x80u) + 1;
            if (y + cnt > h) cnt = h - y;
            if (write_out) memset(scratch_col + y, 255, (size_t)cnt);
            y += cnt;
        } else {
            int cnt = (int)(tok - 0xC0u) + 1;
            if ((size_t)(z8_end - p) < (size_t)cnt) return NULL;
            int copy_n = (y + cnt > h) ? (h - y) : cnt;
            if (write_out) memcpy(scratch_col + y, p, (size_t)copy_n);
            p += cnt;
            y += copy_n;
        }
    }
    *io_p = p;
    return scratch_col;
}

static void hle_mask_common(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    uint32_t a8_addr,
    int32_t x,
    int32_t y,
    uint32_t rgb_word,
    int32_t alpha,
    int32_t wx0,
    int32_t wx1,
    bool is_glow
) {
    if (alpha <= 0 || wx0 >= wx1) return;
    const ncg_g_a8_t *m = (const ncg_g_a8_t *)guest_to_host(ctx, worker, a8_addr, sizeof(ncg_g_a8_t));
    if (!m || m->w <= 0 || m->h <= 0 || m->px == 0) return;

    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    int sx_lo = s->x0 - NCG_STRIP + 1;
    int sx_hi = s->x0 + 1;
    int cx0 = x > wx0 ? x : wx0;
    if (sx_lo > cx0) cx0 = sx_lo;
    int cx1 = (x + m->w) < wx1 ? (x + m->w) : wx1;
    if (sx_hi < cx1) cx1 = sx_hi;
    if (cx0 >= cx1) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int cy0 = y > y0 ? y : y0;
    int cy1 = (y + m->h) < y1 ? (y + m->h) : y1;
    if (cy0 >= cy1) return;

    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);
    int a_gain = alpha >= 255 ? 256 : alpha;
    uint8_t col_buf[480];

    const uint8_t *z8_base = NULL;
    const uint8_t *z8_end = NULL;
    const uint8_t *z8_p = NULL;
    int z8_anchor = -1;
    int z8_next_col = -1;
    if (m->fmt == 1) {
        if (m->h > 480) return;
        int num_anchors = (m->w + 7) >> 3;
        size_t avail = 0;
        z8_base = (const uint8_t *)guest_to_host_avail(ctx, worker, m->px, &avail);
        if (!z8_base || avail < (size_t)num_anchors * 2u + 1u) return;
        z8_end = z8_base + avail;
    }

    for (int px = cx0; px < cx1; px++) {
        int row = s->x0 - px;
        int col = px - x;
        const uint8_t *col_px = NULL;
        if (m->fmt == 1) {
            int anchor = col >> 3;
            if (anchor == z8_anchor && col == z8_next_col && z8_p != NULL) {
                col_px = hle_decode_z8_seq(&z8_p, z8_end, m->h, col_buf, true);
                z8_next_col = col_px ? (col + 1) : -1;
            } else {
                uint16_t off = read_u16_le(z8_base + anchor * 2);
                if (off >= (size_t)(z8_end - z8_base)) {
                    z8_anchor = -1;
                    z8_next_col = -1;
                    z8_p = NULL;
                    continue;
                }
                const uint8_t *p = z8_base + off;
                int skip_cols = col & 7;
                bool ok = true;
                for (int sc = 0; sc < skip_cols; sc++) {
                    if (!hle_decode_z8_seq(&p, z8_end, m->h, col_buf, false)) {
                        ok = false;
                        break;
                    }
                }
                if (ok) {
                    col_px = hle_decode_z8_seq(&p, z8_end, m->h, col_buf, true);
                }
                if (col_px) {
                    z8_anchor = anchor;
                    z8_next_col = col + 1;
                    z8_p = p;
                } else {
                    z8_anchor = -1;
                    z8_next_col = -1;
                    z8_p = NULL;
                }
            }
        } else {
            col_px = hle_decode_a8_col(ctx, worker, m, col, col_buf);
        }
        if (!col_px) continue;

        size_t base = (size_t)row * NCG_H + (size_t)cy0;
        const uint8_t *src_col = col_px + (cy0 - y);
        int span = cy1 - cy0;
        if (is_glow) {
            for (int k = 0; k < span; k++) {
                uint8_t mv = src_col[k];
                if (mv == 0) continue;
                int eff = (a_gain == 256) ? (int)mv : (((int)mv * a_gain) >> 8);
                if (eff > 0) {
                    glow_pixel(sr, sg, sb, (int)(base + (size_t)k), c, eff);
                }
            }
        } else if (a_gain >= 256) {
            for (int k = 0; k < span; k++) {
                uint8_t mv = src_col[k];
                if (mv == 0) continue;
                size_t idx = base + (size_t)k;
                if (mv == 255) {
                    sr[idx] = c.r; sg[idx] = c.g; sb[idx] = c.b;
                } else {
                    int eff = (int)mv;
                    int inv = 256 - eff;
                    sr[idx] = (uint8_t)((sr[idx] * inv + c.r * eff) >> 8);
                    sg[idx] = (uint8_t)((sg[idx] * inv + c.g * eff) >> 8);
                    sb[idx] = (uint8_t)((sb[idx] * inv + c.b * eff) >> 8);
                }
            }
        } else {
            for (int k = 0; k < span; k++) {
                uint8_t mv = src_col[k];
                if (mv == 0) continue;
                int eff = ((int)mv * a_gain) >> 8;
                if (eff <= 0) continue;
                size_t idx = base + (size_t)k;
                int inv = 256 - eff;
                sr[idx] = (uint8_t)((sr[idx] * inv + c.r * eff) >> 8);
                sg[idx] = (uint8_t)((sg[idx] * inv + c.g * eff) >> 8);
                sb[idx] = (uint8_t)((sb[idx] * inv + c.b * eff) >> 8);
            }
        }
    }
}

static inline float eval_round_rect_sdf(float dx, float dy, float rad) {
    if (dx <= 0.0f && dy <= 0.0f) {
        return (dx > dy ? dx : dy) - rad;
    }
    if (dx <= 0.0f) {
        return dy - rad;
    }
    if (dy <= 0.0f) {
        return dx - rad;
    }
    return sqrtf(dx * dx + dy * dy) - rad;
}

static void hle_round_rect_common(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    float rx,
    float ry,
    float rw,
    float rh,
    float rad,
    float stroke,
    bool is_frame,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (alpha <= 0 || rw <= 0.0f || rh <= 0.0f) return;
    if (is_frame && stroke <= 0.0f) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    float sx_lo = (float)(s->x0 - NCG_STRIP + 1);
    float sx_hi = (float)(s->x0 + 1);
    if (rx + rw <= sx_lo - 1.0f || rx >= sx_hi + 1.0f) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int iy0 = (int)floorf(ry - 1.0f);
    int iy1 = (int)ceilf(ry + rh + 1.0f);
    if (iy0 < y0) iy0 = y0;
    if (iy1 > y1) iy1 = y1;
    if (iy0 >= iy1) return;

    float max_rad = 0.5f * (rw < rh ? rw : rh);
    if (rad > max_rad) rad = max_rad;
    if (rad < 0.0f) rad = 0.0f;
    float cx = rx + rw * 0.5f;
    float cy = ry + rh * 0.5f;
    float bx = rw * 0.5f - rad;
    float by = rh * 0.5f - rad;
    if (is_frame && stroke >= max_rad) is_frame = false;

    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);
    int clamped_alpha = alpha > 255 ? 255 : alpha;
    float fa = (float)clamped_alpha;

    int solid_y0 = iy1, solid_y1 = iy0;
    if (!is_frame) {
        solid_y0 = (int)ceilf(ry + 0.001f);
        solid_y1 = (int)floorf(ry + rh - 1.001f) + 1;
        if (solid_y0 < iy0) solid_y0 = iy0;
        if (solid_y1 > iy1) solid_y1 = iy1;
    }

    int hole_y0 = iy1, hole_y1 = iy0;
    if (is_frame) {
        hole_y0 = (int)ceilf(ry + stroke + 0.001f);
        hole_y1 = (int)floorf(ry + rh - stroke - 1.001f) + 1;
        if (hole_y0 < iy0) hole_y0 = iy0;
        if (hole_y1 > iy1) hole_y1 = iy1;
    }

    for (int row = 0; row < NCG_STRIP; row++) {
        int x = s->x0 - row;
        float px = (float)x + 0.5f;
        if (px < rx - 1.0f || px > rx + rw + 1.0f) continue;
        float dx = fabsf(px - cx) - bx;
        size_t base = (size_t)row * NCG_H;

        if (!is_frame && dx <= 0.0f && (dx - rad) <= -0.5f && solid_y0 < solid_y1) {
            for (int y = iy0; y < solid_y0; y++) {
                float dy = fabsf(((float)y + 0.5f) - cy) - by;
                float d = eval_round_rect_sdf(dx, dy, rad);
                float cov = 0.5f - d;
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
            }
            size_t span = (size_t)(solid_y1 - solid_y0);
            if (clamped_alpha >= 255) {
                memset(sr + base + (size_t)solid_y0, c.r, span);
                memset(sg + base + (size_t)solid_y0, c.g, span);
                memset(sb + base + (size_t)solid_y0, c.b, span);
            } else {
                int inv = 256 - clamped_alpha;
                for (int y = solid_y0; y < solid_y1; y++) {
                    size_t idx = base + (size_t)y;
                    sr[idx] = (uint8_t)((sr[idx] * inv + c.r * clamped_alpha) >> 8);
                    sg[idx] = (uint8_t)((sg[idx] * inv + c.g * clamped_alpha) >> 8);
                    sb[idx] = (uint8_t)((sb[idx] * inv + c.b * clamped_alpha) >> 8);
                }
            }
            for (int y = solid_y1; y < iy1; y++) {
                float dy = fabsf(((float)y + 0.5f) - cy) - by;
                float d = eval_round_rect_sdf(dx, dy, rad);
                float cov = 0.5f - d;
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
            }
            continue;
        }

        if (is_frame && dx <= 0.0f && (dx - rad) < -(stroke + 0.501f) && hole_y0 < hole_y1) {
            for (int y = iy0; y < hole_y0; y++) {
                float dy = fabsf(((float)y + 0.5f) - cy) - by;
                float d = eval_round_rect_sdf(dx, dy, rad);
                float cov = fminf(0.5f - d, d + stroke + 0.5f);
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
            }
            for (int y = hole_y1; y < iy1; y++) {
                float dy = fabsf(((float)y + 0.5f) - cy) - by;
                float d = eval_round_rect_sdf(dx, dy, rad);
                float cov = fminf(0.5f - d, d + stroke + 0.5f);
                if (cov <= 0.0f) continue;
                if (cov > 1.0f) cov = 1.0f;
                blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
            }
            continue;
        }

        for (int y = iy0; y < iy1; y++) {
            float dy = fabsf(((float)y + 0.5f) - cy) - by;
            float d = eval_round_rect_sdf(dx, dy, rad);
            float cov = is_frame
                ? fminf(0.5f - d, d + stroke + 0.5f)
                : (0.5f - d);
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            int a = (int)(cov * fa + 0.5f);
            blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, a);
        }
    }
}

static void hle_line(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    float x0,
    float y_0,
    float x1,
    float y_1,
    float width,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (alpha <= 0 || width <= 0.0f) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    float fa = (float)(alpha > 255 ? 255 : alpha);
    if (width < 1.0f) {
        fa *= width;
        width = 1.0f;
    }
    float halfw = width * 0.5f;
    float minx = (x0 < x1 ? x0 : x1) - halfw - 1.5f;
    float maxx = (x0 > x1 ? x0 : x1) + halfw + 1.5f;
    if (maxx < (float)(s->x0 - NCG_STRIP + 1) || minx > (float)(s->x0 + 1)) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int iy0 = (int)floorf((y_0 < y_1 ? y_0 : y_1) - halfw - 1.5f);
    int iy1 = (int)ceilf((y_0 > y_1 ? y_0 : y_1) + halfw + 1.5f);
    if (iy0 < y0) iy0 = y0;
    if (iy1 > y1) iy1 = y1;
    if (iy0 >= iy1) return;

    float vx = x1 - x0, vy = y_1 - y_0;
    float len2 = vx * vx + vy * vy;
    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);

    for (int row = 0; row < NCG_STRIP; row++) {
        int x = s->x0 - row;
        float px = (float)x + 0.5f;
        if (px < minx || px > maxx) continue;
        size_t base = (size_t)row * NCG_H;
        for (int y = iy0; y < iy1; y++) {
            float py = (float)y + 0.5f;
            float t = len2 > 1e-6f ? ((px - x0) * vx + (py - y_0) * vy) / len2 : 0.0f;
            if (t < 0.0f) t = 0.0f;
            if (t > 1.0f) t = 1.0f;
            float dx = px - (x0 + t * vx);
            float dy = py - (y_0 + t * vy);
            float cov = halfw + 0.5f - sqrtf(dx * dx + dy * dy);
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
        }
    }
}

static void hle_arc(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    float cx,
    float cy,
    float r,
    float width,
    float a0,
    float a1,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (alpha <= 0 || width <= 0.0f || r < 0.0f) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    float fa = (float)(alpha > 255 ? 255 : alpha);
    if (width < 1.0f) {
        fa *= width;
        width = 1.0f;
    }
    float halfw = width * 0.5f;
    float bound = r + halfw + 1.5f;
    if (cx + bound < (float)(s->x0 - NCG_STRIP + 1) || cx - bound > (float)(s->x0 + 1)) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int iy0 = (int)floorf(cy - bound);
    int iy1 = (int)ceilf(cy + bound);
    if (iy0 < y0) iy0 = y0;
    if (iy1 > y1) iy1 = y1;
    if (iy0 >= iy1) return;

    if (a1 < a0) {
        float tmp = a0; a0 = a1; a1 = tmp;
    }
    float span = a1 - a0;
    bool full_circle = (span >= 1.0f);
    if (!full_circle && span <= 1e-6f) return;

    const float two_pi = 6.28318530718f;
    const float inv_two_pi = 0.15915494309f;
    float a0_norm = a0 - floorf(a0);
    float cap0x = cx + r * sinf(a0 * two_pi);
    float cap0y = cy - r * cosf(a0 * two_pi);
    float cap1x = cx + r * sinf(a1 * two_pi);
    float cap1y = cy - r * cosf(a1 * two_pi);
    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);

    for (int row = 0; row < NCG_STRIP; row++) {
        int x = s->x0 - row;
        float px = (float)x + 0.5f;
        if (px < cx - bound || px > cx + bound) continue;
        float dx = px - cx;
        size_t base = (size_t)row * NCG_H;
        for (int y = iy0; y < iy1; y++) {
            float py = (float)y + 0.5f;
            float dy = py - cy;
            float dist = sqrtf(dx * dx + dy * dy);
            float d;
            if (full_circle) {
                d = fabsf(dist - r) - halfw;
            } else {
                float ang = atan2f(dx, -dy) * inv_two_pi;
                if (ang < 0.0f) ang += 1.0f;
                float rel = ang - a0_norm;
                if (rel < 0.0f) rel += 1.0f;
                if (rel <= span) {
                    d = fabsf(dist - r) - halfw;
                } else {
                    float d0 = (px - cap0x) * (px - cap0x) + (py - cap0y) * (py - cap0y);
                    float d1 = (px - cap1x) * (px - cap1x) + (py - cap1y) * (py - cap1y);
                    d = sqrtf(d0 < d1 ? d0 : d1) - halfw;
                }
            }
            float cov = 0.5f - d;
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
        }
    }
}

static void hle_image(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    uint32_t img_addr,
    int32_t x,
    int32_t y,
    int32_t alpha
) {
    if (alpha <= 0) return;
    const ncg_g_image_t *img = (const ncg_g_image_t *)guest_to_host(ctx, worker, img_addr, sizeof(ncg_g_image_t));
    if (!img || img->w <= 0 || img->h <= 0 || img->px == 0) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    int sx_lo = s->x0 - NCG_STRIP + 1;
    int sx_hi = s->x0 + 1;
    int cx0 = x > sx_lo ? x : sx_lo;
    int cx1 = (x + img->w) < sx_hi ? (x + img->w) : sx_hi;
    if (cx0 >= cx1) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int cy0 = y > y0 ? y : y0;
    int cy1 = (y + img->h) < y1 ? (y + img->h) : y1;
    if (cy0 >= cy1) return;

    int gain = alpha >= 255 ? 256 : alpha;
    int ih = img->h;
    size_t npx = (size_t)img->w * (size_t)ih;

    if (img->fmt == 0 || img->fmt == 1) { /* RGB565 or RGB565_A8 */
        const uint16_t *px16 = (const uint16_t *)guest_to_host(ctx, worker, img->px, npx * 2u);
        if (!px16) return;
        const uint8_t *a8 = (img->fmt == 1 && img->a)
            ? (const uint8_t *)guest_to_host(ctx, worker, img->a, npx)
            : NULL;
        for (int px = cx0; px < cx1; px++) {
            int row = s->x0 - px;
            int col = px - x;
            const uint16_t *col16 = px16 + (size_t)col * (size_t)ih;
            const uint8_t *cola = a8 ? (a8 + (size_t)col * (size_t)ih) : NULL;
            size_t base = (size_t)row * NCG_H;
            for (int py = cy0; py < cy1; py++) {
                int sy = py - y;
                uint16_t v = col16[sy];
                ncg_g_rgb_t c = {
                    (uint8_t)(((v >> 11) & 0x1Fu) * 255u / 31u),
                    (uint8_t)(((v >> 5) & 0x3Fu) * 255u / 63u),
                    (uint8_t)((v & 0x1Fu) * 255u / 31u)
                };
                int eff = cola ? (((int)cola[sy] * gain) >> 8) : gain;
                if (eff <= 0) continue;
                size_t idx = base + (size_t)py;
                if (eff >= 255 && (!cola || cola[sy] == 255)) {
                    sr[idx] = c.r; sg[idx] = c.g; sb[idx] = c.b;
                } else {
                    int inv = 256 - eff;
                    sr[idx] = (uint8_t)((sr[idx] * inv + c.r * eff) >> 8);
                    sg[idx] = (uint8_t)((sg[idx] * inv + c.g * eff) >> 8);
                    sb[idx] = (uint8_t)((sb[idx] * inv + c.b * eff) >> 8);
                }
            }
        }
    } else if (img->fmt == 2 && img->pal) { /* PAL8 */
        const uint8_t *idx8 = (const uint8_t *)guest_to_host(ctx, worker, img->px, npx);
        const ncg_g_rgb_t *pal = (const ncg_g_rgb_t *)guest_to_host(ctx, worker, img->pal, 256u * sizeof(ncg_g_rgb_t));
        if (!idx8 || !pal) return;
        for (int px = cx0; px < cx1; px++) {
            int row = s->x0 - px;
            int col = px - x;
            const uint8_t *col_idx = idx8 + (size_t)col * (size_t)ih;
            size_t base = (size_t)row * NCG_H;
            for (int py = cy0; py < cy1; py++) {
                ncg_g_rgb_t c = pal[col_idx[py - y]];
                size_t idx = base + (size_t)py;
                if (gain >= 256) {
                    sr[idx] = c.r; sg[idx] = c.g; sb[idx] = c.b;
                } else {
                    int inv = 256 - gain;
                    sr[idx] = (uint8_t)((sr[idx] * inv + c.r * gain) >> 8);
                    sg[idx] = (uint8_t)((sg[idx] * inv + c.g * gain) >> 8);
                    sb[idx] = (uint8_t)((sb[idx] * inv + c.b * gain) >> 8);
                }
            }
        }
    }
}

static void hle_text_draw(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    uint32_t text_addr,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (alpha <= 0) return;
    const ncg_g_text_t *t = (const ncg_g_text_t *)guest_to_host(ctx, worker, text_addr, sizeof(ncg_g_text_t));
    if (!t || t->count <= 0) return;
    const ncg_g_strip_t *s = (const ncg_g_strip_t *)guest_to_host(ctx, worker, strip_addr, sizeof(ncg_g_strip_t));
    if (!s) return;

    int sx_lo = s->x0 - NCG_STRIP + 1;
    int sx_hi = s->x0 + 1;
    if (t->x1 < sx_lo || t->x0 >= sx_hi || t->y1 <= s->y0 || t->y0 >= s->y1) return;

    int cnt = t->count > 24 ? 24 : t->count;
    for (int i = 0; i < cnt; i++) {
        int gx = t->x[i];
        if (gx >= sx_hi || gx + t->m[i].w <= sx_lo) continue;
        int gy = t->y[i];
        if (gy >= s->y1 || gy + t->m[i].h <= s->y0) continue;
        uint32_t glyph_a8_addr = text_addr + (uint32_t)(i * (int)sizeof(ncg_g_a8_t));
        hle_mask_common(ctx, worker, strip_addr, glyph_a8_addr, gx, gy, rgb_word, alpha, 0, NCG_W, false);
    }
}

static void hle_poly(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    uint32_t pts_addr,
    int32_t n,
    uint32_t rgb_word,
    int32_t alpha
) {
    if (alpha <= 0 || n < 3 || n > 8) return;
    const ncg_g_pt_t *pts = (const ncg_g_pt_t *)guest_to_host(ctx, worker, pts_addr, (size_t)n * sizeof(ncg_g_pt_t));
    if (!pts) return;
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;

    float minx = pts[0].x, maxx = pts[0].x;
    float miny = pts[0].y, maxy = pts[0].y;
    for (int i = 1; i < n; i++) {
        if (pts[i].x < minx) minx = pts[i].x;
        if (pts[i].x > maxx) maxx = pts[i].x;
        if (pts[i].y < miny) miny = pts[i].y;
        if (pts[i].y > maxy) maxy = pts[i].y;
    }
    if (maxx < (float)(s->x0 - NCG_STRIP + 1) - 1.0f || minx > (float)(s->x0 + 1) + 1.0f) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    int iy0 = (int)floorf(miny - 1.0f);
    int iy1 = (int)ceilf(maxy + 1.0f);
    if (iy0 < y0) iy0 = y0;
    if (iy1 > y1) iy1 = y1;
    if (iy0 >= iy1) return;

    float area2 = 0.0f;
    for (int i = 0; i < n; i++) {
        int j = (i + 1 < n) ? (i + 1) : 0;
        area2 += pts[i].x * pts[j].y - pts[j].x * pts[i].y;
    }
    if (fabsf(area2) < 1e-5f) return;
    float sign = (area2 > 0.0f) ? 1.0f : -1.0f;

    float nx[8], ny[8];
    for (int i = 0; i < n; i++) {
        int j = (i + 1 < n) ? (i + 1) : 0;
        float ex = pts[j].x - pts[i].x;
        float ey = pts[j].y - pts[i].y;
        float len = sqrtf(ex * ex + ey * ey);
        if (len < 1e-6f) {
            nx[i] = 0.0f;
            ny[i] = 0.0f;
        } else {
            float inv = sign / len;
            /* Outward normal for CCW polygon in screen coords (Y down): (ey, -ex) * sign */
            nx[i] = ey * inv;
            ny[i] = -ex * inv;
        }
    }

    ncg_g_rgb_t c = unpack_rgb_word(rgb_word);
    float fa = (float)(alpha > 255 ? 255 : alpha);

    for (int row = 0; row < NCG_STRIP; row++) {
        int x = s->x0 - row;
        float px = (float)x + 0.5f;
        if (px < minx - 1.0f || px > maxx + 1.0f) continue;
        size_t base = (size_t)row * NCG_H;
        for (int y = iy0; y < iy1; y++) {
            float py = (float)y + 0.5f;
            float maxd = -1e9f;
            for (int i = 0; i < n; i++) {
                float d = (px - pts[i].x) * nx[i] + (py - pts[i].y) * ny[i];
                if (d > maxd) maxd = d;
            }
            float cov = 0.5f - maxd;
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blend_pixel(sr, sg, sb, (int)(base + (size_t)y), c, (int)(cov * fa + 0.5f));
        }
    }
}

static uint32_t decode_utf8_next(const char **p) {
    const uint8_t *s = (const uint8_t *)(*p);
    uint8_t c0 = s[0];
    if (c0 < 0x80u) {
        *p += 1;
        return c0;
    }
    if ((c0 & 0xE0u) == 0xC0u && (s[1] & 0xC0u) == 0x80u) {
        *p += 2;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)(s[1] & 0x3Fu);
    }
    if ((c0 & 0xF0u) == 0xE0u && (s[1] & 0xC0u) == 0x80u && (s[2] & 0xC0u) == 0x80u) {
        *p += 3;
        return ((uint32_t)(c0 & 0x0Fu) << 12) | ((uint32_t)(s[1] & 0x3Fu) << 6) | (uint32_t)(s[2] & 0x3Fu);
    }
    if ((c0 & 0xF8u) == 0xF0u && (s[1] & 0xC0u) == 0x80u && (s[2] & 0xC0u) == 0x80u && (s[3] & 0xC0u) == 0x80u) {
        *p += 4;
        return ((uint32_t)(c0 & 0x07u) << 18) | ((uint32_t)(s[1] & 0x3Fu) << 12) | ((uint32_t)(s[2] & 0x3Fu) << 6) | (uint32_t)(s[3] & 0x3Fu);
    }
    *p += 1;
    return 0xFFFDu;
}

static const ncg_g_glyph_t *find_glyph(const ncg_g_glyph_t *glyphs, int count, uint32_t code) {
    int lo = 0, hi = count - 1;
    while (lo <= hi) {
        int mid = lo + ((hi - lo) >> 1);
        uint32_t gc = glyphs[mid].code;
        if (gc == code) return &glyphs[mid];
        if (gc < code) lo = mid + 1;
        else hi = mid - 1;
    }
    return NULL;
}

static uint32_t hle_text_set_long(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t t_addr,
    int32_t cap,
    uint32_t f_addr,
    uint32_t utf8_addr,
    int32_t x,
    int32_t baseline,
    int32_t align
) {
    if (cap <= 0 || t_addr == 0) return 0;
    if (cap > 16) cap = 16;
    ncg_g_text_t *chunks = (ncg_g_text_t *)guest_to_host(ctx, worker, t_addr, (size_t)cap * sizeof(ncg_g_text_t));
    if (!chunks) return 0;
    for (int i = 0; i < cap; i++) {
        memset(&chunks[i], 0, sizeof(ncg_g_text_t));
    }

    const ncg_g_font_t *f = (const ncg_g_font_t *)guest_to_host(ctx, worker, f_addr, sizeof(ncg_g_font_t));
    if (!f || f->count <= 0 || f->glyphs == 0 || f->px == 0 || utf8_addr == 0) return 0;
    const ncg_g_glyph_t *glyphs = (const ncg_g_glyph_t *)guest_to_host(ctx, worker, f->glyphs, (size_t)f->count * sizeof(ncg_g_glyph_t));
    if (!glyphs) return 0;

    char utf8[512];
    copy_guest_cstr(ctx, worker, utf8_addr, utf8, sizeof(utf8));
    if (utf8[0] == '\0') return 0;

    const ncg_g_glyph_t *found[384];
    int n_found = 0;
    int32_t total_adv16 = 0;
    const char *p = utf8;
    int max_glyphs = cap * 24;
    if (max_glyphs > 384) max_glyphs = 384;
    while (*p != '\0' && n_found < max_glyphs) {
        uint32_t cp = decode_utf8_next(&p);
        const ncg_g_glyph_t *g = find_glyph(glyphs, f->count, cp);
        if (!g) continue;
        found[n_found++] = g;
        total_adv16 += g->advance;
    }
    if (n_found == 0) return 0;

    int32_t total_w = (total_adv16 + 8) >> 4;
    int32_t start_x = x;
    if (align == 1) start_x = x - (total_w >> 1);
    else if (align == 2) start_x = x - total_w;

    int32_t pen16 = 0;
    int used = 0;
    for (int i = 0; i < n_found; ) {
        ncg_g_text_t *dst = &chunks[used];
        int cnt = 0;
        int16_t bx0 = 32767, bx1 = -32768, by0 = 32767, by1 = -32768;
        while (i < n_found && cnt < 24) {
            const ncg_g_glyph_t *g = found[i++];
            int32_t gx = start_x + ((pen16 + 8) >> 4) + g->dx;
            int32_t gy = baseline + g->dy;
            pen16 += g->advance;
            if (g->w <= 0 || g->h <= 0) {
                continue;
            }
            dst->m[cnt].px = f->px + g->offset;
            dst->m[cnt].w = g->w;
            dst->m[cnt].h = g->h;
            dst->m[cnt].fmt = f->fmt;
            dst->x[cnt] = (int16_t)gx;
            dst->y[cnt] = (int16_t)gy;
            if (gx < bx0) bx0 = (int16_t)gx;
            if (gx + g->w > bx1) bx1 = (int16_t)(gx + g->w);
            if (gy < by0) by0 = (int16_t)gy;
            if (gy + g->h > by1) by1 = (int16_t)(gy + g->h);
            cnt++;
        }
        if (cnt > 0) {
            dst->count = (int16_t)cnt;
            if (bx0 <= bx1 && by0 <= by1) {
                dst->x0 = bx0; dst->x1 = bx1; dst->y0 = by0; dst->y1 = by1;
            }
            used++;
        }
    }
    return (uint32_t)used;
}

static void hle_field(
    const NCTSimContext *ctx,
    const WorkerVM *worker,
    uint32_t strip_addr,
    uint32_t right_addr,
    uint32_t left_addr
) {
    const ncg_g_strip_t *s = NULL;
    uint8_t *sr = NULL, *sg = NULL, *sb = NULL;
    if (!get_strip_planes(ctx, worker, strip_addr, &s, &sr, &sg, &sb)) return;
    const ncg_g_field_col_t *rc = (const ncg_g_field_col_t *)guest_to_host(ctx, worker, right_addr, sizeof(ncg_g_field_col_t));
    const ncg_g_field_col_t *lc = (const ncg_g_field_col_t *)guest_to_host(ctx, worker, left_addr, sizeof(ncg_g_field_col_t));
    if (!rc || !lc) return;

    int y0 = s->y0 < 0 ? 0 : s->y0;
    int y1 = s->y1 > NCG_H ? NCG_H : s->y1;
    if (y0 >= y1) return;

    for (int row = 0; row < NCG_STRIP; row++) {
        /* right is at x0 (row=0), left is at x0-8 (row=8) */
        int wx = row; /* 0..7 */
        int wx_inv = 8 - wx;
        size_t base = (size_t)row * NCG_H;
        for (int y = y0; y < y1; y++) {
            int gy = y >> 3;
            int wy = y & 7;
            int wy_inv = 8 - wy;
            int r00 = rc->r[gy], r10 = lc->r[gy], r01 = rc->r[gy + 1], r11 = lc->r[gy + 1];
            int g00 = rc->g[gy], g10 = lc->g[gy], g01 = rc->g[gy + 1], g11 = lc->g[gy + 1];
            int b00 = rc->b[gy], b10 = lc->b[gy], b01 = rc->b[gy + 1], b11 = lc->b[gy + 1];
            int vr = ((r00 * wx_inv + r10 * wx) * wy_inv + (r01 * wx_inv + r11 * wx) * wy) >> 9;
            int vg = ((g00 * wx_inv + g10 * wx) * wy_inv + (g01 * wx_inv + g11 * wx) * wy) >> 9;
            int vb = ((b00 * wx_inv + b10 * wx) * wy_inv + (b01 * wx_inv + b11 * wx) * wy) >> 9;
            sr[base + (size_t)y] = (uint8_t)(vr < 0 ? 0 : (vr > 255 ? 255 : vr));
            sg[base + (size_t)y] = (uint8_t)(vg < 0 ? 0 : (vg > 255 ? 255 : vg));
            sb[base + (size_t)y] = (uint8_t)(vb < 0 ? 0 : (vb > 255 ? 255 : vb));
        }
    }
}

/* ============================================================================
 * Unicorn Host API Trampoline Hook (scoped strictly to [GUEST_STUB_BASE, +0x1000))
 * ============================================================================ */

static void stub_code_hook(uc_engine *uc, uint64_t address, uint32_t size, void *user_data) {
    (void)size;
    WorkerVM *worker = (WorkerVM *)user_data;
    NCTSimContext *ctx = worker->owner;

    uint32_t off = (uint32_t)(address - GUEST_STUB_BASE);
    if (off >= STUB_COUNT * 4u || (off & 3u) != 0) {
        return; /* Either the BX LR at +2, the each stub at 0x800, or return sentinel */
    }

    uint32_t stub_id = off >> 2;
    uint32_t r0 = 0, r1 = 0, r2 = 0, r3 = 0, sp = 0;
    uint32_t fbits[6] = {0};

    if (stub_id == STUB_HLE_DIRTY_ALL || stub_id == STUB_HLE_FILL || stub_id == STUB_HLE_FILL_ROWS) {
        int regs2[2] = { UC_ARM_REG_R0, UC_ARM_REG_R1 };
        void *ptrs2[2] = { &r0, &r1 };
        ctx->uc_api.reg_read_batch(uc, regs2, ptrs2, 2);
    } else if (stub_id == STUB_HLE_FIELD) {
        int regs3[3] = { UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2 };
        void *ptrs3[3] = { &r0, &r1, &r2 };
        ctx->uc_api.reg_read_batch(uc, regs3, ptrs3, 3);
    } else if (stub_id == STUB_HLE_TEXT_DRAW) {
        int regs4[4] = { UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3 };
        void *ptrs4[4] = { &r0, &r1, &r2, &r3 };
        ctx->uc_api.reg_read_batch(uc, regs4, ptrs4, 4);
    } else if (stub_id == STUB_HLE_ROUND_RECT || stub_id == STUB_HLE_LINE) {
        int regs8[8] = {
            UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2,
            UC_ARM_REG_S0, UC_ARM_REG_S1, UC_ARM_REG_S2, UC_ARM_REG_S3, UC_ARM_REG_S4
        };
        void *ptrs8[8] = { &r0, &r1, &r2, &fbits[0], &fbits[1], &fbits[2], &fbits[3], &fbits[4] };
        ctx->uc_api.reg_read_batch(uc, regs8, ptrs8, 8);
    } else if (stub_id == STUB_HLE_ROUND_FRAME || stub_id == STUB_HLE_ARC) {
        int regs9[9] = {
            UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2,
            UC_ARM_REG_S0, UC_ARM_REG_S1, UC_ARM_REG_S2, UC_ARM_REG_S3, UC_ARM_REG_S4, UC_ARM_REG_S5
        };
        void *ptrs9[9] = { &r0, &r1, &r2, &fbits[0], &fbits[1], &fbits[2], &fbits[3], &fbits[4], &fbits[5] };
        ctx->uc_api.reg_read_batch(uc, regs9, ptrs9, 9);
    } else {
        int base_regs[5] = { UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3, UC_ARM_REG_SP };
        void *base_ptrs[5] = { &r0, &r1, &r2, &r3, &sp };
        ctx->uc_api.reg_read_batch(uc, base_regs, base_ptrs, 5);
    }

    uint32_t ret0 = 0;
    uint32_t ret1 = 0;
    bool write_r0 = true;
    bool write_r1 = false;

    switch (stub_id) {
        case STUB_ALLOC: {
            uint32_t sz = (r0 + 15u) & ~15u;
            if (sz == 0) sz = 16u;
            if (ctx->seg1_bump + sz <= ctx->seg1_limit) {
                ret0 = GUEST_SEG1_BASE + ctx->seg1_bump;
                memset(ctx->seg1_mem + ctx->seg1_bump, 0, sz);
                ctx->seg1_bump += sz;
            } else if (ctx->fast_bump + sz <= ctx->fast_limit) {
                ret0 = GUEST_FAST_BASE + ctx->fast_bump;
                memset(ctx->fast_mem + ctx->fast_bump, 0, sz);
                ctx->fast_bump += sz;
            } else {
                ret0 = 0;
            }
            break;
        }
        case STUB_ALLOC_FAST: {
            uint32_t sz = (r0 + 63u) & ~63u;
            if (sz == 0) sz = 64u;
            if (ctx->fast_bump + sz <= ctx->fast_limit) {
                ret0 = GUEST_FAST_BASE + ctx->fast_bump;
                memset(ctx->fast_mem + ctx->fast_bump, 0, sz);
                ctx->fast_bump += sz;
            } else if (ctx->seg1_bump + sz <= ctx->seg1_limit) {
                ret0 = GUEST_SEG1_BASE + ctx->seg1_bump;
                memset(ctx->seg1_mem + ctx->seg1_bump, 0, sz);
                ctx->seg1_bump += sz;
            } else {
                ret0 = 0;
            }
            break;
        }
        case STUB_NOW_US: {
            uint64_t us = monotonic_us();
            ret0 = (uint32_t)(us & 0xFFFFFFFFull);
            ret1 = (uint32_t)(us >> 32);
            write_r1 = true;
            break;
        }
        case STUB_LOAD: {
            char name[64];
            copy_guest_cstr(ctx, worker, r0, name, sizeof(name));
            uint8_t *buf = (uint8_t *)guest_to_host(ctx, worker, r1, r2);
            if (ctx->cb.on_load_file && buf && name[0]) {
                ret0 = (uint32_t)ctx->cb.on_load_file(ctx->cb.user_data, name, buf, r2);
            } else {
                ret0 = (uint32_t)-1;
            }
            break;
        }
        case STUB_SAVE: {
            char name[64];
            copy_guest_cstr(ctx, worker, r0, name, sizeof(name));
            const uint8_t *buf = (const uint8_t *)guest_to_host(ctx, worker, r1, r2);
            if (ctx->cb.on_save_file && buf && name[0]) {
                ret0 = (uint32_t)ctx->cb.on_save_file(ctx->cb.user_data, name, buf, r2);
            } else {
                ret0 = (uint32_t)-1;
            }
            break;
        }
        case STUB_LOG: {
            if (ctx->cb.on_log) {
                char msg[256];
                copy_guest_cstr(ctx, worker, r0, msg, sizeof(msg));
                ctx->cb.on_log(ctx->cb.user_data, msg);
            }
            break;
        }
        case STUB_SETTING_GET: {
            int32_t idx = (int32_t)r0;
            if (idx >= 0 && idx < ctx->info.setting_count) {
                ret0 = (uint32_t)ctx->setting_values[idx];
            } else {
                ret0 = 0;
            }
            break;
        }
        case STUB_SETTING_SET: {
            int32_t idx = (int32_t)r0;
            int32_t val = (int32_t)r1;
            if (idx >= 0 && idx < ctx->info.setting_count) {
                const NCTSimSettingMeta *sm = &ctx->info.settings[idx];
                if (sm->type == NCG_SET_BOOL) {
                    val = val ? 1 : 0;
                } else if (sm->type == NCG_SET_RANGE || sm->type == NCG_SET_CHOICE) {
                    if (val < sm->min_val) val = sm->min_val;
                    if (val > sm->max_val) val = sm->max_val;
                }
                ctx->setting_values[idx] = val;
                ctx->settings_dirty = true;
                ret0 = 1;
            } else {
                ret0 = 0;
            }
            break;
        }
        case STUB_FIRST_OPEN: {
            ret0 = ctx->first_open_flag ? 1u : 0u;
            break;
        }
        case STUB_LINE: {
            char utf8[256];
            copy_guest_cstr(ctx, worker, r0, utf8, sizeof(utf8));
            int32_t px = (int32_t)r1;
            ncg_g_line_t *out = (ncg_g_line_t *)guest_to_host(ctx, worker, r2, sizeof(ncg_g_line_t));
            if (out && out->px != 0 && out->size > 0 && ctx->cb.render_line) {
                uint8_t *px_buf = (uint8_t *)guest_to_host(ctx, worker, out->px, out->size);
                if (px_buf) {
                    int16_t w = 0, h = 0, base = 0;
                    bool missing = false;
                    bool ok = ctx->cb.render_line(
                        ctx->cb.user_data, utf8, px, out->max_w, px_buf, out->size, &w, &h, &base, &missing
                    );
                    out->w = w;
                    out->h = ok ? h : 0;
                    out->base = base;
                    out->missing = missing;
                    ret0 = ok ? 1u : 0u;
                } else {
                    out->w = 0;
                    out->h = 0;
                    ret0 = 0;
                }
            } else {
                if (out) { out->w = 0; out->h = 0; }
                ret0 = 0;
            }
            break;
        }
        case STUB_COVER: {
            int32_t w = (int32_t)r1;
            int32_t h = (int32_t)r2;
            if (w >= 1 && w <= 256 && h >= 1 && h <= 256) {
                uint16_t *px = (uint16_t *)guest_to_host(ctx, worker, r0, (size_t)w * (size_t)h * 2u);
                if (px) {
                    /* Synthesize vibrant column-major RGB565 album cover art */
                    float cx = (float)w * 0.5f;
                    float cy = (float)h * 0.5f;
                    float rad = (cx < cy ? cx : cy) * 0.72f;
                    for (int c = 0; c < w; c++) {
                        for (int r = 0; r < h; r++) {
                            float dx = (float)c - cx;
                            float dy = (float)r - cy;
                            float dist = sqrtf(dx * dx + dy * dy);
                            float u = (float)c / (float)w;
                            float v = (float)r / (float)h;
                            int rr = (int)(26.0f + 95.0f * u + 70.0f * (1.0f - v));
                            int gg = (int)(45.0f + 165.0f * (1.0f - u * 0.5f) * v);
                            int bb = (int)(85.0f + 150.0f * (0.5f + 0.5f * u));
                            if (fabsf(dist - rad) < 3.0f || dist < rad * 0.28f) {
                                rr = 101; gg = 230; bb = 202;
                            }
                            if (rr > 255) rr = 255;
                            if (gg > 255) gg = 255;
                            if (bb > 255) bb = 255;
                            uint16_t rgb565 = (uint16_t)(((rr & 0xF8) << 8) | ((gg & 0xFC) << 3) | (bb >> 3));
                            px[c * h + r] = rgb565;
                        }
                    }
                    ret0 = 1u;
                }
            }
            break;
        }
        case STUB_ACTION: {
            if (ctx->cb.on_action) {
                ctx->cb.on_action(ctx->cb.user_data, (int32_t)r0, (int32_t)r1);
            }
            break;
        }
        case STUB_ABOUT: {
            ret0 = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, about_text);
            break;
        }
        case STUB_SYS_GET: {
            char key[64];
            copy_guest_cstr(ctx, worker, r0, key, sizeof(key));
            int32_t *val = (int32_t *)guest_to_host(ctx, worker, r1, sizeof(int32_t));
            if (val) {
                if (strcmp(key, "power_unit") == 0) {
                    *val = 1; /* kW */
                    ret0 = 1;
                } else {
                    *val = 0;
                    ret0 = 0;
                }
            }
            break;
        }
        case STUB_PAGE: {
            ret0 = 0;
            break;
        }
        case STUB_UI_GO: {
            uint8_t target = (uint8_t)r0;
            if (target != ctx->current_page) {
                ctx->page_from = ctx->current_page;
                ctx->current_page = target;
                ctx->page_anim_t = 0.0f;
                ctx->settings_dirty = true;
            }
            ret0 = 1;
            break;
        }
        case STUB_TOAST: {
            if (ctx->cb.on_toast) {
                char title[128], detail[128];
                copy_guest_cstr(ctx, worker, r1, title, sizeof(title));
                copy_guest_cstr(ctx, worker, r2, detail, sizeof(detail));
                ctx->cb.on_toast(ctx->cb.user_data, (int32_t)r0, title, detail);
            }
            break;
        }
        case STUB_VIS_SHAPE: {
            ret0 = handle_visual_shape(ctx, worker, r0, r1) ? 1u : 0u;
            break;
        }
        case STUB_VIS_MEASURE: {
            if (ctx->cb.measure_text) {
                char utf8[256];
                copy_guest_cstr(ctx, worker, r0, utf8, sizeof(utf8));
                ret0 = (uint32_t)ctx->cb.measure_text(ctx->cb.user_data, utf8, (int32_t)r1);
            } else {
                ret0 = (uint32_t)-1;
            }
            break;
        }
        case STUB_VIS_TEXT: {
            ret0 = handle_visual_text(ctx, worker, r0, r1) ? 1u : 0u;
            break;
        }
        case STUB_HLE_MEMSET: {
            void *dst = guest_to_host(ctx, worker, r0, r2);
            if (dst && r2 > 0) {
                memset(dst, (int)(r1 & 0xFFu), (size_t)r2);
            }
            ret0 = r0;
            break;
        }
        case STUB_HLE_DIRTY_ALL: {
            write_r0 = false;
            ncg_g_dirty_t *d = (ncg_g_dirty_t *)guest_to_host(ctx, worker, r0, sizeof(ncg_g_dirty_t));
            if (d) {
                for (int i = 0; i < NCG_STRIPS; i++) {
                    d->rows[i] = 0x3FFFFFFFu;
                }
            }
            break;
        }
        case STUB_HLE_FILL: {
            write_r0 = false;
            hle_fill(ctx, worker, r0, r1);
            break;
        }
        case STUB_HLE_FILL_ROWS: {
            write_r0 = false;
            hle_fill_rows(ctx, worker, r0, r1);
            break;
        }
        case STUB_HLE_RECT: {
            write_r0 = false;
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 12u);
            if (stk) {
                hle_rect(ctx, worker, r0, (int32_t)r1, (int32_t)r2, (int32_t)r3,
                         (int32_t)stk[0], stk[1], (int32_t)stk[2]);
            }
            break;
        }
        case STUB_HLE_MASK:
        case STUB_HLE_GLOW: {
            write_r0 = false;
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 8u);
            if (stk) {
                hle_mask_common(ctx, worker, r0, r1, (int32_t)r2, (int32_t)r3,
                                stk[0], (int32_t)stk[1], 0, NCG_W, stub_id == STUB_HLE_GLOW);
            }
            break;
        }
        case STUB_HLE_MASK_WIN: {
            write_r0 = false;
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 16u);
            if (stk) {
                hle_mask_common(ctx, worker, r0, r1, (int32_t)r2, (int32_t)r3,
                                stk[0], (int32_t)stk[1], (int32_t)stk[2], (int32_t)stk[3], false);
            }
            break;
        }
        case STUB_HLE_ROUND_RECT:
        case STUB_HLE_ROUND_FRAME: {
            write_r0 = false;
            float f[6];
            memcpy(f, fbits, sizeof(f));
            hle_round_rect_common(
                ctx, worker, r0, f[0], f[1], f[2], f[3], f[4],
                stub_id == STUB_HLE_ROUND_FRAME ? f[5] : 0.0f,
                stub_id == STUB_HLE_ROUND_FRAME, r1, (int32_t)r2
            );
            break;
        }
        case STUB_HLE_ARC: {
            write_r0 = false;
            float f[6];
            memcpy(f, fbits, sizeof(f));
            hle_arc(ctx, worker, r0, f[0], f[1], f[2], f[3], f[4], f[5], r1, (int32_t)r2);
            break;
        }
        case STUB_HLE_LINE: {
            write_r0 = false;
            float f[5];
            memcpy(f, fbits, sizeof(f));
            hle_line(ctx, worker, r0, f[0], f[1], f[2], f[3], f[4], r1, (int32_t)r2);
            break;
        }
        case STUB_HLE_IMAGE: {
            write_r0 = false;
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 4u);
            if (stk) {
                hle_image(ctx, worker, r0, r1, (int32_t)r2, (int32_t)r3, (int32_t)stk[0]);
            }
            break;
        }
        case STUB_HLE_TEXT_DRAW: {
            write_r0 = false;
            hle_text_draw(ctx, worker, r0, r1, r2, (int32_t)r3);
            break;
        }
        case STUB_HLE_POLY: {
            write_r0 = false;
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 8u);
            if (stk) {
                hle_poly(ctx, worker, r0, r1, (int32_t)r2, r3, (int32_t)stk[0]);
            }
            break;
        }
        case STUB_HLE_TEXT_SET_LONG: {
            const uint32_t *stk = (const uint32_t *)guest_to_host(ctx, worker, sp, 12u);
            if (stk) {
                ret0 = hle_text_set_long(ctx, worker, r0, (int32_t)r1, r2, r3,
                                         (int32_t)stk[0], (int32_t)stk[1], (int32_t)stk[2]);
            } else {
                ret0 = 0;
            }
            break;
        }
        case STUB_HLE_FIELD: {
            write_r0 = false;
            hle_field(ctx, worker, r0, r1, r2);
            break;
        }
        default:
            break;
    }

    if (write_r0) {
        ctx->uc_api.reg_write(uc, UC_ARM_REG_R0, &ret0);
    }
    if (write_r1) {
        ctx->uc_api.reg_write(uc, UC_ARM_REG_R1, &ret1);
    }
}

/* ============================================================================
 * ARMv7 Cortex-A7 Worker Setup & Guest Function Invocation
 * ============================================================================ */

static bool init_worker(NCTSimContext *ctx, int idx, char *err, size_t err_cap) {
    WorkerVM *w = &ctx->workers[idx];
    memset(w, 0, sizeof(*w));
    w->owner = ctx;
    w->worker_index = idx;

    w->strip_mem = (GuestStripArena *)alloc_page_aligned(GUEST_STRIP_SIZE);
    w->stack_mem = (uint8_t *)alloc_page_aligned(GUEST_STACK_SIZE);
    if (!w->strip_mem || !w->stack_mem) {
        set_err(err, err_cap, "分配模拟器工作内存失败。");
        return false;
    }

    uc_err uerr = ctx->uc_api.open(UC_ARCH_ARM, UC_MODE_THUMB, &w->uc);
    if (uerr != UC_ERR_OK) {
        snprintf(err, err_cap, "初始化 Unicorn (%s) 失败 (%d: %s)",
                 ctx->uc_api.is_jit ? "JIT" : "TCI", uerr, ctx->uc_api.strerror(uerr));
        return false;
    }

    uint32_t tcg_buf_size = ctx->uc_api.is_jit ? WORKER_JIT_TCG_BUF_SIZE : WORKER_TCG_BUF_SIZE;
    ctx->uc_api.ctl(w->uc, UC_CTL_WRITE(UC_CTL_TCG_BUFFER_SIZE, 1), tcg_buf_size);
    ctx->uc_api.ctl(w->uc, UC_CTL_WRITE(UC_CTL_CPU_MODEL, 1), (int)UC_CPU_ARM_CORTEX_A7);

    /* Enable VFPv4 & NEON coprocessors (CP10 + CP11 full access + FPEXC.EN) */
    uint32_t cpacr = 0;
    ctx->uc_api.reg_read(w->uc, UC_ARM_REG_C1_C0_2, &cpacr);
    cpacr |= (0xFu << 20);
    ctx->uc_api.reg_write(w->uc, UC_ARM_REG_C1_C0_2, &cpacr);

    uint32_t fpexc = 0x40000000u;
    ctx->uc_api.reg_write(w->uc, UC_ARM_REG_FPEXC, &fpexc);

    uint32_t fpscr = 0x00000000u;
    ctx->uc_api.reg_write(w->uc, UC_ARM_REG_FPSCR, &fpscr);

    /* Zero-copy host-backed memory mappings */
    if ((uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_SEG1_BASE, GUEST_SEG1_SIZE, UC_PROT_ALL, ctx->seg1_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_SEG2_BASE, GUEST_SEG2_SIZE, UC_PROT_ALL, ctx->seg2_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_FAST_BASE, GUEST_FAST_SIZE, UC_PROT_READ | UC_PROT_WRITE, ctx->fast_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_MODEL_BASE, GUEST_MODEL_SIZE, UC_PROT_READ | UC_PROT_WRITE, ctx->model_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_STRIP_BASE, GUEST_STRIP_SIZE, UC_PROT_READ | UC_PROT_WRITE, w->strip_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_STACK_BASE, GUEST_STACK_SIZE, UC_PROT_READ | UC_PROT_WRITE, w->stack_mem)) != UC_ERR_OK ||
        (uerr = ctx->uc_api.mem_map_ptr(w->uc, GUEST_STUB_BASE, GUEST_STUB_SIZE, UC_PROT_READ | UC_PROT_EXEC, ctx->stub_mem)) != UC_ERR_OK) {
        snprintf(err, err_cap, "映射模拟器内存失败 (%d: %s)", uerr, ctx->uc_api.strerror(uerr));
        return false;
    }

    /* Hook ONLY the stub page so normal guest instructions run at full speed */
    uerr = ctx->uc_api.hook_add(
        w->uc, &w->stub_hook, UC_HOOK_CODE, (void *)stub_code_hook, w,
        GUEST_STUB_BASE, GUEST_STUB_BASE + STUB_COUNT * 4u - 1u
    );
    if (uerr != UC_ERR_OK) {
        snprintf(err, err_cap, "注册宿主接口钩子失败 (%d)", uerr);
        return false;
    }

    /* Pre-populate constant strip buffer pointers */
    w->strip_mem->strip.r = GUEST_STRIP_BASE + (uint32_t)offsetof(GuestStripArena, r);
    w->strip_mem->strip.g = GUEST_STRIP_BASE + (uint32_t)offsetof(GuestStripArena, g);
    w->strip_mem->strip.b = GUEST_STRIP_BASE + (uint32_t)offsetof(GuestStripArena, b);
    w->strip_mem->strip.scratch = GUEST_STRIP_BASE + (uint32_t)offsetof(GuestStripArena, scratch);
    w->strip_mem->strip.scratch_size = NCG_SCRATCH;
    return true;
}

static uc_err call_guest_fn(
    WorkerVM *w,
    uint32_t fn_addr,
    uint32_t a0,
    uint32_t a1,
    uint32_t a2,
    uint32_t max_insns,
    uint32_t *out_r0
) {
    if (fn_addr == 0) {
        if (out_r0) *out_r0 = 0;
        return UC_ERR_OK;
    }
    NCTSimContext *ctx = w->owner;
    uint32_t sp = GUEST_STACK_BASE + GUEST_STACK_SIZE - 16u; /* 8-byte aligned */
    uint32_t lr = GUEST_RET_SENTINEL | 1u;                   /* Thumb return sentinel */
    uint32_t cpsr = 0x00000030u;                             /* User + Thumb */

    int regs[6] = {
        UC_ARM_REG_CPSR, UC_ARM_REG_SP, UC_ARM_REG_LR,
        UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2
    };
    void *vals[6] = { &cpsr, &sp, &lr, &a0, &a1, &a2 };
    ctx->uc_api.reg_write_batch(w->uc, regs, vals, 6);

    /* Pass count = 0 so Unicorn NEVER installs the global per-instruction hook_count_cb */
    (void)max_insns;
    uc_err err = ctx->uc_api.emu_start(w->uc, (uint64_t)(fn_addr | 1u), (uint64_t)GUEST_RET_SENTINEL, 0, 0);
    if (out_r0) {
        uint32_t r0 = 0;
        ctx->uc_api.reg_read(w->uc, UC_ARM_REG_R0, &r0);
        *out_r0 = r0;
    }
    return err;
}

/* ============================================================================
 * Thumb-2 MOVW / MOVT Relocation Patcher
 * ============================================================================ */

static uint16_t decode_thumb2_mov16(uint16_t hw1, uint16_t hw2) {
    uint16_t i    = (hw1 >> 10) & 1u;
    uint16_t imm4 = hw1 & 0xFu;
    uint16_t imm3 = (hw2 >> 12) & 7u;
    uint16_t imm8 = hw2 & 0xFFu;
    return (uint16_t)((imm4 << 12) | (i << 11) | (imm3 << 8) | imm8);
}

static void encode_thumb2_mov16(uint8_t *site, uint16_t imm16) {
    uint16_t hw1 = read_u16_le(site);
    uint16_t hw2 = read_u16_le(site + 2);
    hw1 = (uint16_t)((hw1 & 0xFBF0u) | (((imm16 >> 11) & 1u) << 10) | ((imm16 >> 12) & 0xFu));
    hw2 = (uint16_t)((hw2 & 0x8F00u) | (((imm16 >> 8) & 7u) << 12) | (imm16 & 0xFFu));
    write_u16_le(site, hw1);
    write_u16_le(site + 2, hw2);
}

/* ============================================================================
 * Stub Page & Host API Table Initialization
 * ============================================================================ */

static void build_stub_page(NCTSimContext *ctx) {
    /* 1. For each host API stub k: 0xBF00 (NOP) + 0x4770 (BX LR) */
    for (uint32_t k = 0; k < STUB_COUNT; k++) {
        write_u16_le(ctx->stub_mem + k * 4u + 0u, 0xBF00u);
        write_u16_le(ctx->stub_mem + k * 4u + 2u, 0x4770u);
    }

    /* 2. Native Thumb-1 loop stub for api->each(r0=n, r1=fn, r2=arg) at +0x0800
     *    Calls fn(arg, i, each_scratch) for i = 0 .. n-1 with 8-byte aligned SP. */
    uint8_t *e = ctx->stub_mem + GUEST_EACH_STUB_OFF;
    uint32_t scratch_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, each_scratch);
    const uint16_t each_code[] = {
        0xB5F8u, /* 0x00: push {r3, r4, r5, r6, r7, lr} */
        0x1C04u, /* 0x02: mov  r4, r0 (n) */
        0x1C0Du, /* 0x04: mov  r5, r1 (fn) */
        0x1C16u, /* 0x06: mov  r6, r2 (arg) */
        0x2D00u, /* 0x08: cmp  r5, #0 */
        0xD009u, /* 0x0A: beq  done (0x20: (0x20 - 0x0E)/2 = 9) */
        0x2700u, /* 0x0C: movs r7, #0 (i = 0) */
        0x42A7u, /* 0x0E: cmp  r7, r4 (loop) */
        0xDA07u, /* 0x10: bge  done (0x20: (0x20 - 0x14)/2 = 7? wait: 0x10+4=0x14, 0x20-0x14=12 -> 6!) */
        0x1C30u, /* 0x12: mov  r0, r6 (arg) */
        0x1C39u, /* 0x14: mov  r1, r7 (i) */
        0x4A03u, /* 0x16: ldr  r2, [pc, #12] -> Align4(0x16+4=0x1A)=0x18 + 12 = 0x24 */
        0x47A8u, /* 0x18: blx  r5 */
        0x3701u, /* 0x1A: adds r7, #1 */
        0xE7F7u, /* 0x1C: b    loop (0x0E: 0x1C+4=0x20, 0x0E-0x20=-18 -> -9 = 0x7F7) */
        0xBF00u, /* 0x1E: nop */
        0xBDF8u, /* 0x20: pop  {r3, r4, r5, r6, r7, pc} (done) */
        0xBF00u  /* 0x22: nop */
    };
    /* Fix exact branch displacements carefully:
     * 0x0A: PC = 0x0E, target = 0x20 -> delta = +18 -> imm8 = +9 -> 0xD009 (exact)
     * 0x10: PC = 0x14, target = 0x20 -> delta = +12 -> imm8 = +6 -> 0xDA06 (exact!)
     * 0x16: Align4(0x16 + 4) = Align4(0x1A) = 0x18 -> +12 = 0x24 (exact!)
     * 0x1C: PC = 0x20, target = 0x0E -> delta = -18 -> imm11 = -9 = 0x7F7 -> 0xE7F7 (exact!) */
    for (size_t i = 0; i < sizeof(each_code) / sizeof(each_code[0]); i++) {
        uint16_t insn = each_code[i];
        if (i == 8) insn = 0xDA06u; /* bge 0x20 */
        write_u16_le(e + i * 2u, insn);
    }
    write_u32_le(e + 0x24u, scratch_addr);

    /* 3. Return sentinel instruction at 0x0F00 (NOP) */
    write_u16_le(ctx->stub_mem + 0x0F00u, 0xBF00u);

    /* 4. Populate ncg_g_api_t and ncg_g_visual_t */
    ncg_g_api_t *api = &ctx->model_mem->api;
    api->version     = NCG_THEME_API;
    api->alloc       = GUEST_STUB_BASE + STUB_ALLOC * 4u + 1u;
    api->alloc_fast  = GUEST_STUB_BASE + STUB_ALLOC_FAST * 4u + 1u;
    api->now_us      = GUEST_STUB_BASE + STUB_NOW_US * 4u + 1u;
    api->load        = GUEST_STUB_BASE + STUB_LOAD * 4u + 1u;
    api->save        = GUEST_STUB_BASE + STUB_SAVE * 4u + 1u;
    api->log         = GUEST_STUB_BASE + STUB_LOG * 4u + 1u;
    api->each        = GUEST_STUB_BASE + GUEST_EACH_STUB_OFF + 1u;
    api->setting_get = GUEST_STUB_BASE + STUB_SETTING_GET * 4u + 1u;
    api->setting_set = GUEST_STUB_BASE + STUB_SETTING_SET * 4u + 1u;
    api->first_open  = GUEST_STUB_BASE + STUB_FIRST_OPEN * 4u + 1u;
    api->line        = GUEST_STUB_BASE + STUB_LINE * 4u + 1u;
    api->cover       = GUEST_STUB_BASE + STUB_COVER * 4u + 1u;
    api->action      = GUEST_STUB_BASE + STUB_ACTION * 4u + 1u;
    api->about       = GUEST_STUB_BASE + STUB_ABOUT * 4u + 1u;
    api->sys_get     = GUEST_STUB_BASE + STUB_SYS_GET * 4u + 1u;
    api->page        = GUEST_STUB_BASE + STUB_PAGE * 4u + 1u;
    api->ui_go       = GUEST_STUB_BASE + STUB_UI_GO * 4u + 1u;
    api->toast       = GUEST_STUB_BASE + STUB_TOAST * 4u + 1u;

    ncg_g_visual_t *vis = &ctx->model_mem->visual;
    vis->api     = 1u;
    vis->size    = sizeof(ncg_g_visual_t);
    vis->shape   = GUEST_STUB_BASE + STUB_VIS_SHAPE * 4u + 1u;
    vis->measure = GUEST_STUB_BASE + STUB_VIS_MEASURE * 4u + 1u;
    vis->text    = GUEST_STUB_BASE + STUB_VIS_TEXT * 4u + 1u;

    /* Constant strings in model arena */
    snprintf(ctx->model_mem->unit_kmh, sizeof(ctx->model_mem->unit_kmh), "km/h");
    snprintf(ctx->model_mem->unit_mph, sizeof(ctx->model_mem->unit_mph), "mph");
    snprintf(ctx->model_mem->about_text, sizeof(ctx->model_mem->about_text),
             "NCT模拟器 v1.1.3\nARM64 JIT + 零 JIT (TCI) 双引擎\n支持 API 12–14 主题实时交互预览");

    /* Wire up ncg_g_model_t block pointers & sizes */
    ncg_g_model_t *m = &ctx->model_mem->model;
    m->size     = sizeof(ncg_g_model_t);
    m->car      = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, car);
    m->drive    = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, drive);
    m->battery  = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, battery);
    m->trip     = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, trip);
    m->env      = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, env);
    m->media    = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, media);
    m->nav      = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, nav);
    m->call     = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, call);
    m->alert    = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, alerts);
    m->ui       = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, ui);
    m->personal = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, personal);
    m->history  = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, history);
    m->visual   = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, visual);
    m->cast     = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, cast);

    ctx->model_mem->car.size      = sizeof(ncg_g_car_t);
    ctx->model_mem->drive.size    = sizeof(ncg_g_drive_t);
    ctx->model_mem->battery.size  = sizeof(ncg_g_battery_t);
    ctx->model_mem->trip.size     = sizeof(ncg_g_trip_t);
    ctx->model_mem->env.size      = sizeof(ncg_g_env_t);
    ctx->model_mem->media.size    = sizeof(ncg_g_media_t);
    ctx->model_mem->nav.size      = sizeof(ncg_g_nav_t);
    ctx->model_mem->call.size     = sizeof(ncg_g_call_t);
    ctx->model_mem->alerts.size   = sizeof(ncg_g_alerts_t);
    ctx->model_mem->ui.size       = sizeof(ncg_g_ui_t);
    ctx->model_mem->personal.size = sizeof(ncg_g_personal_t);
    ctx->model_mem->history.size  = sizeof(ncg_g_history_t);
    ctx->model_mem->cast.size     = sizeof(ncg_g_cast_t);

    /* Seed sample history (rides & messages) so history/messages tabs look alive */
    ncg_g_history_t *h = &ctx->model_mem->history;
    h->riding = true;
    h->now.metres = 12800;
    h->now.seconds = 1920;
    h->now.drawn_wh = 412;
    h->now.recovered_wh = 58;
    h->now.peak_out = 3900;
    h->now.peak_in = 850;
    h->now.max_speed = 540;
    h->now.average_speed = 240;
    h->now.start = 620;
    h->now.end = 658;
    h->ride_n = 2;
    h->ride[0].metres = 18600;
    h->ride[0].seconds = 2580;
    h->ride[0].drawn_wh = 560;
    h->ride[0].recovered_wh = 74;
    h->ride[0].peak_out = 4200;
    h->ride[0].peak_in = 920;
    h->ride[0].max_speed = 610;
    h->ride[0].average_speed = 260;
    h->ride[0].start = 510;
    h->ride[0].end = 553;
    h->ride[1].metres = 9400;
    h->ride[1].seconds = 1410;
    h->ride[1].drawn_wh = 285;
    h->ride[1].recovered_wh = 40;
    h->ride[1].peak_out = 3100;
    h->ride[1].peak_in = 610;
    h->ride[1].max_speed = 480;
    h->ride[1].average_speed = 240;
    h->ride[1].start = 1090;
    h->ride[1].end = 1114;
    h->message_n = 1;
    h->message[0].alert = false;
    h->message[0].code = 1;
    h->message[0].level = 0;
    h->message[0].unread = true;
    h->message[0].active = false;
    h->message[0].solved = true;
    h->message[0].count = 1;
    h->message[0].first = 655;
    h->message[0].last = 655;
    h->message[0].ended = 656;
    snprintf(h->message[0].text, sizeof(h->message[0].text), "模拟器已连接 · 各项传感器就绪");

    /* Initialize drive history samples */
    for (int i = 0; i < NCG_HIST_N; i++) {
        ctx->model_mem->drive.hist_out[i] = -1;
        ctx->model_mem->drive.hist_in[i] = -1;
        ctx->model_mem->drive.hist_speed[i] = -1;
    }
    ctx->model_mem->drive.hist_n = 16;
    for (int i = NCG_HIST_N - 16; i < NCG_HIST_N; i++) {
        int k = i - (NCG_HIST_N - 16);
        ctx->model_mem->drive.hist_out[i] = (int16_t)(900 + k * 140);
        ctx->model_mem->drive.hist_in[i] = 0;
        ctx->model_mem->drive.hist_speed[i] = (int16_t)(12 + k);
    }
}

/* ============================================================================
 * NCT1 Loader, Relocator & Metadata Extraction
 * ============================================================================ */

static bool load_and_relocate_nct1(
    NCTSimContext *ctx,
    const uint8_t *data,
    size_t size,
    char *err,
    size_t err_cap
) {
    if (!data || size < 64) {
        set_err(err, err_cap, "文件小于 64 字节，不是有效的 NCT 主题包。");
        return false;
    }
    if (memcmp(data, "NCT4", 4) == 0) {
        set_err(err, err_cap, "该文件是已加密的正式发布包 (NCT4)。实机加密包无法离线反解运行，请载入对应的 SDK 开发原包 (NCT1 .nct) 进行模拟。");
        return false;
    }
    if (memcmp(data, "NCT1", 4) != 0) {
        set_err(err, err_cap, "文件魔数不匹配，请选择 SDK 构建的 NCT1 开发主题 (.nct)。");
        return false;
    }

    uint32_t api_ver     = read_u32_le(data + 4);
    uint32_t image_size  = read_u32_le(data + 40);
    uint32_t bss_size    = read_u32_le(data + 44);
    uint32_t entry_off   = read_u32_le(data + 48);
    uint32_t reloc_count = read_u32_le(data + 52);
    uint32_t expected_crc= read_u32_le(data + 56);
    uint32_t kind        = read_u32_le(data + 60);

    if (kind != 0) {
        set_err(err, err_cap, "这是系统包 (kind=1)，模拟器仅加载主题包 (kind=0)。");
        return false;
    }
    if (api_ver < 12 || api_ver > 14) {
        snprintf(err, err_cap, "暂不支持主题 API %u（当前支持 API 12–14）。", api_ver);
        return false;
    }
    if (image_size < 4 || (image_size & 3u) != 0 || entry_off + 4u > image_size || reloc_count > 0x100000u) {
        set_err(err, err_cap, "NCT1 包头镜像尺寸、入口或重定位表数量无效。");
        return false;
    }

    uint64_t reloc_bytes = (uint64_t)reloc_count * 4ull;
    uint64_t body_size = (uint64_t)image_size + reloc_bytes;
    if (64ull + body_size > (uint64_t)size) {
        set_err(err, err_cap, "NCT1 包体截断。");
        return false;
    }

    uint32_t actual_crc = crc32_ieee(data + 64, (size_t)body_size);
    if (actual_crc != expected_crc) {
        set_err(err, err_cap, "NCT1 包体 CRC32 校验失败，文件可能已损坏。");
        return false;
    }

    bool two_seg = (api_ver == 14 && entry_off > 0);
    uint32_t split = two_seg ? entry_off : 0u;
    uint32_t seg1_len = two_seg ? split : image_size;
    uint32_t seg2_len = two_seg ? (image_size - split) : 0u;

    if (two_seg && ((split & 63u) != 0 || (seg2_len & 63u) != 0)) {
        set_err(err, err_cap, "API 14 两段式主题分界未按 64 字节对齐。");
        return false;
    }
    if (seg1_len + bss_size + 4096u > GUEST_SEG1_SIZE || seg2_len > GUEST_SEG2_SIZE) {
        set_err(err, err_cap, "主题镜像与 BSS 超出模拟器分配上限。");
        return false;
    }

    /* Copy image segments into guest RAM */
    memcpy(ctx->seg1_mem, data + 64, seg1_len);
    memset(ctx->seg1_mem + seg1_len, 0, bss_size);
    if (two_seg && seg2_len > 0) {
        memcpy(ctx->seg2_mem, data + 64 + split, seg2_len);
    }

    /* Initialize alloc bump pointer right after seg1 image + bss (64-byte aligned) */
    ctx->seg1_alloc_start = (seg1_len + bss_size + 63u) & ~63u;
    ctx->seg1_bump = ctx->seg1_alloc_start;
    ctx->seg1_limit = GUEST_SEG1_SIZE;
    ctx->fast_bump = 0;
    ctx->fast_limit = GUEST_FAST_SIZE;

    /* Helper to map image offset [0..image_size) -> host byte pointer */
    const uint8_t *reloc_tbl = data + 64 + image_size;
    uint32_t mark_mask = two_seg ? (1u << 31) : 0u;
    uint32_t seg1_delta = GUEST_SEG1_BASE;
    uint32_t seg2_delta = GUEST_SEG2_BASE - 0x200000u; /* equals GUEST_SEG1_BASE! */

    for (uint32_t i = 0; i < reloc_count; i++) {
        uint32_t word = read_u32_le(reloc_tbl + i * 4u);
        bool in_tail = two_seg && ((word & mark_mask) != 0);
        bool is_movw = (word & 1u) != 0;
        uint32_t site = word & ~(mark_mask | 1u);
        uint32_t delta = in_tail ? seg2_delta : seg1_delta;

        if (site + 4u > image_size || (two_seg && site < split && site + 4u > split)) {
            set_err(err, err_cap, "重定位偏移越出镜像范围。");
            return false;
        }
        uint8_t *site_ptr = (two_seg && site >= split)
            ? (ctx->seg2_mem + (site - split))
            : (ctx->seg1_mem + site);

        if (!is_movw) {
            uint32_t cur = read_u32_le(site_ptr);
            write_u32_le(site_ptr, cur + delta);
        } else {
            if (i + 1u >= reloc_count) {
                set_err(err, err_cap, "MOVW 重定位缺少配对的 MOVT。");
                return false;
            }
            uint32_t movt_off = read_u32_le(reloc_tbl + (++i) * 4u);
            if ((movt_off & 1u) != 0 || movt_off + 4u > image_size || (two_seg && movt_off < split && movt_off + 4u > split)) {
                set_err(err, err_cap, "配对的 MOVT 重定位偏移无效。");
                return false;
            }
            uint8_t *movt_ptr = (two_seg && movt_off >= split)
                ? (ctx->seg2_mem + (movt_off - split))
                : (ctx->seg1_mem + movt_off);
            uint16_t lo = decode_thumb2_mov16(read_u16_le(site_ptr), read_u16_le(site_ptr + 2));
            uint16_t hi = decode_thumb2_mov16(read_u16_le(movt_ptr), read_u16_le(movt_ptr + 2));
            uint32_t val = (((uint32_t)hi << 16) | (uint32_t)lo) + delta;
            encode_thumb2_mov16(site_ptr, (uint16_t)(val & 0xFFFFu));
            encode_thumb2_mov16(movt_ptr, (uint16_t)(val >> 16));
        }
    }

    /* Read entry pointer -> ncg_g_theme_t */
    uint8_t *entry_slot = two_seg ? ctx->seg2_mem : (ctx->seg1_mem + entry_off);
    ctx->theme_ptr = read_u32_le(entry_slot);
    const ncg_g_theme_t *tp = (const ncg_g_theme_t *)guest_to_host(ctx, NULL, ctx->theme_ptr, sizeof(ncg_g_theme_t));
    if (!tp) {
        set_err(err, err_cap, "重定位后的主题入口结构体地址无效。");
        return false;
    }
    ctx->theme_copy = *tp;

    /* Extract metadata into NCTSimThemeInfo */
    memset(&ctx->info, 0, sizeof(ctx->info));
    ctx->info.api_version = api_ver;
    ctx->info.own_parts   = tp->own_parts;
    ctx->info.image_bytes = image_size;
    ctx->info.bss_bytes   = bss_size;
    ctx->info.reloc_count = reloc_count;
    ctx->info.two_segment = two_seg;

    copy_guest_cstr(ctx, NULL, tp->name, ctx->info.name, sizeof(ctx->info.name));
    if (tp->display_name) {
        copy_guest_cstr(ctx, NULL, tp->display_name, ctx->info.display_name, sizeof(ctx->info.display_name));
    }
    if (ctx->info.display_name[0] == '\0') {
        /* Fallback to header name (bytes 8..39) */
        memcpy(ctx->info.display_name, data + 8, 31);
        ctx->info.display_name[31] = '\0';
    }

    /* Parse optional NCM1 trailer for author & version */
    size_t tail_off = (size_t)(64ull + body_size);
    if (tail_off + 8 <= size && memcmp(data + tail_off, "NCM1", 4) == 0) {
        uint8_t alen = data[tail_off + 4];
        uint8_t vlen = data[tail_off + 5];
        if (alen <= 31 && vlen <= 15 && tail_off + 8 + alen + vlen <= size) {
            memcpy(ctx->info.author, data + tail_off + 8, alen);
            ctx->info.author[alen] = '\0';
            memcpy(ctx->info.version, data + tail_off + 8 + alen, vlen);
            ctx->info.version[vlen] = '\0';
        }
    }

    /* Parse terms if present */
    if (tp->terms) {
        const ncg_g_terms_t *tm = (const ncg_g_terms_t *)guest_to_host(ctx, NULL, tp->terms, sizeof(ncg_g_terms_t));
        if (tm) {
            copy_guest_cstr(ctx, NULL, tm->title, ctx->info.terms_title, sizeof(ctx->info.terms_title));
            if (ctx->info.author[0] == '\0' && tm->author) {
                copy_guest_cstr(ctx, NULL, tm->author, ctx->info.author, sizeof(ctx->info.author));
            }
            if (tm->lines[0]) {
                copy_guest_cstr(ctx, NULL, tm->lines[0], ctx->info.terms_summary, sizeof(ctx->info.terms_summary));
            }
        }
    }

    /* Parse layout & tabs */
    if (tp->layout) {
        const ncg_g_layout_t *ly = (const ncg_g_layout_t *)guest_to_host(ctx, NULL, tp->layout, sizeof(ncg_g_layout_t));
        if (ly && ly->tabs && ly->count > 0) {
            int cnt = ly->count > NCT_SIM_MAX_TABS ? NCT_SIM_MAX_TABS : ly->count;
            ctx->info.home_tab_id = ly->home;
            ctx->info.tab_count = cnt;
            const ncg_g_tab_t *tabs = (const ncg_g_tab_t *)guest_to_host(ctx, NULL, ly->tabs, (size_t)cnt * sizeof(ncg_g_tab_t));
            if (tabs) {
                for (int i = 0; i < cnt; i++) {
                    ctx->info.tabs[i].id = tabs[i].id;
                    ctx->info.tabs[i].kind = tabs[i].kind;
                    ctx->info.tabs[i].items = tabs[i].items;
                    ctx->info.tabs[i].focus = tabs[i].focus;
                    ctx->info.tabs[i].hidden = tabs[i].hidden;
                    copy_guest_cstr(ctx, NULL, tabs[i].title, ctx->info.tabs[i].title, sizeof(ctx->info.tabs[i].title));
                }
            }
        }
    }
    if (ctx->info.tab_count == 0) {
        ctx->info.tab_count = 1;
        ctx->info.home_tab_id = 0;
        ctx->info.tabs[0].id = 0;
        ctx->info.tabs[0].kind = NCG_LP_DASH;
        snprintf(ctx->info.tabs[0].title, sizeof(ctx->info.tabs[0].title), "主仪表");
    }
    ctx->current_page = ctx->info.home_tab_id;
    ctx->page_from = ctx->info.home_tab_id;
    ctx->page_anim_t = 1.0f;

    /* Parse settings metadata & defaults */
    if (tp->settings && tp->setting_count > 0) {
        int sc = (int)(tp->setting_count > NCT_SIM_MAX_SETTINGS ? NCT_SIM_MAX_SETTINGS : tp->setting_count);
        const ncg_g_setting_t *st = (const ncg_g_setting_t *)guest_to_host(ctx, NULL, tp->settings, (size_t)sc * sizeof(ncg_g_setting_t));
        if (st) {
            ctx->info.setting_count = sc;
            char cur_group[48] = "主题设置";
            for (int i = 0; i < sc; i++) {
                NCTSimSettingMeta *dst = &ctx->info.settings[i];
                copy_guest_cstr(ctx, NULL, st[i].id, dst->id, sizeof(dst->id));
                copy_guest_cstr(ctx, NULL, st[i].label, dst->label, sizeof(dst->label));
                if (st[i].group) {
                    copy_guest_cstr(ctx, NULL, st[i].group, cur_group, sizeof(cur_group));
                }
                snprintf(dst->group, sizeof(dst->group), "%s", cur_group);
                copy_guest_cstr(ctx, NULL, st[i].note, dst->note, sizeof(dst->note));
                copy_guest_cstr(ctx, NULL, st[i].unit, dst->unit, sizeof(dst->unit));
                dst->type = st[i].type;
                dst->min_val = st[i].min;
                dst->max_val = st[i].max;
                dst->def_val = st[i].def;
                dst->step = st[i].step > 0 ? st[i].step : 1;
                dst->parent = st[i].parent;
                if (st[i].type == NCG_SET_BOOL) {
                    dst->min_val = 0;
                    dst->max_val = 1;
                }
                if (st[i].options && (st[i].type == NCG_SET_CHOICE || st[i].type == NCG_SET_COLOR)) {
                    int oc = st[i].max + 1;
                    if (oc < 0) oc = 0;
                    if (oc > NCT_SIM_MAX_OPTIONS) oc = NCT_SIM_MAX_OPTIONS;
                    const uint32_t *opt_ptrs = (const uint32_t *)guest_to_host(ctx, NULL, st[i].options, (size_t)oc * 4u);
                    if (opt_ptrs) {
                        dst->option_count = oc;
                        for (int j = 0; j < oc; j++) {
                            copy_guest_cstr(ctx, NULL, opt_ptrs[j], dst->options[j], sizeof(dst->options[j]));
                        }
                    }
                }
                ctx->setting_values[i] = dst->def_val;
            }
        }
    }

    return true;
}

/* ============================================================================
 * Load-Time libncg.a Signature Scanner & Native ARM64 HLE Patcher
 * ============================================================================ */

typedef struct {
    uint32_t stub_id;
    uint32_t min_func_size;
    uint8_t sig[24];
} LibNCGHLESig;

static void install_libncg_hle_patches(NCTSimContext *ctx, uint32_t code_bytes) {
    static const LibNCGHLESig sigs[] = {
        { STUB_HLE_MEMSET,      124u, { 0x00,0xeb,0x02,0x0c,0x0f,0x2a,0xe4,0xee,0x90,0x1b,0x24,0xd9,0x03,0x46,0xac,0xf1,0x10,0x02,0x00,0xb5,0x43,0xf9,0x0d,0x4a } },
        { STUB_HLE_DIRTY_ALL,    56u, { 0xc4,0xff,0x70,0x26,0x03,0x46,0x00,0xf5,0xd0,0x72,0x63,0xf9,0x8f,0x0a,0x60,0xef,0xf2,0x01,0x43,0xf9,0x8d,0x0a,0x93,0x42 } },
        { STUB_HLE_FILL,        124u, { 0x2d,0xe9,0xf0,0x47,0x82,0xb0,0xd0,0xe9,0x01,0x36,0x01,0x91,0x04,0x46,0x13,0xb9,0xb6,0xf5,0xf0,0x7f,0x2d,0xd0,0xf6,0x1a } },
        { STUB_HLE_FILL_ROWS,    84u, { 0xf8,0xb5,0x0f,0x46,0xd0,0xe9,0x01,0x16,0x04,0x46,0x00,0x25,0x76,0x1a,0x00,0xe0,0x61,0x68,0x23,0x69,0x32,0x46,0x48,0x19 } },
        { STUB_HLE_RECT,        716u, { 0x2d,0xe9,0xf0,0x43,0x09,0x9c,0x00,0x2c,0x11,0xdd,0x0b,0x44,0x05,0x68,0x01,0x3b,0xeb,0x1a,0x6d,0x1a,0x07,0x2b,0x23,0xea } },
        { STUB_HLE_MASK,         52u, { 0x10,0xb5,0x84,0xb0,0xdd,0xf8,0x18,0xc0,0x07,0x9c,0xad,0xf8,0x00,0xc0,0x4f,0xea,0x1c,0x4c,0x8d,0xf8,0x02,0xc0,0x4f,0xf0 } },
        { STUB_HLE_MASK_WIN,   1484u, { 0x2d,0xe9,0xf0,0x4f,0x98,0x46,0x2d,0xed,0x08,0x8b,0xad,0xf5,0x1d,0x7d,0xaf,0x9b,0x00,0x2b,0x16,0xdd,0xb1,0xf9,0x04,0x30 } },
        { STUB_HLE_GLOW,       1140u, { 0x2d,0xe9,0xf0,0x4f,0x17,0x46,0x2d,0xed,0x08,0x8b,0xad,0xf5,0x19,0x7d,0x98,0x46,0x0d,0xf1,0x67,0x06,0xab,0x9a,0x26,0xf0 } },
        { STUB_HLE_ROUND_RECT, 1970u, { 0xb5,0xee,0x40,0x1a,0x2d,0xe9,0xf0,0x4f,0x96,0x46,0x2d,0xed,0x08,0x8b,0xf1,0xee,0x10,0xfa,0xad,0xf5,0x1b,0x7d,0xf5,0xee } },
        { STUB_HLE_ROUND_RECT, 1970u, { 0xb5,0xee,0x40,0x1a,0x2d,0xe9,0xf0,0x4f,0x96,0x46,0x2d,0xed,0x10,0x8b,0xf1,0xee,0x10,0xfa,0xad,0xf5,0x1b,0x7d,0xf5,0xee } },
        { STUB_HLE_ROUND_FRAME,3320u, { 0xb5,0xee,0x40,0x1a,0x2d,0xe9,0xf0,0x4f,0x2d,0xed,0x08,0x8b,0xf1,0xee,0x10,0xfa,0xad,0xf5,0x23,0x7d,0x0d,0xf1,0x7c,0x0c } },
        { STUB_HLE_ROUND_FRAME,3320u, { 0xb5,0xee,0x40,0x1a,0x2d,0xe9,0xf0,0x4f,0x2d,0xed,0x10,0x8b,0xf1,0xee,0x10,0xfa,0xad,0xf5,0x23,0x7d,0x0d,0xf1,0x7c,0x0c } },
        { STUB_HLE_ARC,        5206u, { 0xf5,0xee,0x40,0x1a,0x2d,0xe9,0xf0,0x4f,0x2d,0xed,0x10,0x8b,0xf1,0xee,0x10,0xfa,0xcb,0xb0,0x41,0x91,0x94,0xbf,0x01,0x21 } },
        { STUB_HLE_LINE,       3008u, { 0xb5,0xee,0x40,0x2a,0x2d,0xe9,0xf0,0x4f,0x2d,0xed,0x10,0x8b,0xf1,0xee,0x10,0xfa,0xad,0xf2,0x4c,0x4d,0x0d,0xf2,0x1f,0x33 } },
        { STUB_HLE_IMAGE,         1812u, { 0x2d,0xe9,0xf0,0x4f,0x9d,0xb0,0x80,0x46,0x26,0x98,0x03,0x91,0x0e,0x92,0x00,0x28,0x16,0xdd,0xb1,0xf9,0x0c,0x50,0x08,0x46 } },
        { STUB_HLE_POLY,          3216u, { 0x2d,0xe9,0xf0,0x4f,0x2d,0xed,0x10,0x8b,0xad,0xf2,0x44,0x4d,0x1b,0xad,0x2b,0x60,0x0d,0xf2,0xb7,0x23,0x23,0xf0,0x0f,0x04 } },
        { STUB_HLE_TEXT_SET_LONG,  522u, { 0x2d,0xe9,0xf0,0x4f,0x0f,0x1e,0x89,0xb0,0x16,0x46,0xdd,0xf8,0x48,0xb0,0xdd,0xf8,0x50,0x90,0x01,0x90,0x0b,0xdd,0x4f,0xf4 } },
        { STUB_HLE_TEXT_DRAW,      176u, { 0x2d,0xe9,0xf0,0x41,0x88,0xb0,0xb1,0xf9,0x80,0xc1,0x07,0x92,0xbc,0xf1,0x00,0x0f,0x4b,0xd0,0x02,0x68,0xb1,0xf9,0x82,0x41 } }
    };
    if (code_bytes < 24u || code_bytes > GUEST_SEG1_SIZE) return;
    const size_t n_sigs = sizeof(sigs) / sizeof(sigs[0]);
    for (uint32_t off = 0; off + 24u <= code_bytes; off += 2u) {
        for (size_t k = 0; k < n_sigs; k++) {
            if (memcmp(ctx->seg1_mem + off, sigs[k].sig, 24u) == 0) {
                uint32_t target = GUEST_STUB_BASE + sigs[k].stub_id * 4u + 1u;
                if ((off & 2u) == 0) {
                    /* LDR.W PC, [PC, #0] followed by 32-bit target */
                    write_u16_le(ctx->seg1_mem + off + 0u, 0xF8DFu);
                    write_u16_le(ctx->seg1_mem + off + 2u, 0xF000u);
                    write_u32_le(ctx->seg1_mem + off + 4u, target);
                } else {
                    /* NOP + LDR.W PC, [PC, #0] + 32-bit target */
                    write_u16_le(ctx->seg1_mem + off + 0u, 0xBF00u);
                    write_u16_le(ctx->seg1_mem + off + 2u, 0xF8DFu);
                    write_u16_le(ctx->seg1_mem + off + 4u, 0xF000u);
                    write_u32_le(ctx->seg1_mem + off + 6u, target);
                }
                ctx->info.hle_hook_count++;
                off += sigs[k].min_func_size > 12u ? (sigs[k].min_func_size - 2u) : 10u;
                break;
            }
        }
    }
}

/* ============================================================================
 * Public Lifecycle API
 * ============================================================================ */

NCTSimContext *nct_sim_create(
    const uint8_t *nct_data,
    size_t nct_size,
    int32_t worker_count,
    const NCTSimCallbacks *callbacks,
    char *error_buf,
    size_t error_buf_size
) {
    return nct_sim_create_ex(nct_data, nct_size, worker_count, NCT_SIM_ENGINE_AUTO, callbacks, error_buf, error_buf_size);
}

NCTSimContext *nct_sim_create_ex(
    const uint8_t *nct_data,
    size_t nct_size,
    int32_t worker_count,
    int32_t engine_mode,
    const NCTSimCallbacks *callbacks,
    char *error_buf,
    size_t error_buf_size
) {
    NCTSimContext *ctx = (NCTSimContext *)calloc(1, sizeof(NCTSimContext));
    if (!ctx) {
        set_err(error_buf, error_buf_size, "内存不足，无法创建模拟器上下文。");
        return NULL;
    }

    if (callbacks) {
        ctx->cb = *callbacks;
    }

    if (worker_count < 1) worker_count = 1;
    if (worker_count > MAX_WORKERS) worker_count = MAX_WORKERS;
    ctx->worker_count = worker_count;

    ctx->seg1_mem  = (uint8_t *)alloc_page_aligned(GUEST_SEG1_SIZE);
    ctx->seg2_mem  = (uint8_t *)alloc_page_aligned(GUEST_SEG2_SIZE);
    ctx->fast_mem  = (uint8_t *)alloc_page_aligned(GUEST_FAST_SIZE);
    ctx->model_mem = (GuestModelArena *)alloc_page_aligned(GUEST_MODEL_SIZE);
    ctx->stub_mem  = (uint8_t *)alloc_page_aligned(GUEST_STUB_SIZE);
    ctx->rgba_fb   = (uint8_t *)calloc(NCT_SIM_W * NCT_SIM_H * 4u, 1);

    if (!ctx->seg1_mem || !ctx->seg2_mem || !ctx->fast_mem || !ctx->model_mem || !ctx->stub_mem || !ctx->rgba_fb) {
        set_err(error_buf, error_buf_size, "分配模拟器主机内存失败。");
        nct_sim_destroy(ctx);
        return NULL;
    }

    build_stub_page(ctx);

    if (!load_and_relocate_nct1(ctx, nct_data, nct_size, error_buf, error_buf_size)) {
        nct_sim_destroy(ctx);
        return NULL;
    }

    uint32_t code_scan_len = ctx->info.two_segment ? ctx->seg1_alloc_start : ctx->info.image_bytes;
    install_libncg_hle_patches(ctx, code_scan_len);
    ctx->quality_mode = NCT_SIM_QUALITY_AUTO;
    ctx->auto_divisor = 2;
    ctx->auto_cool_frames = 0;

    NCTSimJITStatus jit_status;
    nct_sim_probe_jit_status(&jit_status);

    bool want_jit = false;
    if (engine_mode == NCT_SIM_ENGINE_JIT) {
        if (!jit_status.jit_available) {
            set_err(error_buf, error_buf_size, "当前进程未启用 JIT（需通过 TrollStore / StikDebug / SideJIT 开启）。请先开启 JIT 或切换为「自动 / 零 JIT」。");
            nct_sim_destroy(ctx);
            return NULL;
        }
        want_jit = true;
    } else if (engine_mode == NCT_SIM_ENGINE_AUTO) {
        want_jit = jit_status.jit_available;
    }

    if (!nct_unicorn_load_backend(want_jit, &ctx->uc_api, error_buf, error_buf_size)) {
        if (engine_mode == NCT_SIM_ENGINE_AUTO && want_jit) {
            if (!nct_unicorn_load_backend(false, &ctx->uc_api, error_buf, error_buf_size)) {
                nct_sim_destroy(ctx);
                return NULL;
            }
        } else {
            nct_sim_destroy(ctx);
            return NULL;
        }
    }

    int requested_workers = ctx->worker_count;
    if (ctx->uc_api.is_jit) {
        /* XNU enforces single_jit per process: keep 1 JIT worker to avoid second MAP_JIT EINVAL crash */
        ctx->worker_count = 1;
    }

    bool workers_ok = true;
    for (int i = 0; i < ctx->worker_count; i++) {
        if (!init_worker(ctx, i, error_buf, error_buf_size)) {
            workers_ok = false;
            break;
        }
    }
    if (!workers_ok) {
        if (engine_mode == NCT_SIM_ENGINE_AUTO && ctx->uc_api.is_jit) {
            /* Cleanly tear down JIT workers and fall back to zero-JIT TCI */
            for (int i = 0; i < MAX_WORKERS; i++) {
                if (ctx->workers[i].uc) {
                    ctx->uc_api.close(ctx->workers[i].uc);
                    ctx->workers[i].uc = NULL;
                }
                free(ctx->workers[i].strip_mem);
                ctx->workers[i].strip_mem = NULL;
                free(ctx->workers[i].stack_mem);
                ctx->workers[i].stack_mem = NULL;
            }
            nct_unicorn_unload_backend(&ctx->uc_api);
            ctx->worker_count = requested_workers;
            if (!nct_unicorn_load_backend(false, &ctx->uc_api, error_buf, error_buf_size)) {
                nct_sim_destroy(ctx);
                return NULL;
            }
            for (int i = 0; i < ctx->worker_count; i++) {
                if (!init_worker(ctx, i, error_buf, error_buf_size)) {
                    nct_sim_destroy(ctx);
                    return NULL;
                }
            }
        } else {
            nct_sim_destroy(ctx);
            return NULL;
        }
    }

    ctx->info.using_jit = ctx->uc_api.is_jit;

    /* Invoke theme->open(api) on worker 0 */
    ctx->first_open_flag = true;
    ctx->pending_pick = -1;
    if (ctx->theme_copy.open != 0) {
        uint32_t api_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, api);
        uint32_t ok = 0;
        uc_err uerr = call_guest_fn(&ctx->workers[0], ctx->theme_copy.open, api_addr, 0, 0, OPEN_INSN_LIMIT, &ok);
        if (uerr != UC_ERR_OK) {
            uint32_t pc = 0;
            ctx->uc_api.reg_read(ctx->workers[0].uc, UC_ARM_REG_PC, &pc);
            snprintf(error_buf, error_buf_size, "主题 open() 执行异常 (err=%d: %s, pc=0x%08x)", uerr, ctx->uc_api.strerror(uerr), pc);
            nct_sim_destroy(ctx);
            return NULL;
        }
        if ((ok & 0xFFu) == 0) {
            set_err(error_buf, error_buf_size, "主题 open() 返回 false，初始化未通过。");
            nct_sim_destroy(ctx);
            return NULL;
        }
    }
    ctx->first_open_flag = false;

    ctx->info.alloc_bytes = ctx->seg1_bump - ctx->seg1_alloc_start;
    ctx->info.fast_alloc_bytes = ctx->fast_bump;
    return ctx;
}

void nct_sim_destroy(NCTSimContext *ctx) {
    if (!ctx) return;

    if (ctx->workers[0].uc && ctx->theme_copy.close != 0) {
        call_guest_fn(&ctx->workers[0], ctx->theme_copy.close, 0, 0, 0, KEY_INSN_LIMIT, NULL);
    }

    for (int i = 0; i < MAX_WORKERS; i++) {
        if (ctx->workers[i].uc && ctx->uc_api.close) {
            ctx->uc_api.close(ctx->workers[i].uc);
            ctx->workers[i].uc = NULL;
        }
        free(ctx->workers[i].strip_mem);
        free(ctx->workers[i].stack_mem);
    }
    nct_unicorn_unload_backend(&ctx->uc_api);
    free(ctx->seg1_mem);
    free(ctx->seg2_mem);
    free(ctx->fast_mem);
    free(ctx->model_mem);
    free(ctx->stub_mem);
    free(ctx->rgba_fb);
    free(ctx);
}

bool nct_sim_get_info(const NCTSimContext *ctx, NCTSimThemeInfo *out_info) {
    if (!ctx || !out_info) return false;
    *out_info = ctx->info;
    return true;
}

int32_t nct_sim_get_setting(const NCTSimContext *ctx, int32_t index) {
    if (!ctx || index < 0 || index >= ctx->info.setting_count) return 0;
    return ctx->setting_values[index];
}

void nct_sim_set_setting(NCTSimContext *ctx, int32_t index, int32_t value) {
    if (!ctx || index < 0 || index >= ctx->info.setting_count) return;
    ctx->setting_values[index] = value;
    ctx->settings_dirty = true;
}

void nct_sim_set_quality_mode(NCTSimContext *ctx, int32_t mode) {
    if (!ctx) return;
    if (mode < NCT_SIM_QUALITY_NATIVE) mode = NCT_SIM_QUALITY_NATIVE;
    if (mode > NCT_SIM_QUALITY_AUTO) mode = NCT_SIM_QUALITY_AUTO;
    ctx->quality_mode = mode;
    ctx->auto_divisor = 2;
    ctx->auto_cool_frames = 0;
}

/* ============================================================================
 * Navigation & Key Events
 * ============================================================================ */

static int visible_tab_indices(const NCTSimContext *ctx, int *indices, int max_n) {
    int n = 0;
    for (int i = 0; i < ctx->info.tab_count && n < max_n; i++) {
        if (!ctx->info.tabs[i].hidden) {
            indices[n++] = i;
        }
    }
    return n;
}

static int find_tab_by_id(const NCTSimContext *ctx, uint8_t page_id) {
    for (int i = 0; i < ctx->info.tab_count; i++) {
        if (ctx->info.tabs[i].id == page_id) return i;
    }
    return 0;
}

void nct_sim_select_tab_index(NCTSimContext *ctx, int32_t tab_index) {
    if (!ctx || tab_index < 0 || tab_index >= ctx->info.tab_count) return;
    uint8_t next_id = ctx->info.tabs[tab_index].id;
    if (next_id != ctx->current_page) {
        int cur_idx = find_tab_by_id(ctx, ctx->current_page);
        ctx->page_from = ctx->current_page;
        ctx->current_page = next_id;
        ctx->page_dir = (tab_index >= cur_idx) ? 1 : -1;
        ctx->page_anim_t = 0.0f;
        ctx->in_focus = false;
        ctx->focus_item = 0;
        ctx->idle_age = 0.0f;
        ctx->settings_dirty = true;
    }
}

void nct_sim_send_key(NCTSimContext *ctx, uint8_t key, uint8_t action, int8_t delta) {
    if (!ctx) return;
    ctx->idle_age = 0.0f;

    /* Give theme->key() first crack */
    if (ctx->theme_copy.key != 0) {
        ctx->model_mem->key_ev.key = key;
        ctx->model_mem->key_ev.action = action;
        ctx->model_mem->key_ev.delta = delta;
        ctx->model_mem->key_ev.host = 0;
        uint32_t ev_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, key_ev);
        uint32_t model_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, model);
        uint32_t handled = 0;
        if (call_guest_fn(&ctx->workers[0], ctx->theme_copy.key, ev_addr, model_addr, 0, KEY_INSN_LIMIT, &handled) == UC_ERR_OK) {
            if ((handled & 0xFFu) != 0) {
                ctx->settings_dirty = true;
                return;
            }
        }
    }

    int vis[NCT_SIM_MAX_TABS];
    int vis_n = visible_tab_indices(ctx, vis, NCT_SIM_MAX_TABS);
    if (vis_n <= 0) return;

    int cur_meta_idx = find_tab_by_id(ctx, ctx->current_page);
    const NCTSimTabMeta *cur_tab = &ctx->info.tabs[cur_meta_idx];

    if (key == NCG_K_BACK && action == NCG_A_CLICK) {
        if (ctx->in_focus) {
            ctx->in_focus = false;
            ctx->settings_dirty = true;
        } else if (ctx->current_page != ctx->info.home_tab_id) {
            ctx->page_from = ctx->current_page;
            ctx->current_page = ctx->info.home_tab_id;
            ctx->page_dir = -1;
            ctx->page_anim_t = 0.0f;
            ctx->settings_dirty = true;
        }
        return;
    }

    if (key == NCG_K_ROLLER && action == NCG_A_CLICK) {
        if (!ctx->in_focus && cur_tab->focus) {
            ctx->in_focus = true;
            ctx->focus_item = 0;
            ctx->settings_dirty = true;
        } else if (ctx->in_focus && cur_tab->items > 0) {
            ctx->pending_pick = (int8_t)ctx->focus_item;
            ctx->settings_dirty = true;
        } else if (cur_tab->kind == NCG_LP_MUSIC) {
            if (ctx->cb.on_action) ctx->cb.on_action(ctx->cb.user_data, 3 /* MEDIA_TOGGLE */, 0);
        }
        return;
    }

    if (key == NCG_K_ROLLER && action == NCG_A_SCROLL && delta != 0) {
        if (ctx->in_focus && cur_tab->items > 0) {
            int next_item = (int)ctx->focus_item + (int)delta;
            if (next_item < 0) next_item = 0;
            if (next_item >= cur_tab->items) next_item = cur_tab->items - 1;
            ctx->focus_item = (uint8_t)next_item;
            ctx->settings_dirty = true;
        } else {
            int cur_vis = 0;
            for (int i = 0; i < vis_n; i++) {
                if (ctx->info.tabs[vis[i]].id == ctx->current_page) {
                    cur_vis = i;
                    break;
                }
            }
            int next_vis = (cur_vis + (delta > 0 ? 1 : -1) + vis_n) % vis_n;
            nct_sim_select_tab_index(ctx, vis[next_vis]);
        }
    }
}

/* ============================================================================
 * Model Population & Multi-Core Frame Rendering
 * ============================================================================ */

static float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static void populate_model(NCTSimContext *ctx, const NCTSimInput *in, float dt, bool force_full) {
    GuestModelArena *a = ctx->model_mem;
    uint32_t changed = force_full || !ctx->has_prev_input || ctx->settings_dirty ? NCG_M_ALL : 0u;
    ctx->settings_dirty = false;

    const NCTSimInput *p = &ctx->prev_input;
    if (ctx->has_prev_input) {
        if ((int)lroundf(in->speed_kmh) != (int)lroundf(p->speed_kmh) || in->mph != p->mph) changed |= NCG_M_SPEED;
        if (in->warn_kmh != p->warn_kmh) changed |= NCG_M_OVER;
        if (in->gear_slot != p->gear_slot || in->gear_mark != p->gear_mark || strcmp(in->gear_name, p->gear_name) != 0) changed |= NCG_M_GEAR;
        if (in->lights != p->lights || in->abs_state != p->abs_state || in->abs_work != p->abs_work) changed |= NCG_M_LIGHTS;
        if (in->ride_state != p->ride_state || in->parked != p->parked) changed |= NCG_M_RIDE;
        if (fabsf(in->power_w - p->power_w) >= 10.0f || in->regen_set != p->regen_set) changed |= NCG_M_POWER;
        if (in->nitro_on != p->nitro_on || in->nitro_ready != p->nitro_ready || fabsf(in->nitro_level - p->nitro_level) >= 0.01f) changed |= NCG_M_NITRO;
        if (in->full_level != p->full_level) changed |= NCG_M_FULL;
        if (in->battery_pct != p->battery_pct || fabsf(in->range_km - p->range_km) >= 0.1f || in->battery_temp != p->battery_temp) changed |= NCG_M_BATTERY;
        if (in->charging != p->charging || in->battery_full != p->battery_full || in->charge_min != p->charge_min) changed |= NCG_M_CHARGE;
        if (in->trip_seconds != p->trip_seconds || fabsf(in->trip_km - p->trip_km) >= 0.01f) changed |= NCG_M_TRIP;
        if (fabsf(in->tire_bar_front - p->tire_bar_front) >= 0.01f || fabsf(in->tire_bar_rear - p->tire_bar_rear) >= 0.01f) changed |= NCG_M_TIRE;
        if (in->clock_min != p->clock_min) changed |= NCG_M_CLOCK;
        if (in->weather != p->weather || in->night != p->night || fabsf(in->temp_c - p->temp_c) >= 0.1f || in->gsm != p->gsm || in->gps != p->gps) changed |= NCG_M_ENV;
        if (in->media_playing != p->media_playing || in->media_card != p->media_card || strcmp(in->media_title, p->media_title) != 0 || strcmp(in->media_artist, p->media_artist) != 0) changed |= NCG_M_MEDIA;
        if (strcmp(in->media_lyric, p->media_lyric) != 0) changed |= NCG_M_LYRIC;
        if (in->nav_on != p->nav_on || in->nav_turn != p->nav_turn || in->nav_card != p->nav_card || in->nav_step_m != p->nav_step_m || strcmp(in->nav_road, p->nav_road) != 0) changed |= NCG_M_NAV;
        if (in->call_state != p->call_state || in->call_seconds != p->call_seconds) changed |= NCG_M_CALL;
        if (in->alert_active != p->alert_active || in->alert_level != p->alert_level || in->fault_code != p->fault_code || strcmp(in->alert_text, p->alert_text) != 0) changed |= NCG_M_ALERT;
        if (in->minimal_mode != p->minimal_mode || in->high_contrast != p->high_contrast || in->text_size != p->text_size) changed |= NCG_M_PERSONAL;
    }

    /* Advance ages & animations */
    ctx->idle_age += dt;
    ctx->ride_age = (ctx->has_prev_input && in->ride_state != p->ride_state) ? 0.0f : (ctx->ride_age + dt);
    ctx->gear_age = (ctx->has_prev_input && in->gear_slot != p->gear_slot) ? 0.0f : (ctx->gear_age + dt);
    ctx->still_age = (in->speed_kmh < 0.5f) ? (ctx->still_age + dt) : 0.0f;
    ctx->title_age = (ctx->has_prev_input && strcmp(in->media_title, p->media_title) != 0) ? 0.0f : (ctx->title_age + dt);
    ctx->lyric_age = (ctx->has_prev_input && strcmp(in->media_lyric, p->media_lyric) != 0) ? 0.0f : (ctx->lyric_age + dt);
    ctx->road_age  = (ctx->has_prev_input && strcmp(in->nav_road, p->nav_road) != 0) ? 0.0f : (ctx->road_age + dt);
    ctx->nitro_age = in->nitro_on ? ((ctx->has_prev_input && !p->nitro_on) ? 0.0f : ctx->nitro_age + dt) : NCG_NEVER;
    ctx->full_age  = (in->full_level > 0) ? ((ctx->has_prev_input && p->full_level == 0) ? 0.0f : ctx->full_age + dt) : NCG_NEVER;
    ctx->batt_full_age = in->battery_full ? ((ctx->has_prev_input && !p->battery_full) ? 0.0f : ctx->batt_full_age + dt) : NCG_NEVER;
    ctx->call_age  = (ctx->has_prev_input && in->call_state != p->call_state) ? 0.0f : (ctx->call_age + dt);
    ctx->alert_age = in->alert_active ? ((ctx->has_prev_input && !p->alert_active) ? 0.0f : ctx->alert_age + dt) : NCG_NEVER;

    if (ctx->page_anim_t < 1.0f) {
        ctx->page_anim_t = clampf(ctx->page_anim_t + dt * 4.5f, 0.0f, 1.0f);
        changed |= NCG_M_PAGE;
    }

    /* Turn signal blink cadence (0.75s cycle) */
    ctx->turn_timer += dt;
    if (ctx->turn_timer >= 0.75f) ctx->turn_timer -= 0.75f;
    float turn_prog = ctx->turn_timer < 0.42f ? (ctx->turn_timer / 0.42f) : -1.0f;
    if (in->lights & (NCG_L_LEFT | NCG_L_RIGHT | NCG_L_HAZARD)) {
        changed |= NCG_M_LIGHTS;
    }

    /* Append power/speed history every 1s */
    ctx->hist_accum += dt;
    if (ctx->hist_accum >= 1.0f) {
        ctx->hist_accum -= 1.0f;
        memmove(&a->drive.hist_out[0], &a->drive.hist_out[1], (NCG_HIST_N - 1) * sizeof(int16_t));
        memmove(&a->drive.hist_in[0], &a->drive.hist_in[1], (NCG_HIST_N - 1) * sizeof(int16_t));
        memmove(&a->drive.hist_speed[0], &a->drive.hist_speed[1], (NCG_HIST_N - 1) * sizeof(int16_t));
        a->drive.hist_out[NCG_HIST_N - 1] = in->power_w >= 0 ? (int16_t)in->power_w : 0;
        a->drive.hist_in[NCG_HIST_N - 1] = in->power_w < 0 ? (int16_t)(-in->power_w) : 0;
        a->drive.hist_speed[NCG_HIST_N - 1] = (int16_t)lroundf(in->speed_kmh);
        if (a->drive.hist_n < NCG_HIST_N) a->drive.hist_n++;
        changed |= NCG_M_HIST;
    }

    /* 1. Car */
    ncg_g_car_t *c = &a->car;
    float accel = (ctx->has_prev_input && dt > 0.001f) ? (in->speed_kmh - p->speed_kmh) / dt : 0.0f;
    c->speed = in->speed_kmh;
    c->speed_i = (int16_t)lroundf(in->mph ? (in->speed_kmh * 0.621371f) : in->speed_kmh);
    c->warn_kmh = in->warn_kmh;
    c->accel = clampf(accel, -40.0f, 40.0f);
    c->real_speed = in->speed_kmh;
    c->speed_max = 120.0f;
    c->unit_text = GUEST_MODEL_BASE + (uint32_t)(in->mph ? offsetof(GuestModelArena, unit_mph) : offsetof(GuestModelArena, unit_kmh));
    c->mph = in->mph;
    c->overspeed = (in->warn_kmh > 0 && in->speed_kmh > (float)in->warn_kmh);
    c->over_kmh = c->overspeed ? (in->speed_kmh - (float)in->warn_kmh) : 0.0f;
    c->a_over.v = c->overspeed ? 1.0f : 0.0f;
    c->a_over.t = c->a_over.v;
    c->a_over.raw = c->a_over.v;
    if (c->overspeed) changed |= NCG_M_OVER;
    c->ride = in->ride_state;
    c->ride_age = ctx->ride_age;
    c->a_ride.to = in->ride_state;
    c->a_ride.t = 1.0f;
    c->a_ride.raw = 1.0f;
    c->still = ctx->still_age;
    c->parked = in->parked;
    snprintf(c->gear_name, sizeof(c->gear_name), "%s", in->gear_name);
    c->gear_kind = in->gear_kind;
    c->gear_mark = in->gear_mark;
    c->gear_park = (in->gear_mark == 'P' || in->gear_mark == 'H') && !in->charging;
    c->gear_slot = in->gear_slot;
    c->ride_slot = in->gear_slot >= 0 ? in->gear_slot : 8;
    c->gear_palette = 0;
    c->a_gear.to = (uint8_t)(in->gear_slot + 1);
    c->a_gear.t = clampf(ctx->gear_age / 0.25f, 0.0f, 1.0f);
    c->a_gear.raw = c->a_gear.t;
    c->a_gear.active = c->a_gear.t < 1.0f;
    c->gear_age = ctx->gear_age;
    c->lights = in->lights;
    c->lights_ok = true;
    c->turn[0] = (in->lights & (NCG_L_LEFT | NCG_L_HAZARD)) ? turn_prog : -1.0f;
    c->turn[1] = (in->lights & (NCG_L_RIGHT | NCG_L_HAZARD)) ? turn_prog : -1.0f;
    c->abs = in->abs_state;
    c->abs_work = in->abs_work;
    c->fault_ok = true;
    c->fault = in->fault_code;
    c->odo_km = in->odo_km;
    c->tire_bar[0] = in->tire_bar_front;
    c->tire_bar[1] = in->tire_bar_rear;
    c->tire_c[0] = in->tire_c_front;
    c->tire_c[1] = in->tire_c_rear;
    c->heated = 1;
    c->handle_tip = 0;
    c->seat = 1;
    c->auto_off_s = NCG_NONE;

    /* 2. Drive */
    ncg_g_drive_t *d = &a->drive;
    float pmax = in->power_max > 100.0f ? in->power_max : 4000.0f;
    float pmin = in->power_min < -100.0f ? in->power_min : -1500.0f;
    d->power_ok = true;
    d->power = in->power_w;
    d->power_max = pmax;
    d->power_min = pmin;
    d->out = in->power_w > 0.0f ? clampf(in->power_w / pmax, 0.0f, 1.0f) : 0.0f;
    d->regen = in->power_w < 0.0f ? clampf(in->power_w / pmin, 0.0f, 1.0f) : 0.0f;
    d->ratio = in->power_w >= 0.0f ? d->out : -d->regen;
    d->regen_on = in->power_w < -60.0f;
    if (d->out > d->peak) d->peak = d->out;
    if (d->peak < 0.35f) d->peak = 0.78f;
    d->regen_set = in->regen_set;
    d->allowed = !in->parked && !(in->lights & NCG_L_BRAKE) && !(in->alert_active && in->alert_level >= 2);
    d->full_level = in->full_level;
    d->full_age = ctx->full_age;
    d->full_kick_age = ctx->full_age;
    d->a_full.v = in->full_level > 0 ? 1.0f : 0.0f;
    d->a_full.t = d->a_full.v;
    d->a_full.raw = d->a_full.v;
    d->nitro_src = 2; /* NCG_NSRC_SIM */
    d->nitro_state = in->nitro_ready ? 4 : 5; /* READY / RECOVERING */
    d->nitro_live = true;
    d->nitro_on = in->nitro_on;
    d->nitro_ready = in->nitro_ready;
    d->nitro_level = clampf(in->nitro_level, 0.0f, 1.0f);
    d->nitro_cool = in->nitro_ready ? 0.0f : 5.0f;
    d->nitro_age = ctx->nitro_age;
    d->nitro_progress = in->nitro_on ? clampf(ctx->nitro_age / 6.0f, 0.0f, 1.0f) : -1.0f;
    d->nitro_len = 0.0f;
    d->burst_age = (in->nitro_on && ctx->nitro_age > 4.5f) ? (ctx->nitro_age - 4.5f) : NCG_NEVER;
    d->a_nitro.v = in->nitro_on ? 1.0f : 0.0f;
    d->a_nitro.t = d->a_nitro.v;
    d->a_nitro.raw = d->a_nitro.v;
    if (in->nitro_on) changed |= NCG_M_NITRO;

    /* 3. Battery */
    ncg_g_battery_t *b = &a->battery;
    b->pct = in->battery_pct;
    b->range_km = in->range_km;
    b->temp = in->battery_temp;
    b->packs = 1;
    b->pack_in_use = 1;
    b->pack_slot[0] = 1;
    b->pack_pct[0] = in->battery_pct;
    b->charging = in->charging;
    b->full = in->battery_full;
    b->trickle = false;
    b->charger_bad = false;
    b->charge_min = in->charging ? in->charge_min : NCG_NONE;
    b->charge_est = true;
    b->full_age = ctx->batt_full_age;

    /* 4. Trip */
    ncg_g_trip_t *tr = &a->trip;
    tr->seconds = in->trip_seconds;
    tr->km = in->trip_km;
    tr->avg = in->trip_avg;
    tr->top = in->trip_top > in->speed_kmh ? in->trip_top : in->speed_kmh;
    tr->wh = in->trip_wh;
    tr->wh_per_km = in->trip_km > 0.1f ? (in->trip_wh / in->trip_km) : 32.0f;

    /* 5. Environment */
    ncg_g_env_t *e = &a->env;
    e->clock_min = in->clock_min;
    e->year = in->year;
    e->month = in->month;
    e->day = in->day;
    e->sunrise_min = 390;
    e->sunset_min = 1110;
    e->sun_ok = true;
    e->phase = in->night ? 4 : 2; /* NIGHT / DAY */
    e->phase_t = 0.5f;
    e->daylight = in->night ? 0.08f : 0.92f;
    e->night = in->night;
    e->temp_c = in->temp_c;
    e->weather = in->weather;
    e->weather_code = in->weather;
    e->weather_lv = in->weather_lv;
    e->a_wx.to = in->weather;
    e->a_wx.t = 1.0f;
    e->a_wx.raw = 1.0f;
    e->uvi = in->uvi;
    e->weather_warn = 0;
    e->light = in->night ? 40 : 850;
    e->gsm = in->gsm;
    e->gps = in->gps;

    /* 6. Media */
    ncg_g_media_t *md = &a->media;
    md->link = in->media_link;
    md->session = in->media_link && in->media_title[0] != '\0';
    md->playing = in->media_playing && md->session;
    md->lyric_on = md->session && in->media_lyric[0] != '\0';
    md->lyric_idle = false;
    snprintf(md->title, sizeof(md->title), "%s", in->media_title);
    snprintf(md->artist, sizeof(md->artist), "%s", in->media_artist);
    md->title_age = ctx->title_age;
    snprintf(md->lyric, sizeof(md->lyric), "%s", in->media_lyric);
    snprintf(md->lyric_prev, sizeof(md->lyric_prev), "%s", in->media_lyric_prev);
    md->lyric_age = ctx->lyric_age;
    md->a_lyric.t = clampf(ctx->lyric_age / 0.35f, 0.0f, 1.0f);
    md->a_lyric.raw = md->a_lyric.t;
    md->pos_s = in->media_pos_s;
    md->len_s = in->media_len_s > 0 ? in->media_len_s : 240;
    md->cover_id = in->media_cover_id;
    md->volume = in->media_volume;
    md->card = in->media_card && md->session;
    md->a_card.v = md->card ? 1.0f : 0.0f;
    md->a_card.t = md->a_card.v;
    md->a_card.raw = md->a_card.v;
    md->skip_age = NCG_NEVER;
    md->skip_dir = 0;

    /* 7. Navigation */
    ncg_g_nav_t *nv = &a->nav;
    nv->on = in->nav_on;
    nv->turn = in->nav_turn;
    nv->card = in->nav_on ? in->nav_card : 0;
    nv->lights = in->nav_lights;
    nv->step_m = in->nav_step_m;
    nv->left_m = in->nav_left_m;
    nv->left_s = in->nav_left_s;
    nv->total_m = in->nav_total_m > 0 ? in->nav_total_m : 5200;
    snprintf(nv->road, sizeof(nv->road), "%s", in->nav_road);
    nv->road_age = ctx->road_age;

    /* 8. Call */
    ncg_g_call_t *cl = &a->call;
    cl->state = in->call_state;
    cl->age = ctx->call_age;
    cl->anim.to = in->call_state;
    cl->anim.t = 1.0f;
    cl->anim.raw = 1.0f;
    cl->anim.v = in->call_state != 0 ? 1.0f : 0.0f;
    cl->seconds = in->call_seconds;
    snprintf(cl->name, sizeof(cl->name), "%s", in->call_name);
    snprintf(cl->number, sizeof(cl->number), "%s", in->call_number);
    cl->volume = in->media_volume;

    /* 9. Alerts & Hints */
    ncg_g_alerts_t *al = &a->alerts;
    memset(al->item, 0, sizeof(al->item));
    if (in->alert_active) {
        al->n = 1;
        al->top = 0;
        al->danger = in->alert_level >= 2 ? 0 : -1;
        al->last_level = in->alert_level;
        al->item[0].kind = in->alert_kind;
        al->item[0].level = in->alert_level;
        al->item[0].fresh = ctx->alert_age < 0.05f;
        al->item[0].acked = false;
        al->item[0].param = in->alert_param;
        al->item[0].age = ctx->alert_age;
        snprintf(al->item[0].text, sizeof(al->item[0].text), "%s", in->alert_text);
        snprintf(al->last_text, sizeof(al->last_text), "%s", in->alert_text);
        al->a_top.v = 1.0f;
        al->a_top.t = 1.0f;
        al->a_top.raw = 1.0f;
        if (in->alert_level >= 2) changed |= NCG_M_ALERT;
    } else {
        al->n = 0;
        al->top = -1;
        al->danger = -1;
        al->a_top.v = 0.0f;
        al->a_top.t = 0.0f;
        al->a_top.raw = 0.0f;
    }
    al->hint_n = 0;
    al->a_hint.v = 0.0f;

    /* 10. UI & Tabs */
    ncg_g_ui_t *ui = &a->ui;
    ui->page = ctx->current_page;
    ui->page_dir = ctx->page_dir;
    ui->a_page.from = ctx->page_from;
    ui->a_page.to = ctx->current_page;
    ui->a_page.active = ctx->page_anim_t < 1.0f;
    ui->a_page.raw = ctx->page_anim_t;
    ui->a_page.t = 1.0f - (1.0f - ctx->page_anim_t) * (1.0f - ctx->page_anim_t);
    ui->public_page = 0;
    ui->public_k = 0.0f;
    ui->focus = ctx->in_focus;
    ui->a_focus.v = ctx->in_focus ? 1.0f : 0.0f;
    ui->a_focus.t = ui->a_focus.v;
    ui->item = ctx->focus_item;
    ui->a_item.to = ctx->focus_item;
    ui->a_item.t = 1.0f;
    ui->pick = ctx->pending_pick;
    ctx->pending_pick = -1;
    ui->idle_age = ctx->idle_age;
    ui->vol_age = NCG_NEVER;
    ui->vol_dir = 0;
    ui->system_cards = 0;
    ui->pages = 0x3FFFu;

    int vis[NCT_SIM_MAX_TABS];
    int vis_n = visible_tab_indices(ctx, vis, NCT_SIM_MAX_TABS);
    ui->tabs.count = (uint8_t)vis_n;
    ui->tabs.active = 0;
    ui->tabs.custom = false;
    ui->tabs.focus = ctx->in_focus;
    for (int i = 0; i < vis_n; i++) {
        ui->tabs.kind[i] = ctx->info.tabs[vis[i]].kind;
        ui->tabs.id[i] = ctx->info.tabs[vis[i]].id;
        if (ctx->info.tabs[vis[i]].id == ctx->current_page) {
            ui->tabs.active = (uint8_t)i;
        }
    }
    ui->tabs.pos = (float)ui->tabs.active;

    /* 11. Personalization */
    ncg_g_personal_t *ps = &a->personal;
    ps->slot[0].kind = 0;
    ps->slot[0].valid = true;
    snprintf(ps->slot[0].label, sizeof(ps->slot[0].label), "续航");
    snprintf(ps->slot[0].value, sizeof(ps->slot[0].value), "%.0f", in->range_km);
    snprintf(ps->slot[0].unit, sizeof(ps->slot[0].unit), "km");
    ps->slot[0].ratio = clampf((float)in->battery_pct / 100.0f, 0.0f, 1.0f);

    ps->slot[1].kind = 0;
    ps->slot[1].valid = true;
    snprintf(ps->slot[1].label, sizeof(ps->slot[1].label), "本次");
    snprintf(ps->slot[1].value, sizeof(ps->slot[1].value), "%.1f", in->trip_km);
    snprintf(ps->slot[1].unit, sizeof(ps->slot[1].unit), "km");
    ps->slot[1].ratio = -1.0f;

    ps->text_size = in->text_size;
    ps->contrast = in->high_contrast;
    ps->minimal = in->minimal_mode;
    ps->bar_style = 0;
    ps->menu_own = false;
    ps->menu = 1.0f;
    ps->boot_mode = 2; /* OFF so simulator opens straight into live dashboard */
    ps->native_boot = false;
    ps->boot = 1.0f;
    ps->park_mode = 0;
    ps->park_rgb = 0;
    ps->unread = 1;

    /* 12. Model header + frame header */
    a->model.frame = ctx->frame_index;
    a->model.dt = dt;
    a->model.changed = changed;

    a->frame.index = ctx->frame_index;
    a->frame.t = ctx->elapsed_t;
    a->frame.dt = dt;
    a->frame.full = force_full || ctx->frame_index == 0;
    uint32_t load_pct = ctx->last_frame_us > 0 ? (uint32_t)((ctx->last_frame_us * 100ull) / 16667ull) : 35u;
    if (ctx->quality_mode == NCT_SIM_QUALITY_TURBO && load_pct < 120u) {
        load_pct = 120u;
    }
    if (load_pct > 255u) load_pct = 255u;
    a->frame.load = (uint8_t)load_pct;
    a->frame.m = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, model);

    ctx->prev_input = *in;
    ctx->has_prev_input = true;
}

typedef struct {
    NCTSimContext *ctx;
    const int *dirty_list;
    int dirty_count;
    int nworkers;
    uint32_t frame_addr;
    uint64_t frame_start_us;
    _Atomic int next_idx;
    _Atomic int has_err;
    uc_err first_err;
    uint32_t first_pc;
} DrawDispatchContext;

static void watchdog_stop_all(void *raw_ctx) {
    NCTSimContext *ctx = (NCTSimContext *)raw_ctx;
    if (!ctx->uc_api.emu_stop) return;
    for (int i = 0; i < ctx->worker_count; i++) {
        if (ctx->workers[i].uc) {
            ctx->uc_api.emu_stop(ctx->workers[i].uc);
        }
    }
}

static void draw_worker_slice_fn(void *raw_ctx, size_t widx) {
    DrawDispatchContext *dc = (DrawDispatchContext *)raw_ctx;
    NCTSimContext *ctx = dc->ctx;
    WorkerVM *w = &ctx->workers[widx];
    GuestStripArena *sa = w->strip_mem;
    uint32_t strip_addr = GUEST_STRIP_BASE + (uint32_t)offsetof(GuestStripArena, strip);

    while (true) {
        if (__c11_atomic_load(&dc->has_err, __ATOMIC_RELAXED)) break;
        if (dc->frame_start_us > 0 && monotonic_us() - dc->frame_start_us > 2500000ull) break;
        int di = __c11_atomic_fetch_add(&dc->next_idx, 1, __ATOMIC_RELAXED);
        if (di >= dc->dirty_count) break;

        int si = dc->dirty_list[di];
        uint32_t mask = ctx->pending_dirty[si] & 0x3FFFFFFFu;
        int x0 = (NCG_W - 1) - si * NCG_STRIP;
        sa->strip.x0 = x0;
        sa->strip.core = (int32_t)(widx & 1u);

        /* Split dirty bitmask into contiguous [y0, y1) spans (multiples of 16) */
        int b = 0;
        while (b < 30) {
            while (b < 30 && !(mask & (1u << b))) b++;
            if (b >= 30) break;
            int b0 = b;
            while (b < 30 && (mask & (1u << b))) b++;
            int y0 = b0 * 16;
            int y1 = b * 16;

            sa->strip.y0 = y0;
            sa->strip.y1 = y1;

            uc_err uerr = call_guest_fn(w, ctx->theme_copy.draw, dc->frame_addr, strip_addr, 0, DRAW_INSN_LIMIT, NULL);
            if (uerr != UC_ERR_OK) {
                int expected = 0;
                if (__c11_atomic_compare_exchange_strong(&dc->has_err, &expected, 1, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
                    dc->first_err = uerr;
                    ctx->uc_api.reg_read(w->uc, UC_ARM_REG_PC, &dc->first_pc);
                }
                return;
            }

            /* Row-major 32-byte burst blit from planar strip RGB into persistent 854x480 RGBA/BGRA */
            const bool bgra = ctx->fb_is_bgra;
            if (x0 >= NCG_STRIP - 1 && x0 < NCG_W) {
                const int x_left = x0 - (NCG_STRIP - 1);
                const uint8_t *r0 = sa->r + 7 * NCG_H, *r1 = sa->r + 6 * NCG_H, *r2 = sa->r + 5 * NCG_H, *r3 = sa->r + 4 * NCG_H;
                const uint8_t *r4 = sa->r + 3 * NCG_H, *r5 = sa->r + 2 * NCG_H, *r6 = sa->r + 1 * NCG_H, *r7 = sa->r;
                const uint8_t *g0 = sa->g + 7 * NCG_H, *g1 = sa->g + 6 * NCG_H, *g2 = sa->g + 5 * NCG_H, *g3 = sa->g + 4 * NCG_H;
                const uint8_t *g4 = sa->g + 3 * NCG_H, *g5 = sa->g + 2 * NCG_H, *g6 = sa->g + 1 * NCG_H, *g7 = sa->g;
                const uint8_t *b0 = sa->b + 7 * NCG_H, *b1 = sa->b + 6 * NCG_H, *b2 = sa->b + 5 * NCG_H, *b3 = sa->b + 4 * NCG_H;
                const uint8_t *b4 = sa->b + 3 * NCG_H, *b5 = sa->b + 2 * NCG_H, *b6 = sa->b + 1 * NCG_H, *b7 = sa->b;
                uint8_t *dst = ctx->rgba_fb + ((size_t)y0 * NCG_W + (size_t)x_left) * 4u;
                for (int y = y0; y < y1; y++) {
                    uint32_t row_px[8];
                    if (bgra) {
                        row_px[0] = (uint32_t)b0[y] | ((uint32_t)g0[y] << 8) | ((uint32_t)r0[y] << 16) | 0xFF000000u;
                        row_px[1] = (uint32_t)b1[y] | ((uint32_t)g1[y] << 8) | ((uint32_t)r1[y] << 16) | 0xFF000000u;
                        row_px[2] = (uint32_t)b2[y] | ((uint32_t)g2[y] << 8) | ((uint32_t)r2[y] << 16) | 0xFF000000u;
                        row_px[3] = (uint32_t)b3[y] | ((uint32_t)g3[y] << 8) | ((uint32_t)r3[y] << 16) | 0xFF000000u;
                        row_px[4] = (uint32_t)b4[y] | ((uint32_t)g4[y] << 8) | ((uint32_t)r4[y] << 16) | 0xFF000000u;
                        row_px[5] = (uint32_t)b5[y] | ((uint32_t)g5[y] << 8) | ((uint32_t)r5[y] << 16) | 0xFF000000u;
                        row_px[6] = (uint32_t)b6[y] | ((uint32_t)g6[y] << 8) | ((uint32_t)r6[y] << 16) | 0xFF000000u;
                        row_px[7] = (uint32_t)b7[y] | ((uint32_t)g7[y] << 8) | ((uint32_t)r7[y] << 16) | 0xFF000000u;
                    } else {
                        row_px[0] = (uint32_t)r0[y] | ((uint32_t)g0[y] << 8) | ((uint32_t)b0[y] << 16) | 0xFF000000u;
                        row_px[1] = (uint32_t)r1[y] | ((uint32_t)g1[y] << 8) | ((uint32_t)b1[y] << 16) | 0xFF000000u;
                        row_px[2] = (uint32_t)r2[y] | ((uint32_t)g2[y] << 8) | ((uint32_t)b2[y] << 16) | 0xFF000000u;
                        row_px[3] = (uint32_t)r3[y] | ((uint32_t)g3[y] << 8) | ((uint32_t)b3[y] << 16) | 0xFF000000u;
                        row_px[4] = (uint32_t)r4[y] | ((uint32_t)g4[y] << 8) | ((uint32_t)b4[y] << 16) | 0xFF000000u;
                        row_px[5] = (uint32_t)r5[y] | ((uint32_t)g5[y] << 8) | ((uint32_t)b5[y] << 16) | 0xFF000000u;
                        row_px[6] = (uint32_t)r6[y] | ((uint32_t)g6[y] << 8) | ((uint32_t)b6[y] << 16) | 0xFF000000u;
                        row_px[7] = (uint32_t)r7[y] | ((uint32_t)g7[y] << 8) | ((uint32_t)b7[y] << 16) | 0xFF000000u;
                    }
                    memcpy(dst, row_px, 32u);
                    dst += NCG_W * 4u;
                }
            } else {
                for (int row = 0; row < NCG_STRIP; row++) {
                    int x = x0 - row;
                    if (x < 0 || x >= NCG_W) continue;
                    const uint8_t *cr = sa->r + row * NCG_H;
                    const uint8_t *cg = sa->g + row * NCG_H;
                    const uint8_t *cb = sa->b + row * NCG_H;
                    uint8_t *dst = ctx->rgba_fb + ((size_t)y0 * NCG_W + (size_t)x) * 4u;
                    if (bgra) {
                        for (int y = y0; y < y1; y++) {
                            dst[0] = cb[y]; dst[1] = cg[y]; dst[2] = cr[y]; dst[3] = 255u;
                            dst += NCG_W * 4u;
                        }
                    } else {
                        for (int y = y0; y < y1; y++) {
                            dst[0] = cr[y]; dst[1] = cg[y]; dst[2] = cb[y]; dst[3] = 255u;
                            dst += NCG_W * 4u;
                        }
                    }
                }
            }
        }
    }
}

bool nct_sim_render_frame_ex(
    NCTSimContext *ctx,
    const NCTSimInput *input,
    float dt,
    bool force_full,
    uint8_t *out_pixels,
    int32_t out_stride,
    bool bgra,
    NCTSimFrameStats *out_stats
) {
    if (!ctx || !input) return false;
    if (dt < 0.0f) dt = 0.0f;
    if (dt > 0.1f) dt = 0.1f;

    if (ctx->fb_is_bgra != bgra) {
        ctx->fb_is_bgra = bgra;
        force_full = true;
    }

    NCTSimFrameStats st;
    memset(&st, 0, sizeof(st));
    uint64_t t_start = monotonic_us();

    /* Arm a 2.5s GCD watchdog on frame 0 only; subsequent frames check elapsed time between strips */
    dispatch_source_t watchdog = NULL;
    if (ctx->frame_index == 0) {
        watchdog = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0)
        );
        if (watchdog) {
            dispatch_source_set_timer(watchdog, dispatch_time(DISPATCH_TIME_NOW, 2500ull * NSEC_PER_MSEC), DISPATCH_TIME_FOREVER, 50ull * NSEC_PER_MSEC);
            dispatch_set_context(watchdog, ctx);
            dispatch_source_set_event_handler_f(watchdog, watchdog_stop_all);
            dispatch_resume(watchdog);
        }
    }

    bool input_unchanged = ctx->has_prev_input && (memcmp(&ctx->prev_input, input, sizeof(NCTSimInput)) == 0);
    bool allow_decouple = (ctx->quality_mode == NCT_SIM_QUALITY_TURBO) ||
                          (ctx->quality_mode == NCT_SIM_QUALITY_AUTO && ctx->auto_divisor >= 4);
    bool skip_update = (allow_decouple &&
                        !force_full &&
                        ctx->frame_index > 1 &&
                        (ctx->frame_index & 1u) == 1u &&
                        !ctx->settings_dirty &&
                        ctx->page_anim_t >= 1.0f &&
                        input_unchanged);

    uint32_t frame_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, frame);
    uint32_t dirty_addr = GUEST_MODEL_BASE + (uint32_t)offsetof(GuestModelArena, dirty);

    if (skip_update) {
        ctx->pending_dt += dt;
        ctx->model_mem->frame.index = ctx->frame_index;
        ctx->model_mem->frame.t = ctx->elapsed_t;
        ctx->model_mem->frame.full = false;
        st.update_us = 0;
    } else {
        float eff_dt = dt + ctx->pending_dt;
        ctx->pending_dt = 0.0f;
        populate_model(ctx, input, eff_dt, force_full);

        /* Clear dirty mask before update() */
        memset(&ctx->model_mem->dirty, 0, sizeof(ctx->model_mem->dirty));

        /* 1. Single-core update(frame, dirty) */
        uint64_t t_upd0 = monotonic_us();
        if (ctx->theme_copy.update != 0) {
            uc_err uerr = call_guest_fn(&ctx->workers[0], ctx->theme_copy.update, frame_addr, dirty_addr, 0, UPDATE_INSN_LIMIT, NULL);
            if (uerr != UC_ERR_OK) {
                if (watchdog) dispatch_source_cancel(watchdog);
                uint32_t pc = 0;
                ctx->uc_api.reg_read(ctx->workers[0].uc, UC_ARM_REG_PC, &pc);
                st.had_error = true;
                snprintf(st.error_message, sizeof(st.error_message), "update() 执行错误 (%d: %s @ 0x%08x)", uerr, ctx->uc_api.strerror(uerr), pc);
                if (out_stats) *out_stats = st;
                return false;
            }
        }
        uint64_t t_upd1 = monotonic_us();
        st.update_us = t_upd1 - t_upd0;

        for (int i = 0; i < NCG_STRIPS; i++) {
            ctx->pending_dirty[i] |= (ctx->model_mem->dirty.rows[i] & 0x3FFFFFFFu);
        }
    }

    if (force_full || ctx->frame_index == 0) {
        for (int i = 0; i < NCG_STRIPS; i++) {
            ctx->pending_dirty[i] = 0x3FFFFFFFu;
        }
    }

    /* Collect accumulated dirty strip indices */
    int raw_dirty[NCG_STRIPS];
    int raw_count = 0;
    for (int si = 0; si < NCG_STRIPS; si++) {
        if (ctx->pending_dirty[si] & 0x3FFFFFFFu) {
            raw_dirty[raw_count++] = si;
        }
    }

    int dirty_list[NCG_STRIPS];
    int dirty_count = 0;
    int div = 1;
    bool discrete_change = (ctx->model_mem->model.changed & (NCG_M_PAGE | NCG_M_GEAR | NCG_M_ALERT | NCG_M_CALL | NCG_M_PERSONAL)) != 0;
    if (!ctx->info.using_jit && !force_full && ctx->frame_index > 0 && !discrete_change) {
        if (ctx->quality_mode == NCT_SIM_QUALITY_SMOOTH) div = 2;
        else if (ctx->quality_mode == NCT_SIM_QUALITY_TURBO) div = 4;
        else if (ctx->quality_mode == NCT_SIM_QUALITY_AUTO) div = ctx->auto_divisor;
    }

    if (div <= 1 ||
        (div == 2 && raw_count <= 24) ||
        (div >= 4 && raw_count <= 18)) {
        memcpy(dirty_list, raw_dirty, (size_t)raw_count * sizeof(int));
        dirty_count = raw_count;
    } else {
        int mask_div = div - 1;
        static const int bayer4[4] = { 0, 2, 1, 3 };
        int phase = (div == 4)
            ? bayer4[ctx->interlace_phase & 3u]
            : (int)(ctx->interlace_phase & (uint32_t)mask_div);
        ctx->interlace_phase++;
        for (int i = 0; i < raw_count; i++) {
            int si = raw_dirty[i];
            if ((si & mask_div) == phase) dirty_list[dirty_count++] = si;
        }
        /* Ensure deferred strips still make progress even if phase hit an empty modulo */
        if (dirty_count == 0 && raw_count > 0) {
            memcpy(dirty_list, raw_dirty, (size_t)raw_count * sizeof(int));
            dirty_count = raw_count;
        }
    }
    st.dirty_strips = (uint32_t)dirty_count;

    /* 2. Multi-core atomic work-stealing draw(frame, strip) across workers */
    uint64_t t_draw0 = monotonic_us();
    DrawDispatchContext dc;
    memset(&dc, 0, sizeof(dc));
    dc.ctx = ctx;
    dc.dirty_list = dirty_list;
    dc.dirty_count = dirty_count;
    dc.frame_addr = frame_addr;
    dc.frame_start_us = t_start;
    dc.first_err = UC_ERR_OK;

    if (dirty_count > 0 && ctx->theme_copy.draw != 0) {
        int nworkers = ctx->worker_count;
        if (dirty_count <= 32 && nworkers > 3) nworkers = 3;
        if (nworkers > dirty_count) nworkers = dirty_count;
        dc.nworkers = nworkers;

        if (nworkers > 1) {
            dispatch_apply_f((size_t)nworkers, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), &dc, draw_worker_slice_fn);
        } else {
            draw_worker_slice_fn(&dc, 0);
        }
    }
    uint64_t t_draw1 = monotonic_us();
    st.draw_us = t_draw1 - t_draw0;

    if (watchdog) dispatch_source_cancel(watchdog);

    if (dc.first_err != UC_ERR_OK) {
        st.had_error = true;
        snprintf(st.error_message, sizeof(st.error_message), "draw() 执行错误 (%d: %s @ 0x%08x)", dc.first_err, ctx->uc_api.strerror(dc.first_err), dc.first_pc);
        if (out_stats) *out_stats = st;
        return false;
    }

    /* Clear pending_dirty ONLY for strips that were actually drawn this frame */
    for (int i = 0; i < dirty_count; i++) {
        ctx->pending_dirty[dirty_list[i]] = 0;
    }

    if (out_pixels) {
        const size_t row_bytes = (size_t)NCT_SIM_W * 4u;
        const size_t stride = out_stride > 0 ? (size_t)out_stride : row_bytes;
        if (stride == row_bytes) {
            memcpy(out_pixels, ctx->rgba_fb, row_bytes * NCT_SIM_H);
        } else {
            for (int y = 0; y < NCT_SIM_H; y++) {
                memcpy(out_pixels + (size_t)y * stride, ctx->rgba_fb + (size_t)y * row_bytes, row_bytes);
            }
        }
    }

    st.frame_index = ctx->frame_index;
    st.total_us = monotonic_us() - t_start;
    st.live_speed_kmh = input->speed_kmh;
    ctx->last_frame_us = st.total_us;

    if (ctx->quality_mode == NCT_SIM_QUALITY_AUTO && !force_full && !ctx->info.using_jit) {
        if (st.total_us > 15500ull && ctx->auto_divisor < 4) {
            ctx->auto_divisor = (ctx->auto_divisor < 2) ? 2 : 4;
            ctx->auto_cool_frames = 0;
        } else if (st.total_us < 9500ull && ctx->auto_divisor > 1) {
            ctx->auto_cool_frames++;
            if (ctx->auto_cool_frames >= 30) {
                ctx->auto_divisor = (ctx->auto_divisor > 2) ? 2 : 1;
                ctx->auto_cool_frames = 0;
            }
        } else {
            ctx->auto_cool_frames = 0;
        }
    }

    st.current_page = ctx->current_page;
    st.in_focus = ctx->in_focus;
    st.active_tab_index = ctx->model_mem->ui.tabs.active;

    ctx->frame_index++;
    ctx->elapsed_t += dt;

    if (out_stats) *out_stats = st;
    return true;
}

bool nct_sim_render_frame(
    NCTSimContext *ctx,
    const NCTSimInput *input,
    float dt,
    bool force_full,
    uint8_t *out_rgba,
    NCTSimFrameStats *out_stats
) {
    return nct_sim_render_frame_ex(ctx, input, dt, force_full, out_rgba, NCT_SIM_W * 4, false, out_stats);
}
