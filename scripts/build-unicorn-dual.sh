#!/usr/bin/env bash
set -euo pipefail

# Cross-compile BOTH Zero-JIT (UnicornTCI.framework) and ARM64 JIT (UnicornJIT.framework)
# dynamic frameworks for iOS (iphoneos arm64, minOS 16.0).

REPO_URL="https://github.com/1rhino2/unicorn-tci.git"
PINNED_COMMIT="e3f075a62742913bb734a55a474aec65c9e5745e"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/Vendor/unicorn"
FW_DIR="${OUT_DIR}/frameworks/iphoneos"
WORK_DIR="${ROOT_DIR}/.build-unicorn-dual"

if [[ -f "${FW_DIR}/UnicornTCI.framework/UnicornTCI" && -f "${FW_DIR}/UnicornJIT.framework/UnicornJIT" && -f "${OUT_DIR}/include/unicorn/unicorn.h" ]]; then
    echo "[unicorn-dual] Cached UnicornTCI.framework & UnicornJIT.framework already exist, skipping."
    exit 0
fi

mkdir -p "${WORK_DIR}" "${OUT_DIR}/include" "${FW_DIR}"

SRC_REPO="${WORK_DIR}/repo"
if [[ ! -d "${SRC_REPO}/.git" ]]; then
    echo "[unicorn-dual] Cloning ${REPO_URL} @ ${PINNED_COMMIT}..."
    git clone --no-checkout "${REPO_URL}" "${SRC_REPO}"
    git -C "${SRC_REPO}" fetch --depth 1 origin "${PINNED_COMMIT}"
    git -C "${SRC_REPO}" checkout "${PINNED_COMMIT}"
fi

UNICORN_SRC="${SRC_REPO}/unicorn-engine-sys-tci"

python3 - \
    "${UNICORN_SRC}/qemu/tcg/tci.c" \
    "${UNICORN_SRC}/qemu/accel/tcg/translate-all.c" \
    "${UNICORN_SRC}/qemu/include/tcg/tcg-apple-jit.h" \
    "${UNICORN_SRC}/qemu/configure" \
    "${UNICORN_SRC}/CMakeLists.txt" <<'PYEOF'
import re, sys

tci_path, ta_path, jit_h_path, cfg_path, cm_path = sys.argv[1:6]

# 1. Patch tci.c: 5 unimplemented loads + hoisted inline SoftMMU TLB fast path + computed-goto dispatch
tci = open(tci_path, "r", encoding="utf-8").read()
patches = [
    (
        "        case INDEX_op_ld8s_i32:\n            TODO();\n            break;",
        "        case INDEX_op_ld8s_i32:\n            t0 = *tb_ptr++;\n            t1 = tci_read_r(regs, &tb_ptr);\n            t2 = tci_read_s32(&tb_ptr);\n            tci_write_reg32(regs, t0, (int32_t)*(int8_t *)(t1 + t2));\n            break;"
    ),
    (
        "        case INDEX_op_ld16u_i32:\n            TODO();\n            break;",
        "        case INDEX_op_ld16u_i32:\n            t0 = *tb_ptr++;\n            t1 = tci_read_r(regs, &tb_ptr);\n            t2 = tci_read_s32(&tb_ptr);\n            tci_write_reg32(regs, t0, *(uint16_t *)(t1 + t2));\n            break;"
    ),
    (
        "        case INDEX_op_ld16s_i32:\n            TODO();\n            break;",
        "        case INDEX_op_ld16s_i32:\n            t0 = *tb_ptr++;\n            t1 = tci_read_r(regs, &tb_ptr);\n            t2 = tci_read_s32(&tb_ptr);\n            tci_write_reg32(regs, t0, (int32_t)*(int16_t *)(t1 + t2));\n            break;"
    ),
    (
        "        case INDEX_op_ld8s_i64:\n            TODO();\n            break;",
        "        case INDEX_op_ld8s_i64:\n            t0 = *tb_ptr++;\n            t1 = tci_read_r(regs, &tb_ptr);\n            t2 = tci_read_s32(&tb_ptr);\n            tci_write_reg64(regs, t0, (int64_t)*(int8_t *)(t1 + t2));\n            break;"
    ),
    (
        "        case INDEX_op_ld16s_i64:\n            TODO();\n            break;",
        "        case INDEX_op_ld16s_i64:\n            t0 = *tb_ptr++;\n            t1 = tci_read_r(regs, &tb_ptr);\n            t2 = tci_read_s32(&tb_ptr);\n            tci_write_reg64(regs, t0, (int64_t)*(int16_t *)(t1 + t2));\n            break;"
    ),
]
for old, new in patches:
    if old not in tci:
        raise SystemExit(f"Missing expected TCI snippet: {old!r}")
    tci = tci.replace(old, new, 1)

