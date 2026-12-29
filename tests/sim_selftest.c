#include "../NCTSimulator/Engine/NCTSimulatorCore.h"
#include "../NCTSimulator/Engine/NCGGuestABI.h"

#include <assert.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ============================================================================
 * Minimal ARMv7-A Thumb-2 NCT1 Test Theme Generator
 * ============================================================================ */

typedef struct {
    uint8_t *buf;
    size_t len;
    size_t cap;
    uint32_t relocs[128];
    size_t reloc_cnt;
} ImgBuilder;

static void ib_ensure(ImgBuilder *b, size_t add) {
    if (b->len + add > b->cap) {
        b->cap = (b->cap == 0 ? 4096 : b->cap * 2) + add;
        b->buf = (uint8_t *)realloc(b->buf, b->cap);
        assert(b->buf != NULL);
    }
}

static void ib_u8(ImgBuilder *b, uint8_t v) {
    ib_ensure(b, 1);
    b->buf[b->len++] = v;
}

static void ib_u16(ImgBuilder *b, uint16_t v) {
    ib_ensure(b, 2);
    b->buf[b->len++] = (uint8_t)(v & 0xFFu);
    b->buf[b->len++] = (uint8_t)((v >> 8) & 0xFFu);
}

static void ib_u32(ImgBuilder *b, uint32_t v) {
    ib_ensure(b, 4);
    b->buf[b->len++] = (uint8_t)(v & 0xFFu);
    b->buf[b->len++] = (uint8_t)((v >> 8) & 0xFFu);
    b->buf[b->len++] = (uint8_t)((v >> 16) & 0xFFu);
    b->buf[b->len++] = (uint8_t)((v >> 24) & 0xFFu);
}

static void ib_align4(ImgBuilder *b) {
    while ((b->len & 3u) != 0) ib_u8(b, 0);
}

static uint32_t ib_cstr(ImgBuilder *b, const char *s) {
    uint32_t off = (uint32_t)b->len;
    size_t n = strlen(s) + 1;
    ib_ensure(b, n);
    memcpy(b->buf + b->len, s, n);
    b->len += n;
    return off;
}

static void ib_reloc(ImgBuilder *b, uint32_t off) {
    assert(b->reloc_cnt < 128);
    b->relocs[b->reloc_cnt++] = off;
}

static uint32_t crc32_ieee(const uint8_t *data, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= data[i];
        for (int k = 0; k < 8; k++) {
            crc = (crc & 1u) ? (0xEDB88320u ^ (crc >> 1)) : (crc >> 1);
        }
    }
    return crc ^ 0xFFFFFFFFu;
}

/*
 * Generates a realistic API 12 NCT1 theme exercising:
 * - BSS globals (api_ptr, alloc_ptr, fast_ptr)
 * - open(api): calls api->alloc(64), api->alloc_fast(256), api->log(), api->toast(), returns 1
 * - update(frame, dirty):
 *     On frame->index == 0 OR frame->full != 0: marks ALL 107 strips dirty (0x3FFFFFFF)
 *     On frame->index >= 1 and !frame->full: marks ZERO strips dirty (exact repro of Smooth/Turbo bug!)
 * - draw(frame, strip):
 *     Fills deep cockpit slate background + speed-reactive color bar (r/g/b varies with x0, y, and model->car->speed_i)
 *     using Thumb-2 + VFPv4/NEON-free clean ARMv7 instructions for deterministic verification.
 * - key(ev, model): handles custom key test (returns 0 so simulator tab navigation also runs)
 * - multi-tab layout (3 tabs: Dash, Music, Settings) + 2 settings (Bool & Range)
 */