inc_target = '#include "tcg/tcg-op.h"\n'
if inc_target not in tci:
    raise SystemExit("Missing tcg/tcg-op.h include in tci.c")
tci = tci.replace(inc_target, inc_target + '#include <uc_priv.h>\n', 1)

old_softmmu = """#ifdef CONFIG_SOFTMMU
# define qemu_ld_ub \\
    helper_ret_ldub_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_leuw \\
    helper_le_lduw_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_leul \\
    helper_le_ldul_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_leq \\
    helper_le_ldq_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_beuw \\
    helper_be_lduw_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_beul \\
    helper_be_ldul_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_beq \\
    helper_be_ldq_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_st_b(X) \\
    helper_ret_stb_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_lew(X) \\
    helper_le_stw_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_lel(X) \\
    helper_le_stl_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_leq(X) \\
    helper_le_stq_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_bew(X) \\
    helper_be_stw_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_bel(X) \\
    helper_be_stl_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_beq(X) \\
    helper_be_stq_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
#else"""

new_softmmu = """#ifdef CONFIG_SOFTMMU
static inline uint8_t tci_fast_ldub(CPUArchState *env, struct uc_struct *uc, target_ulong addr, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
        if (likely(e->addr_read == (addr & TARGET_PAGE_MASK))) {
            return ldub_p((const void *)(uintptr_t)(addr + e->addend));
        }
    }
    return helper_ret_ldub_mmu(env, addr, oi, retaddr);
}
static inline uint16_t tci_fast_lduw(CPUArchState *env, struct uc_struct *uc, target_ulong addr, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 2u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(e->addr_read == (addr & TARGET_PAGE_MASK))) {
                return lduw_le_p((const void *)(uintptr_t)(addr + e->addend));
            }
        }
    }
    return helper_le_lduw_mmu(env, addr, oi, retaddr);
}
static inline uint32_t tci_fast_ldul(CPUArchState *env, struct uc_struct *uc, target_ulong addr, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 4u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(e->addr_read == (addr & TARGET_PAGE_MASK))) {
                return (uint32_t)ldl_le_p((const void *)(uintptr_t)(addr + e->addend));
            }
        }
    }
    return helper_le_ldul_mmu(env, addr, oi, retaddr);
}
static inline uint64_t tci_fast_ldq(CPUArchState *env, struct uc_struct *uc, target_ulong addr, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 8u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(e->addr_read == (addr & TARGET_PAGE_MASK))) {
                return ldq_le_p((const void *)(uintptr_t)(addr + e->addend));
            }
        }
    }
    return helper_le_ldq_mmu(env, addr, oi, retaddr);
}
static inline void tci_fast_stb(CPUArchState *env, struct uc_struct *uc, target_ulong addr, uint8_t val, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
        if (likely(tlb_addr_write(e) == (addr & TARGET_PAGE_MASK))) {
            stb_p((void *)(uintptr_t)(addr + e->addend), val);
            return;
        }
    }
    helper_ret_stb_mmu(env, addr, val, oi, retaddr);
}
static inline void tci_fast_stw(CPUArchState *env, struct uc_struct *uc, target_ulong addr, uint16_t val, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 2u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(tlb_addr_write(e) == (addr & TARGET_PAGE_MASK))) {
                stw_le_p((void *)(uintptr_t)(addr + e->addend), val);
                return;
            }
        }
    }
    helper_le_stw_mmu(env, addr, val, oi, retaddr);
}
static inline void tci_fast_stl(CPUArchState *env, struct uc_struct *uc, target_ulong addr, uint32_t val, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 4u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(tlb_addr_write(e) == (addr & TARGET_PAGE_MASK))) {
                stl_le_p((void *)(uintptr_t)(addr + e->addend), val);
                return;
            }
        }
    }
    helper_le_stl_mmu(env, addr, val, oi, retaddr);
}
static inline void tci_fast_stq(CPUArchState *env, struct uc_struct *uc, target_ulong addr, uint64_t val, TCGMemOpIdx oi, uintptr_t retaddr, bool no_hooks) {
    if (likely(no_hooks)) {
        unsigned a_bits = get_alignment_bits(get_memop(oi));
        if (likely((addr & ((1u << a_bits) - 1u)) == 0 && ((addr & ~TARGET_PAGE_MASK) + 8u) <= TARGET_PAGE_SIZE)) {
            CPUTLBEntry *e = tlb_entry(env, get_mmuidx(oi), addr);
            if (likely(tlb_addr_write(e) == (addr & TARGET_PAGE_MASK))) {
                stq_le_p((void *)(uintptr_t)(addr + e->addend), val);
                return;
            }
        }
    }
    helper_le_stq_mmu(env, addr, val, oi, retaddr);
}
# define qemu_ld_ub      tci_fast_ldub(env, tci_uc, taddr, oi, (uintptr_t)tb_ptr, tci_no_rd_hooks)
# define qemu_ld_leuw    tci_fast_lduw(env, tci_uc, taddr, oi, (uintptr_t)tb_ptr, tci_no_rd_hooks)
# define qemu_ld_leul    tci_fast_ldul(env, tci_uc, taddr, oi, (uintptr_t)tb_ptr, tci_no_rd_hooks)
# define qemu_ld_leq     tci_fast_ldq(env, tci_uc, taddr, oi, (uintptr_t)tb_ptr, tci_no_rd_hooks)
# define qemu_ld_beuw \\
    helper_be_lduw_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_beul \\
    helper_be_ldul_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_ld_beq \\
    helper_be_ldq_mmu(env, taddr, oi, (uintptr_t)tb_ptr)
# define qemu_st_b(X)    tci_fast_stb(env, tci_uc, taddr, (uint8_t)(X), oi, (uintptr_t)tb_ptr, tci_no_wr_hooks)
# define qemu_st_lew(X)  tci_fast_stw(env, tci_uc, taddr, (uint16_t)(X), oi, (uintptr_t)tb_ptr, tci_no_wr_hooks)
# define qemu_st_lel(X)  tci_fast_stl(env, tci_uc, taddr, (uint32_t)(X), oi, (uintptr_t)tb_ptr, tci_no_wr_hooks)
# define qemu_st_leq(X)  tci_fast_stq(env, tci_uc, taddr, (uint64_t)(X), oi, (uintptr_t)tb_ptr, tci_no_wr_hooks)
# define qemu_st_bew(X) \\
    helper_be_stw_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_bel(X) \\
    helper_be_stl_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
# define qemu_st_beq(X) \\
    helper_be_stq_mmu(env, taddr, X, oi, (uintptr_t)tb_ptr)
#else"""

if old_softmmu not in tci:
    raise SystemExit("Missing CONFIG_SOFTMMU block in tci.c")
tci = tci.replace(old_softmmu, new_softmmu, 1)

lines = tci.splitlines(keepends=True)
fn_idx = next(i for i, l in enumerate(lines) if "uintptr_t tcg_qemu_tb_exec(" in l)
for_idx = next(i for i in range(fn_idx, len(lines)) if lines[i].strip() == "for (;;) {")
sw_idx = next(i for i in range(for_idx, len(lines)) if lines[i].strip() == "switch (opc) {")
exit_idx = next(i for i in range(sw_idx, len(lines)) if lines[i].strip() == "exit:")
close_indices = [i for i in range(sw_idx + 1, exit_idx) if lines[i].strip() == "}"]
sw_end_idx = next(i for i in reversed(close_indices) if lines[i] == "        }\n" or lines[i] == "        }\r\n")

table_entries = ["        [0 ... 255] = &&L_tci_default,\n"]
pp_depth = 0
for i in range(sw_idx + 1, sw_end_idx):
    s = lines[i].strip()
    if s.startswith("#if"):
        table_entries.append(lines[i])
        pp_depth += 1
    elif s.startswith("#elif") or s.startswith("#else"):
        table_entries.append(lines[i])
    elif s.startswith("#endif"):
        table_entries.append(lines[i])
        pp_depth -= 1
    else:
        m = re.match(r"^        case (INDEX_op_[A-Za-z0-9_]+):$", lines[i].rstrip("\r\n"))
        if m:
            op = m.group(1)
            table_entries.append(f"        [{op}] = &&L_{op},\n")