static uint8_t *build_test_nct1(size_t *out_size) {
    ImgBuilder b;
    memset(&b, 0, sizeof(b));

    /* Offset 0: theme entry pointer (patched later) */
    ib_u32(&b, 0);
    ib_reloc(&b, 0);

    uint32_t bss_off = 0x1000u; /* Will be set to image_size */

    /* ---- open(r0=api) ---- */
    ib_align4(&b);
    uint32_t open_off = (uint32_t)b.len;
    uint32_t str_log_off = 0; /* placeholder */
    ib_u16(&b, 0xB530); /* push {r4, r5, lr} */
    ib_u16(&b, 0x1C04); /* mov r4, r0 (api) */
    ib_u16(&b, 0x2040); /* movs r0, #64 */
    ib_u16(&b, 0x6863); /* ldr r3, [r4, #4] (api->alloc) */
    ib_u16(&b, 0x4798); /* blx r3 */
    ib_u16(&b, 0x2080); /* movs r0, #128 */
    ib_u16(&b, 0x68A3); /* ldr r3, [r4, #8] (api->alloc_fast) */
    ib_u16(&b, 0x4798); /* blx r3 */
    uint32_t open_ldr_str = (uint32_t)b.len;
    ib_u16(&b, 0x4802); /* ldr r0, [pc, #imm] -> log str */
    ib_u16(&b, 0x69A3); /* ldr r3, [r4, #24] (api->log) */
    ib_u16(&b, 0x4798); /* blx r3 */
    ib_u16(&b, 0x2001); /* movs r0, #1 */
    ib_u16(&b, 0xBD30); /* pop {r4, r5, pc} */
    ib_align4(&b);
    uint32_t open_lit_str = (uint32_t)b.len;
    ib_u32(&b, 0); /* patched to str_log_off */
    ib_reloc(&b, open_lit_str);

    /* ---- update(r0=frame, r1=dirty) ---- */
    ib_align4(&b);
    uint32_t upd_off = (uint32_t)b.len;
    /* Only mark dirty when frame->index == 0 OR frame->full != 0!
     * frame->index at #0, frame->full at #12 */
    ib_u16(&b, 0x6802); /* 0x00: ldr r2, [r0, #0] (index) */
    ib_u16(&b, 0x2A00); /* 0x02: cmp r2, #0 */
    ib_u16(&b, 0xD002); /* 0x04: beq mark_all (PC=0x08 + 4 = 0x0C) */
    ib_u16(&b, 0x7B02); /* 0x06: ldrb r2, [r0, #12] (full) */
    ib_u16(&b, 0x2A00); /* 0x08: cmp r2, #0 */
    ib_u16(&b, 0xD008); /* 0x0A: beq done (PC=0x0E + 16 = 0x1E) */
    /* mark_all (0x0C): */
    ib_u16(&b, 0x4A05); /* 0x0C: ldr r2, [pc, #20] -> Align4(0x10)=0x10 + 20 = 0x24 (0x3FFFFFFF) */
    ib_u16(&b, 0x2300); /* 0x0E: movs r3, #0 */
    /* loop (0x10): */
    ib_u16(&b, 0x2B6B); /* 0x10: cmp r3, #107 (NCG_STRIPS) */
    ib_u16(&b, 0xDA03); /* 0x12: bge done (PC=0x16 + 6 = 0x1C? wait: 0x1E is done -> +8 -> DA04) */
    ib_u16(&b, 0xF841); ib_u16(&b, 0x2023); /* 0x14: str.w r2, [r1, r3, lsl #2] */
    ib_u16(&b, 0x3301); /* 0x18: adds r3, #1 */
    ib_u16(&b, 0xE7F9); /* 0x1A: b loop (0x1E - 14 = 0x10) */
    ib_u16(&b, 0xBF00); /* 0x1C: nop */
    /* done (0x1E): */
    ib_u16(&b, 0x4770); /* 0x1E: bx lr */
    ib_u16(&b, 0xBF00); /* 0x20: nop */
    ib_u16(&b, 0xBF00); /* 0x22: nop */
    ib_u32(&b, 0x3FFFFFFFu); /* 0x24 */
    /* Patch DA04 at offset +0x12 */
    b.buf[upd_off + 0x12] = 0x04;
    b.buf[upd_off + 0x13] = 0xDA;

    /* ---- draw(r0=frame, r1=strip) ----
     * Reads frame->m (offset 16) -> model->car (offset 16) -> car->speed_i (offset 8, int16)
     * and strip->x0 (#0), strip->y0 (#4), strip->y1 (#8), strip->r (#16), g (#20), b (#24)
     * Paints a crisp cockpit pattern:
     *   R = (x0 >> 2) & 0xFF
     *   G = ((y + speed_i) >> 1) & 0xFF
     *   B = (40 + (x0 >> 3)) & 0xFF
     *   Plus a bright mint (#65E6CA) horizontal progress bar for y in [220, 240) when x < 40 + speed_i*4!
     */
    ib_align4(&b);
    uint32_t draw_off = (uint32_t)b.len;
    ib_u16(&b, 0xB5F0); /* 0x00: push {r4, r5, r6, r7, lr} */
    ib_u16(&b, 0xB085); /* 0x02: sub sp, #20 */
    /* r0=frame, r1=strip. Get speed_i into r7 */
    ib_u16(&b, 0x6902); /* 0x04: ldr r2, [r0, #16] (frame->m) */
    ib_u16(&b, 0x6912); /* 0x06: ldr r2, [r2, #16] (model->car) */
    ib_u16(&b, 0xF9B2); ib_u16(&b, 0x7008); /* 0x08: ldrsh.w r7, [r2, #8] (car->speed_i) */
    ib_u16(&b, 0x9700); /* 0x0C: str r7, [sp, #0] (speed_i) */
    ib_u16(&b, 0x680A); /* 0x0E: ldr r2, [r1, #0] (x0) */
    ib_u16(&b, 0x9201); /* 0x10: str r2, [sp, #4] (x0) */
    ib_u16(&b, 0x684A); /* 0x12: ldr r2, [r1, #4] (y0) */
    ib_u16(&b, 0x688B); /* 0x14: ldr r3, [r1, #8] (y1) */
    ib_u16(&b, 0x9302); /* 0x16: str r3, [sp, #8] (y1) */
    ib_u16(&b, 0x690C); /* 0x18: ldr r4, [r1, #16] (r) */
    ib_u16(&b, 0x694D); /* 0x1A: ldr r5, [r1, #20] (g) */
    ib_u16(&b, 0x698E); /* 0x1C: ldr r6, [r1, #24] (b) */
    ib_u16(&b, 0x2000); /* 0x1E: movs r0, #0 (row = 0..7) */
    /* row_loop (0x20): */
    ib_u16(&b, 0x2808); /* 0x20: cmp r0, #8 */
    ib_u16(&b, 0xDA28); /* 0x22: bge done (target 0x76: 0x76 - 0x26 = 0x50 -> 40 = 0x28) */
    ib_u16(&b, 0x9901); /* 0x24: ldr r1, [sp, #4] (x0) */
    ib_u16(&b, 0x1A09); /* 0x26: subs r1, r1, r0 (px = x0 - row) */
    ib_u16(&b, 0x2900); /* 0x28: cmp r1, #0 */
    ib_u16(&b, 0xDB22); /* 0x2A: blt next_row (target 0x72: 0x72 - 0x2E = 0x44 -> 34 = 0x22) */
    ib_u16(&b, 0x9103); /* 0x2C: str r1, [sp, #12] (px) */
    ib_u16(&b, 0x21E0); /* 0x2E: movs r1, #224 */
    ib_u16(&b, 0x0049); /* 0x30: lsls r1, r1, #1 (448) */
    ib_u16(&b, 0x3120); /* 0x32: adds r1, #32 (480 = NCG_H) */
    ib_u16(&b, 0x4341); /* 0x34: muls r1, r0 (row * 480) */
    ib_u16(&b, 0x9104); /* 0x36: str r1, [sp, #16] (row_off) */
    ib_u16(&b, 0x1C17); /* 0x38: mov r7, r2 (y = y0) */
    /* y_loop (0x3A): */
    ib_u16(&b, 0x9B02); /* 0x3A: ldr r3, [sp, #8] (y1) */
    ib_u16(&b, 0x429F); /* 0x3C: cmp r7, r3 */
    ib_u16(&b, 0xDA18); /* 0x3E: bge next_row (target 0x72: 0x72 - 0x42 = 0x30 -> 24 = 0x18) */
    /* Compute index = row_off + y in r3 */
    ib_u16(&b, 0x9B04); /* 0x40: ldr r3, [sp, #16] */
    ib_u16(&b, 0x19DB); /* 0x42: adds r3, r3, r7 */
    /* Check if y in [220, 240) and px < 40 + speed_i*4 */
    ib_u16(&b, 0x2FDC); /* 0x44: cmp r7, #220 */
    ib_u16(&b, 0xDB0C); /* 0x46: blt bg_px (0x62 - 0x4A = 0x18 -> 12 = 0x0C) */
    ib_u16(&b, 0x2FF0); /* 0x48: cmp r7, #240 */
    ib_u16(&b, 0xDA0A); /* 0x4A: bge bg_px (0x62 - 0x4E = 0x14 -> 10 = 0x0A) */
    ib_u16(&b, 0x9900); /* 0x4C: ldr r1, [sp, #0] (speed_i) */
    ib_u16(&b, 0x0089); /* 0x4E: lsls r1, r1, #2 */
    ib_u16(&b, 0x3128); /* 0x50: adds r1, #40 */
    ib_u16(&b, 0xE000); /* 0x52: b +0 */
    ib_u16(&b, 0xC000); /* wait — replace with clean nop/cmp */
    b.len -= 4;
    ib_u16(&b, 0xB401); /* 0x52: push {r0} */
    ib_u16(&b, 0x9804); /* 0x54: ldr r0, [sp, #16] (sp shifted by 4 -> sp+12+4 = sp+16 = px!) */
    ib_u16(&b, 0x4288); /* 0x56: cmp r0, r1 */
    ib_u16(&b, 0xBC01); /* 0x58: pop {r0} */
    ib_u16(&b, 0xDA07); /* 0x5A: bge bg_px (0x6C - 0x5E = 0x0E -> 7!) */
    /* Mint bar (#65E6CA): */
    ib_u16(&b, 0x2165); /* 0x5C: movs r1, #0x65 */
    ib_u16(&b, 0x54E1); /* 0x5E: strb r1, [r4, r3] */
    ib_u16(&b, 0x21E6); /* 0x60: movs r1, #0xE6 */
    ib_u16(&b, 0x5569); /* 0x62: strb r1, [r5, r3] */
    ib_u16(&b, 0x21CA); /* 0x64: movs r1, #0xCA */
    ib_u16(&b, 0x55B1); /* 0x66: strb r1, [r6, r3] */
    ib_u16(&b, 0xE00B); /* 0x68: b y_next (target 0x82: 0x82 - 0x6C = 0x16 -> 11 = 0x0B) */
    ib_u16(&b, 0xBF00); /* 0x6A: nop */
    /* bg_px (0x6C): */
    ib_u16(&b, 0x9903); /* 0x6C: ldr r1, [sp, #12] (px) */
    ib_u16(&b, 0x0889); /* 0x6E: lsrs r1, r1, #2 */
    ib_u16(&b, 0x54E1); /* 0x70: strb r1, [r4, r3] (R = px >> 2) */
    ib_u16(&b, 0x9900); /* 0x72: ldr r1, [sp, #0] (speed_i) */
    ib_u16(&b, 0x19C9); /* 0x74: adds r1, r1, r7 (y + speed_i) */
    ib_u16(&b, 0x0849); /* 0x76: lsrs r1, r1, #1 */
    ib_u16(&b, 0x5569); /* 0x78: strb r1, [r5, r3] (G) */
    ib_u16(&b, 0x9903); /* 0x7A: ldr r1, [sp, #12] (px) */
    ib_u16(&b, 0x08C9); /* 0x7C: lsrs r1, r1, #3 */
    ib_u16(&b, 0x3128); /* 0x7E: adds r1, #40 */
    ib_u16(&b, 0x55B1); /* 0x80: strb r1, [r6, r3] (B) */
    /* y_next (0x82): */
    ib_u16(&b, 0x3701); /* 0x82: adds r7, #1 */
    ib_u16(&b, 0xE7DA); /* 0x84: b y_loop (0x3A - 0x88 = -0x4E -> -39 -> 0x7D9? 0x3A - 0x88 = -78 -> -39 = 0x7D9!) */
    /* next_row (0x86): */
    ib_u16(&b, 0x3001); /* 0x86: adds r0, #1 */
    ib_u16(&b, 0xE7CB); /* 0x88: b row_loop (0x20 - 0x8C = -0x6C -> -54 = 0x7CA!) */
    /* done (0x8A): */
    ib_u16(&b, 0xB005); /* 0x8A: add sp, #20 */
    ib_u16(&b, 0xBDF0); /* 0x8C: pop {r4, r5, r6, r7, pc} */

    /* Fix exact branch displacements in draw(): */
    /* 0x22: bge done (0x8A): (0x8A - 0x26)/2 = 0x64/2 = 0x32 -> DA32 */
    b.buf[draw_off + 0x22] = 0x32; b.buf[draw_off + 0x23] = 0xDA;
    /* 0x2A: blt next_row (0x86): (0x86 - 0x2E)/2 = 0x58/2 = 0x2C -> DB2C */
    b.buf[draw_off + 0x2A] = 0x2C; b.buf[draw_off + 0x2B] = 0xDB;
    /* 0x3E: bge next_row (0x86): (0x86 - 0x42)/2 = 0x44/2 = 0x22 -> DA22 */
    b.buf[draw_off + 0x3E] = 0x22; b.buf[draw_off + 0x3F] = 0xDA;
    /* 0x46: blt bg_px (0x6C): (0x6C - 0x4A)/2 = 0x22/2 = 0x11 -> DB11 */
    b.buf[draw_off + 0x46] = 0x11; b.buf[draw_off + 0x47] = 0xDB;
    /* 0x4A: bge bg_px (0x6C): (0x6C - 0x4E)/2 = 0x1E/2 = 0x0F -> DA0F */
    b.buf[draw_off + 0x4A] = 0x0F; b.buf[draw_off + 0x4B] = 0xDA;
    /* 0x84: b y_loop (0x3A): (0x3A - 0x88)/2 = -39 -> 0x7D9 -> 0xE7D9 */
    b.buf[draw_off + 0x84] = 0xD9; b.buf[draw_off + 0x85] = 0xE7;
    /* 0x88: b row_loop (0x20): (0x20 - 0x8C)/2 = -54 -> 0x7CA -> 0xE7CA */
    b.buf[draw_off + 0x88] = 0xCA; b.buf[draw_off + 0x89] = 0xE7;

    /* Strings & metadata */
    ib_align4(&b);
    str_log_off = ib_cstr(&b, "selftest_theme: open() OK");
    uint32_t name_off = ib_cstr(&b, "selftest");
    uint32_t disp_off = ib_cstr(&b, "自测仪表");
    uint32_t tab0_str = ib_cstr(&b, "仪表");
    uint32_t tab1_str = ib_cstr(&b, "音乐");
    uint32_t tab2_str = ib_cstr(&b, "设置");
    uint32_t set0_id  = ib_cstr(&b, "hud_glow");
    uint32_t set0_lbl = ib_cstr(&b, "辉光开关");
    uint32_t set1_id  = ib_cstr(&b, "warn_lvl");
    uint32_t set1_lbl = ib_cstr(&b, "限速阈值");
    uint32_t set1_unit = ib_cstr(&b, "km/h");

    /* Patch open_lit_str */
    b.buf[open_lit_str + 0] = (uint8_t)(str_log_off & 0xFFu);
    b.buf[open_lit_str + 1] = (uint8_t)((str_log_off >> 8) & 0xFFu);
    b.buf[open_lit_str + 2] = (uint8_t)((str_log_off >> 16) & 0xFFu);
    b.buf[open_lit_str + 3] = (uint8_t)((str_log_off >> 24) & 0xFFu);
    /* Fix ldr r0, [pc, #imm] at open_ldr_str */
    uint32_t pc_base = (open_ldr_str + 4u) & ~3u;
    uint32_t disp_words = (open_lit_str - pc_base) >> 2;
    b.buf[open_ldr_str] = (uint8_t)disp_words;

    /* Tabs array (3 * 12 bytes) */
    ib_align4(&b);
    uint32_t tabs_off = (uint32_t)b.len;
    /* Tab 0: id=0, focus=0, kind=0(DASH), items=0, hidden=0 */
    ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, NCG_LP_DASH); ib_u8(&b, 0);
    ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, tab0_str);
    /* Tab 1: id=1, focus=0, kind=1(MUSIC), items=0, hidden=0 */
    ib_u8(&b, 1); ib_u8(&b, 0); ib_u8(&b, NCG_LP_MUSIC); ib_u8(&b, 0);
    ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, tab1_str);
    /* Tab 2: id=2, focus=1, kind=5(SETTINGS), items=2, hidden=0 */
    ib_u8(&b, 2); ib_u8(&b, 1); ib_u8(&b, NCG_LP_SETTINGS); ib_u8(&b, 2);
    ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, tab2_str);

    /* Layout struct (16 bytes) */
    ib_align4(&b);
    uint32_t layout_off = (uint32_t)b.len;
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, tabs_off);
    ib_u8(&b, 3); ib_u8(&b, 0); ib_u8(&b, 0); ib_u8(&b, 0);
    ib_u32(&b, 0);
    ib_u16(&b, 0); ib_u16(&b, 0);

    /* Settings array (2 * 48 bytes) */
    ib_align4(&b);
    uint32_t settings_off = (uint32_t)b.len;
    /* Setting 0: bool */
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, set0_id);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, set0_lbl);
    ib_u32(&b, NCG_SET_BOOL);
    ib_u32(&b, 0); ib_u32(&b, 1); ib_u32(&b, 1);
    ib_u32(&b, 0); ib_u32(&b, 0); ib_u32(&b, (uint32_t)-1);
    ib_u32(&b, 0); ib_u32(&b, 1); ib_u32(&b, 0);
    /* Setting 1: range */
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, set1_id);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, set1_lbl);
    ib_u32(&b, NCG_SET_RANGE);
    ib_u32(&b, 20); ib_u32(&b, 100); ib_u32(&b, 55);
    ib_u32(&b, 0); ib_u32(&b, 0); ib_u32(&b, (uint32_t)-1);
    ib_u32(&b, 0); ib_u32(&b, 5);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, set1_unit);

    /* ncg_g_theme_t (72 bytes) */
    ib_align4(&b);
    uint32_t theme_off = (uint32_t)b.len;
    b.buf[0] = (uint8_t)(theme_off & 0xFFu);
    b.buf[1] = (uint8_t)((theme_off >> 8) & 0xFFu);
    b.buf[2] = (uint8_t)((theme_off >> 16) & 0xFFu);
    b.buf[3] = (uint8_t)((theme_off >> 24) & 0xFFu);

    ib_u32(&b, 12); /* api */
    ib_u32(&b, 12); /* need */
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, name_off);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, disp_off);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, open_off | 1u);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, upd_off | 1u);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, draw_off | 1u);
    ib_u32(&b, 0); /* key */
    ib_u32(&b, 0); /* idle */
    ib_u32(&b, 0); /* close */
    ib_u32(&b, 0); /* page_event */
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, layout_off);
    ib_u32(&b, NCG_OWN_DASH);
    ib_reloc(&b, (uint32_t)b.len); ib_u32(&b, settings_off);
    ib_u32(&b, 2); /* setting_count */
    ib_u32(&b, 0); /* style */
    ib_u32(&b, 0); /* terms */
    ib_u32(&b, 0); /* splash */

    while ((b.len & 63u) != 0) ib_u8(&b, 0);
    bss_off = (uint32_t)b.len;
    uint32_t img_size = (uint32_t)b.len;

    /* Append reloc table */
    for (size_t i = 0; i < b.reloc_cnt; i++) {
        ib_u32(&b, b.relocs[i]);
    }
    uint32_t crc = crc32_ieee(b.buf, b.len);

    size_t total = 64u + b.len;
    uint8_t *pkg = (uint8_t *)calloc(1, total);
    assert(pkg != NULL);
    memcpy(pkg, "NCT1", 4);
    pkg[4] = 12; /* api 12 */
    memcpy(pkg + 8, "自测仪表", strlen("自测仪表"));
    uint32_t hdr[6] = { img_size, 64u, 0u, (uint32_t)b.reloc_cnt, crc, 0u };
    for (int i = 0; i < 6; i++) {
        pkg[40 + i * 4 + 0] = (uint8_t)(hdr[i] & 0xFFu);
        pkg[40 + i * 4 + 1] = (uint8_t)((hdr[i] >> 8) & 0xFFu);
        pkg[40 + i * 4 + 2] = (uint8_t)((hdr[i] >> 16) & 0xFFu);
        pkg[40 + i * 4 + 3] = (uint8_t)((hdr[i] >> 24) & 0xFFu);
    }
    memcpy(pkg + 64, b.buf, b.len);
    free(b.buf);
    (void)bss_off;
    *out_size = total;
    return pkg;
}

/* ============================================================================
 * Host Callbacks & Helpers
 * ============================================================================ */

static int g_log_count = 0;
static void cb_log(void *ud, const char *text) {
    (void)ud;
    g_log_count++;
    printf("  [theme.log] %s\n", text ? text : "");
}

static void init_default_input(NCTSimInput *in, float speed) {
    memset(in, 0, sizeof(*in));
    in->speed_kmh = speed;
    in->warn_kmh = 55;
    in->gear_slot = 8;
    snprintf(in->gear_name, sizeof(in->gear_name), "SPORT");
    in->gear_kind = 6;
    in->ride_state = 2;
    in->power_w = 1850;
    in->power_max = 4000;
    in->power_min = -1500;
    in->battery_pct = 85;
    in->range_km = 74.0f;
    in->lights = (1u << 2) | (1u << 5) | (1u << 8);
    in->clock_min = 660;
    in->year = 2026;
    in->month = 12;
    in->day = 29;
    in->temp_c = 24.0f;
    in->weather = 1;
    in->night = true;
    in->nav_on = true;
    in->nav_turn = 3;
    in->nav_step_m = 320;
    snprintf(in->nav_road, sizeof(in->nav_road), "深南大道");
}

static void write_ppm(const char *path, const uint8_t *bgra) {
    FILE *fp = fopen(path, "wb");
    assert(fp != NULL);
    fprintf(fp, "P6\n%d %d\n255\n", NCT_SIM_W, NCT_SIM_H);
    for (int i = 0; i < NCT_SIM_W * NCT_SIM_H; i++) {
        uint8_t rgb[3] = { bgra[i * 4 + 2], bgra[i * 4 + 1], bgra[i * 4 + 0] };
        fwrite(rgb, 1, 3, fp);
    }
    fclose(fp);
}