assert pp_depth == 0

decl_lines = []
skip_getpc = False
for i in range(for_idx + 1, sw_idx):
    s = lines[i].strip()
    if s.startswith("#if defined(GETPC)"):
        skip_getpc = True
        continue
    if skip_getpc:
        if s == "#endif":
            skip_getpc = False
        continue
    if s.startswith("TCGOpcode opc") or s.startswith("tb_ptr += 2;") or s == "/* Skip opcode and size entry. */":
        continue
    decl_lines.append(lines[i])

dispatch_block = (
    "    struct uc_struct * const tci_uc = env->uc;\n"
    "    const bool tci_no_rd_hooks = !HOOK_EXISTS(tci_uc, UC_HOOK_MEM_READ) && !HOOK_EXISTS(tci_uc, UC_HOOK_MEM_READ_AFTER);\n"
    "    const bool tci_no_wr_hooks = !HOOK_EXISTS(tci_uc, UC_HOOK_MEM_WRITE);\n"
    "    (void)tci_uc; (void)tci_no_rd_hooks; (void)tci_no_wr_hooks;\n"
    "    TCGOpcode opc;\n"
    + "".join(decl_lines)
    + "#if defined(GETPC)\n"
    "#define TCI_NEXT() do { tci_tb_ptr = (uintptr_t)tb_ptr; opc = tb_ptr[0]; tb_ptr += 2; goto *tci_dispatch[opc]; } while (0)\n"
    "#else\n"
    "#define TCI_NEXT() do { opc = tb_ptr[0]; tb_ptr += 2; goto *tci_dispatch[opc]; } while (0)\n"
    "#endif\n"
    "    static const void * const tci_dispatch[256] = {\n"
    + "".join(table_entries)
    + "    };\n"
    "    TCI_NEXT();\n"
)

body_out = []
for i in range(sw_idx + 1, sw_end_idx):
    raw = lines[i]
    stripped = raw.rstrip("\r\n")
    m = re.match(r"^        case (INDEX_op_[A-Za-z0-9_]+):(.*)$", stripped)
    if m:
        body_out.append(f"    L_{m.group(1)}:{m.group(2)}\n")
    elif stripped == "        default:":
        body_out.append("    L_tci_default:\n")
    elif stripped == "            break;":
        body_out.append("            TCI_NEXT();\n")
    elif stripped in ("            continue;", "                continue;"):
        indent = raw[:len(raw) - len(raw.lstrip())]
        body_out.append(f"{indent}TCI_NEXT();\n")
    else:
        body_out.append(raw)

new_lines = lines[:for_idx] + [dispatch_block] + body_out + ["#undef TCI_NEXT\n"] + lines[exit_idx:]
open(tci_path, "w", encoding="utf-8").write("".join(new_lines))
print("[unicorn-dual] Patched tci.c.")

# 2. Patch translate-all.c: 8 MiB buffer + MAP_JIT fallback
ta = open(ta_path, "r", encoding="utf-8").read()
old_buf = "#define DEFAULT_CODE_GEN_BUFFER_SIZE_1 (1 * GiB)"
new_buf = "#define DEFAULT_CODE_GEN_BUFFER_SIZE_1 (8 * MiB)"
if old_buf not in ta:
    raise SystemExit("Missing DEFAULT_CODE_GEN_BUFFER_SIZE_1")
ta = ta.replace(old_buf, new_buf, 1)

old_mmap = """    buf = mmap(NULL, size, prot, flags, -1, 0);
    if (buf == MAP_FAILED) {
        return NULL;
    }"""
new_mmap = """    buf = mmap(NULL, size, prot, flags, -1, 0);
#if !CONFIG_TCG_INTERPRETER && defined(USE_MAP_JIT)
    if (buf == MAP_FAILED && (flags & MAP_JIT)) {
        buf = mmap(NULL, size, prot, flags & ~MAP_JIT, -1, 0);
    }
#endif
    if (buf == MAP_FAILED) {
        return NULL;
    }"""
if old_mmap not in ta:
    raise SystemExit("Missing mmap block in translate-all.c")
ta = ta.replace(old_mmap, new_mmap, 1)
open(ta_path, "w", encoding="utf-8").write(ta)
print("[unicorn-dual] Patched translate-all.c.")

# 3. Patch tcg-apple-jit.h: runtime dlsym(RTLD_DEFAULT, ...) + no SIGILL SPRR MSR reads on iOS
safe_jit_h = """#ifndef TCG_APPLE_JIT_H
#define TCG_APPLE_JIT_H

#include "assert.h"
#include "stdint.h"
#include "stdbool.h"
#include "qemu/compiler.h"

#if defined(__APPLE__) && defined(HAVE_PTHREAD_JIT_PROTECT) && (defined(__arm__) || defined(__aarch64__))
#include <dlfcn.h>

typedef bool (*uc_jit_supported_fn_t)(void);
typedef void (*uc_jit_protect_fn_t)(int);

static __thread int uc_tls_jit_exec = 1;

static inline bool uc_ios_jit_supported(void) {
    static int state = -1;
    if (state < 0) {
        uc_jit_supported_fn_t fn = (uc_jit_supported_fn_t)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_supported_np");
        state = (fn && fn()) ? 1 : 0;
    }
    return state == 1;
}

QEMU_UNUSED_FUNC static inline uint8_t thread_mask(void) { return 0; }
QEMU_UNUSED_FUNC static inline bool thread_writeable(void) { return uc_tls_jit_exec == 0; }
QEMU_UNUSED_FUNC static inline bool thread_executable(void) { return uc_tls_jit_exec != 0; }
static inline void assert_executable(bool executable) { (void)executable; }

static inline void jit_write_protect(int enabled) {
    static uc_jit_protect_fn_t fn = NULL;
    static bool resolved = false;
    if (!resolved) {
        if (uc_ios_jit_supported()) {
            fn = (uc_jit_protect_fn_t)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_np");
        }
        resolved = true;
    }
    uc_tls_jit_exec = enabled ? 1 : 0;
    if (fn) {
        fn(enabled);
    }
}

#define JIT_CALLBACK_GUARD(x)                       \\
{                                                   \\
    bool executable = uc->current_executable;       \\
    x;                                              \\
    jit_write_protect(executable);                  \\
}

#define JIT_CALLBACK_GUARD_VAR(var, x)              \\
{                                                   \\
    bool executable = uc->current_executable;       \\
    var = x;                                        \\
    jit_write_protect(executable);                  \\
}

#else

QEMU_UNUSED_FUNC static inline uint8_t thread_mask(void) { return 0; }
QEMU_UNUSED_FUNC static inline bool thread_writeable(void) { return false; }
QEMU_UNUSED_FUNC static inline bool thread_executable(void) { return false; }
static inline void assert_executable(bool executable) { (void)executable; }
static inline void jit_write_protect(int enabled) { (void)enabled; }

#define JIT_CALLBACK_GUARD(x) { (void)uc; x; }
#define JIT_CALLBACK_GUARD_VAR(var, x) { (void)uc; var = x; }

#endif
#endif
"""
open(jit_h_path, "w", encoding="utf-8").write(safe_jit_h)
print("[unicorn-dual] Patched tcg-apple-jit.h for safe iOS dlsym JIT.")