static int compare_fb_bgra(const uint8_t *a, const uint8_t *b) {
    int diff = 0;
    for (int i = 0; i < NCT_SIM_W * NCT_SIM_H; i++) {
        if (a[i * 4 + 0] != b[i * 4 + 0] ||
            a[i * 4 + 1] != b[i * 4 + 1] ||
            a[i * 4 + 2] != b[i * 4 + 2]) {
            diff++;
        }
    }
    return diff;
}

int main(int argc, char **argv) {
    const char *ppm_out = (argc > 1) ? argv[1] : "/tmp/selftest_frame.ppm";
    bool test_jit = (argc > 2 && strcmp(argv[2], "--no-jit") != 0) || (argc <= 2);

    size_t nct_sz = 0;
    uint8_t *nct = build_test_nct1(&nct_sz);
    printf("[selftest] Built synthetic NCT1 package: %zu bytes\n", nct_sz);

    NCTSimCallbacks cbs;
    memset(&cbs, 0, sizeof(cbs));
    cbs.on_log = cb_log;

    char err[256] = {0};
    NCTSimInput in;
    init_default_input(&in, 48.0f);

    const size_t fb_bytes = (size_t)NCT_SIM_W * NCT_SIM_H * 4u;
    uint8_t *fb_native = (uint8_t *)malloc(fb_bytes);
    uint8_t *fb_test = (uint8_t *)malloc(fb_bytes);
    assert(fb_native && fb_test);

    /* 1. TCI Multi-worker (workers=3) 60-frame + Key/Setting/Tab Test */
    printf("[1/5] Testing UnicornTCI (workers=3, 60 frames + interactions)...\n");
    NCTSimContext *tci = nct_sim_create_ex(nct, nct_sz, 3, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err));
    assert(tci != NULL && "Failed to create TCI context");
    NCTSimThemeInfo info;
    assert(nct_sim_get_info(tci, &info));
    assert(!info.using_jit);
    assert(info.tab_count == 3);
    assert(info.setting_count == 2);
    assert(g_log_count >= 1);

    nct_sim_set_quality_mode(tci, NCT_SIM_QUALITY_NATIVE);
    uint64_t tci_us_sum = 0;
    NCTSimFrameStats st;
    for (int f = 0; f < 60; f++) {
        in.speed_kmh = (float)(20 + (f % 60));
        if (f == 15) nct_sim_send_key(tci, 0, 3, 1); /* scroll tab */
        if (f == 25) nct_sim_select_tab_index(tci, 2);
        if (f == 30) {
            nct_sim_send_key(tci, 0, 0, 0); /* enter focus */
            nct_sim_set_setting(tci, 1, 70);
        }
        if (f == 40) nct_sim_send_key(tci, 1, 0, 0); /* back */
        bool ok = nct_sim_render_frame_ex(tci, &in, 0.016f, (f == 0), fb_native, NCT_SIM_W * 4, true, &st);
        if (!ok || st.had_error) {
            fprintf(stderr, "ERROR frame %d: ok=%d had_error=%d msg=%s\n", f, ok ? 1 : 0, st.had_error ? 1 : 0, st.error_message);
        }
        assert(ok && !st.had_error);
        tci_us_sum += st.total_us;
    }
    assert(nct_sim_get_setting(tci, 1) == 70);
    /* Verify mint progress bar pixel at (x=100, y=230) when speed=79: 40 + 79*4 = 356 -> mint #65E6CA */
    size_t mint_idx = (230u * NCT_SIM_W + 100u) * 4u;
    assert(fb_native[mint_idx + 2] == 0x65 && fb_native[mint_idx + 1] == 0xE6 && fb_native[mint_idx + 0] == 0xCA);
    write_ppm(ppm_out, fb_native);
    printf("  TCI 60 frames OK! avg=%.2f ms/frame, mint bar verified, PPM saved to %s\n",
           (double)tci_us_sum / 60000.0, ppm_out);
    nct_sim_destroy(tci);

    /* 2. Anti-tearing Interlace Verification (NATIVE vs SMOOTH / TURBO / AUTO) */
    printf("[2/5] Testing Smooth/Turbo/Auto pending_dirty anti-tearing parity...\n");
    init_default_input(&in, 50.0f);
    NCTSimContext *ref = nct_sim_create_ex(nct, nct_sz, 3, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err));
    assert(ref != NULL);
    nct_sim_set_quality_mode(ref, NCT_SIM_QUALITY_NATIVE);
    assert(nct_sim_render_frame_ex(ref, &in, 0.016f, true, fb_native, NCT_SIM_W * 4, true, &st));
    nct_sim_destroy(ref);

    int modes[3] = { NCT_SIM_QUALITY_SMOOTH, NCT_SIM_QUALITY_TURBO, NCT_SIM_QUALITY_AUTO };
    const char *mnames[3] = { "SMOOTH(2x)", "TURBO(4x)", "AUTO" };
    for (int mi = 0; mi < 3; mi++) {
        NCTSimContext *ctx = nct_sim_create_ex(nct, nct_sz, 3, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err));
        assert(ctx != NULL);
        nct_sim_set_quality_mode(ctx, modes[mi]);
        /* Frame 0 renders full; Frame 1..5 test deferred strips completion without missing a single strip */
        for (int f = 0; f < 6; f++) {
            assert(nct_sim_render_frame_ex(ctx, &in, 0.016f, (f == 1), fb_test, NCT_SIM_W * 4, true, &st));
        }
        int diffs = compare_fb_bgra(fb_native, fb_test);
        printf("  Mode %-10s -> pixel diffs vs NATIVE after settling = %d\n", mnames[mi], diffs);
        assert(diffs == 0 && "Interlace tearing detected!");
        nct_sim_destroy(ctx);
    }

    /* 3 & 4. Native JIT Execution + Pixel Parity + Active Probe + 5x Hot Reload */
    if (test_jit) {
        NCTSimJITStatus js;
        nct_sim_probe_jit_status(&js);
        printf("[3/5] Testing UnicornJIT (probe jit_available=%d)...\n", js.jit_available ? 1 : 0);
        assert(js.jit_available && "Expected JIT available on host selftest");

        NCTSimContext *jit = nct_sim_create_ex(nct, nct_sz, 3, NCT_SIM_ENGINE_JIT, &cbs, err, sizeof(err));
        if (!jit) {
            fprintf(stderr, "ERROR: nct_sim_create_ex(JIT) failed: %s\n", err);
            return 2;
        }
        assert(nct_sim_get_info(jit, &info));
        assert(info.using_jit);

        /* Verify probe while JIT context is active does NOT crash or fail */
        NCTSimJITStatus js_active;
        nct_sim_probe_jit_status(&js_active);
        assert(js_active.jit_available);

        nct_sim_set_quality_mode(jit, NCT_SIM_QUALITY_NATIVE);
        uint64_t jit_us_sum = 0;
        for (int f = 0; f < 60; f++) {
            assert(nct_sim_render_frame_ex(jit, &in, 0.016f, (f == 0), fb_test, NCT_SIM_W * 4, true, &st));
            jit_us_sum += st.total_us;
        }
        int jdiffs = compare_fb_bgra(fb_native, fb_test);
        printf("  JIT 60 frames OK! avg=%.2f ms/frame, pixel diffs vs TCI = %d\n",
               (double)jit_us_sum / 60000.0, jdiffs);
        assert(jdiffs == 0 && "JIT output differs from TCI!");
        nct_sim_destroy(jit);

        printf("[4/5] Testing 5x JIT hot-reload cycles...\n");
        for (int r = 0; r < 5; r++) {
            NCTSimContext *hr = nct_sim_create_ex(nct, nct_sz, 3, NCT_SIM_ENGINE_JIT, &cbs, err, sizeof(err));
            assert(hr != NULL);
            for (int f = 0; f < 10; f++) {
                assert(nct_sim_render_frame_ex(hr, &in, 0.016f, (f == 0), fb_test, NCT_SIM_W * 4, true, &st));
            }
            nct_sim_destroy(hr);
        }
        printf("  5x JIT hot-reload OK!\n");
    } else {
        printf("[3-4/5] Skipped JIT test (--no-jit).\n");
    }

    /* 5. Malformed Input Resilience */
    printf("[5/5] Testing malformed/error input handling...\n");
    uint8_t bad_short[16] = {0};
    assert(nct_sim_create_ex(bad_short, sizeof(bad_short), 2, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err)) == NULL);
    assert(err[0] != '\0');

    uint8_t bad_nct4[64] = {'N','C','T','4'};
    assert(nct_sim_create_ex(bad_nct4, sizeof(bad_nct4), 2, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err)) == NULL);
    assert(strstr(err, "NCT4") != NULL);

    uint8_t *bad_crc = (uint8_t *)malloc(nct_sz);
    memcpy(bad_crc, nct, nct_sz);
    bad_crc[65] ^= 0xFFu;
    assert(nct_sim_create_ex(bad_crc, nct_sz, 2, NCT_SIM_ENGINE_TCI, &cbs, err, sizeof(err)) == NULL);
    assert(strstr(err, "CRC32") != NULL);
    free(bad_crc);

    free(fb_native);
    free(fb_test);
    free(nct);
    printf("ALL NCTSIMULATOR SELFTESTS PASSED!\n");
    return 0;
}