# 4. Patch qemu/configure: remove macOS-only IOKit link flag & enable HAVE_PTHREAD_JIT_PROTECT on Darwin JIT
cfg = open(cfg_path, "r", encoding="utf-8").read()
old_iokit = """  QEMU_LDFLAGS="-framework CoreFoundation -framework IOKit $QEMU_LDFLAGS"
  libs_softmmu="-F/System/Library/Frameworks -framework -framework IOKit $libs_softmmu\""""
new_iokit = """  QEMU_LDFLAGS="-framework CoreFoundation $QEMU_LDFLAGS"
  libs_softmmu="" """
if old_iokit in cfg:
    cfg = cfg.replace(old_iokit, new_iokit.rstrip(), 1)

old_pjp = """if [ "$darwin" = "yes" ]   && [ "$interpreter" = "no" ] ; then
  cat > $TMPC << EOF
#include <pthread.h>
int main() { pthread_jit_write_protect_supported_np(); return 0;}
EOF
  if ! compile_prog ""; then
    have_pthread_jit_protect='no'
  else
    have_pthread_jit_protect='yes'
  fi
fi"""
new_pjp = """if [ "$darwin" = "yes" ] && [ "$interpreter" = "no" ] ; then
  have_pthread_jit_protect='yes'
fi"""
if old_pjp not in cfg:
    raise SystemExit("Missing pthread_jit_protect check in qemu/configure")
cfg = cfg.replace(old_pjp, new_pjp, 1)
open(cfg_path, "w", encoding="utf-8").write(cfg)
print("[unicorn-dual] Patched qemu/configure.")

# 5. Patch CMakeLists.txt: pass --cpu=aarch64 when cross-compiling arm64 on Intel macOS
cm = open(cm_path, "r", encoding="utf-8").read()
old_cm = """    set(UNICORN_EXECUTION_MODE "")
    if(UNICORN_INTERPRETER)
        set(UNICORN_EXECUTION_MODE "--enable-interpreter")
    else()
        set(UNICORN_EXECUTION_MODE "--disable-interpreter")
    endif()
    execute_process(COMMAND sh ${CMAKE_CURRENT_SOURCE_DIR}/qemu/configure
        --cc=${CMAKE_C_COMPILER}"""
new_cm = """    set(UNICORN_EXECUTION_MODE "")
    if(UNICORN_INTERPRETER)
        set(UNICORN_EXECUTION_MODE "--enable-interpreter")
    else()
        set(UNICORN_EXECUTION_MODE "--disable-interpreter")
    endif()
    set(UNICORN_QEMU_CPU "")
    if(CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
        set(UNICORN_QEMU_CPU "--cpu=aarch64")
    endif()
    execute_process(COMMAND sh ${CMAKE_CURRENT_SOURCE_DIR}/qemu/configure
        --cc=${CMAKE_C_COMPILER}
        ${UNICORN_QEMU_CPU}"""
if old_cm not in cm:
    raise SystemExit("Missing qemu/configure block in CMakeLists.txt")
cm = cm.replace(old_cm, new_cm, 1)
open(cm_path, "w", encoding="utf-8").write(cm)
print("[unicorn-dual] Patched CMakeLists.txt.")
PYEOF

cp -R "${UNICORN_SRC}/include/unicorn" "${OUT_DIR}/include/"

EXP_LIST="${WORK_DIR}/uc_exports.txt"
cat > "${EXP_LIST}" <<'EOF'
_uc_open
_uc_close
_uc_ctl
_uc_mem_map_ptr
_uc_reg_read
_uc_reg_write
_uc_reg_read_batch
_uc_reg_write_batch
_uc_hook_add
_uc_emu_start
_uc_emu_stop
_uc_strerror
EOF

build_framework() {
    local mode="$1"      # TCI or JIT
    local interp="$2"    # ON or OFF
    local fw_name="Unicorn${mode}"
    local bundle_id="com.ninecockpit.nctsimulator.unicorn$(echo "$mode" | tr '[:upper:]' '[:lower:]')"
    local sdk_path
    sdk_path="$(xcrun --sdk iphoneos --show-sdk-path)"
    local build_dir="${WORK_DIR}/build-${mode}"
    rm -rf "${build_dir}"
    mkdir -p "${build_dir}"

    local cc_wrap="${build_dir}/cc-wrapper.sh"
    cat > "${cc_wrap}" <<EOF
#!/bin/sh
exec $(xcrun -f clang) -arch arm64 -target arm64-apple-ios16.0 -isysroot "${sdk_path}" "\$@"
EOF
    chmod +x "${cc_wrap}"

    echo "[unicorn-dual] Configuring ${fw_name} (UNICORN_INTERPRETER=${interp})..."
    ARCHFLAGS="-arch arm64" cmake -S "${UNICORN_SRC}" -B "${build_dir}" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DCMAKE_C_COMPILER="${cc_wrap}" \
        -DCMAKE_OSX_ARCHITECTURES="arm64" \
        -DCMAKE_OSX_SYSROOT="${sdk_path}" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
        -DBUILD_SHARED_LIBS=OFF \
        -DUNICORN_LEGACY_STATIC_ARCHIVE=ON \
        -DUNICORN_ARCH=arm \
        -DUNICORN_INTERPRETER="${interp}" \
        -DUNICORN_BUILD_TESTS=OFF \
        -DUNICORN_INSTALL=OFF \
        -DUNICORN_LOGGING=OFF

    echo "[unicorn-dual] Building ${fw_name} static archive..."
    cmake --build "${build_dir}" --target unicorn_archive -j"$(sysctl -n hw.ncpu)"

    local static_a="${build_dir}/libunicorn.a"
    if [[ ! -f "${static_a}" ]]; then
        libtool -static -o "${static_a}" \
            "${build_dir}/libunicorn-static.a" \
            "${build_dir}/libunicorn-common.a" \
            "${build_dir}/libarm-softmmu.a"
    fi

    local fw_out="${FW_DIR}/${fw_name}.framework"
    rm -rf "${fw_out}"
    mkdir -p "${fw_out}"

    echo "[unicorn-dual] Linking ${fw_name}.framework..."
    $(xcrun -f clang) -arch arm64 -target arm64-apple-ios16.0 -isysroot "${sdk_path}" \
        -dynamiclib \
        -install_name "@rpath/${fw_name}.framework/${fw_name}" \
        -Wl,-force_load,"${static_a}" \
        -Wl,-exported_symbols_list,"${EXP_LIST}" \
        -Wl,-dead_strip \
        -o "${fw_out}/${fw_name}"

    cat > "${fw_out}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>${fw_name}</string>
	<key>CFBundleIdentifier</key>
	<string>${bundle_id}</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>${fw_name}</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>16.0</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>iPhoneOS</string>
	</array>
</dict>
</plist>
EOF

    if nm -u "${fw_out}/${fw_name}" | grep -qi "pthread_jit_write_protect"; then
        echo "ERROR: Unexpected unresolved pthread_jit_write_protect in ${fw_name}!"
        exit 1
    fi
    ls -lh "${fw_out}/${fw_name}"
    echo "[unicorn-dual] Verified ${fw_name}.framework ready."
}

build_framework "TCI" "ON"
build_framework "JIT" "OFF"
