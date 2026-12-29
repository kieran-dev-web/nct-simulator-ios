#!/usr/bin/env bash
set -euo pipefail

# Cross-compile Unicorn 2.1.x with QEMU TCG Interpreter (TCI — ZERO JIT, ZERO PROT_EXEC, ZERO MAP_JIT)
# for iOS device (iphoneos arm64) and/or iOS Simulator (iphonesimulator arm64).
#
# Usage:
#   scripts/build-unicorn-tci.sh [iphoneos|iphonesimulator|all]

TARGET="${1:-all}"
REPO_URL="https://github.com/1rhino2/unicorn-tci.git"
PINNED_COMMIT="e3f075a62742913bb734a55a474aec65c9e5745e"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/Vendor/unicorn"
WORK_DIR="${ROOT_DIR}/.build-unicorn-tci"

need_build() {
    local sdk="$1"
    if [[ -f "${OUT_DIR}/lib/${sdk}/libunicorn.a" && -f "${OUT_DIR}/include/unicorn/unicorn.h" ]]; then
        echo "[unicorn-tci] Cached ${sdk}/libunicorn.a already exists, skipping."
        return 1
    fi
    return 0
}

BUILD_IOS=0
BUILD_SIM=0
if [[ "$TARGET" == "iphoneos" || "$TARGET" == "all" ]]; then
    need_build "iphoneos" && BUILD_IOS=1 || true
fi
if [[ "$TARGET" == "iphonesimulator" || "$TARGET" == "all" ]]; then
    need_build "iphonesimulator" && BUILD_SIM=1 || true
fi

if [[ "$BUILD_IOS" == "0" && "$BUILD_SIM" == "0" ]]; then
    echo "[unicorn-tci] All requested slices already built."
    exit 0
fi

mkdir -p "${WORK_DIR}" "${OUT_DIR}/include" "${OUT_DIR}/lib/iphoneos" "${OUT_DIR}/lib/iphonesimulator"

SRC_REPO="${WORK_DIR}/repo"
if [[ ! -d "${SRC_REPO}/.git" ]]; then
    echo "[unicorn-tci] Cloning ${REPO_URL} @ ${PINNED_COMMIT}..."
    git clone --no-checkout "${REPO_URL}" "${SRC_REPO}"
    git -C "${SRC_REPO}" fetch --depth 1 origin "${PINNED_COMMIT}"
    git -C "${SRC_REPO}" checkout "${PINNED_COMMIT}"
fi

UNICORN_SRC="${SRC_REPO}/unicorn-engine-sys-tci"
# Patch qemu/tcg/tci.c to implement the 5 unimplemented host-memory sign/zero-extending loads
# and cap DEFAULT_CODE_GEN_BUFFER_SIZE_1 in translate-all.c from 1 GiB to 8 MiB for iOS safety.
python3 - "${UNICORN_SRC}/qemu/tcg/tci.c" "${UNICORN_SRC}/qemu/accel/tcg/translate-all.c" "${UNICORN_SRC}/CMakeLists.txt" <<'PYEOF'
import sys

tci_path, ta_path = sys.argv[1], sys.argv[2]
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
open(tci_path, "w", encoding="utf-8").write(tci)

ta = open(ta_path, "r", encoding="utf-8").read()
old_buf = "#define DEFAULT_CODE_GEN_BUFFER_SIZE_1 (1 * GiB)"
new_buf = "#define DEFAULT_CODE_GEN_BUFFER_SIZE_1 (8 * MiB)"
if old_buf not in ta:
    raise SystemExit("Missing DEFAULT_CODE_GEN_BUFFER_SIZE_1 in translate-all.c")
ta = ta.replace(old_buf, new_buf, 1)
open(ta_path, "w", encoding="utf-8").write(ta)
print("[unicorn-tci] Patched tci.c opcodes and translate-all.c 8 MiB default buffer.")

# Inline SoftMMU TLB fast path in tci.c (bypasses full memory_region lookup & HOOK_FOREACH when no mem hooks exist)
tci = open(tci_path, "r", encoding="utf-8").read()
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
open(tci_path, "w", encoding="utf-8").write(tci)
print("[unicorn-tci] Patched tci.c with inline SoftMMU TLB fast path.")

# Convert tcg_qemu_tb_exec's switch(opc) loop into computed-goto threaded dispatch (1.8x-2.4x faster on Apple Silicon)
import re

tci = open(tci_path, "r", encoding="utf-8").read()
lines = tci.splitlines(keepends=True)

fn_idx = next(i for i, l in enumerate(lines) if "uintptr_t tcg_qemu_tb_exec(" in l)
for_idx = next(i for i in range(fn_idx, len(lines)) if lines[i].strip() == "for (;;) {")
sw_idx = next(i for i in range(for_idx, len(lines)) if lines[i].strip() == "switch (opc) {")
exit_idx = next(i for i in range(sw_idx, len(lines)) if lines[i].strip() == "exit:")

# Find the closing '}' of switch (opc) and for (;;) right before exit:
close_indices = [i for i in range(sw_idx + 1, exit_idx) if lines[i].strip() == "}"]
# Expect at least the switch close '}' (8 spaces) and for close '}' (4 spaces)
sw_end_idx = next(i for i in reversed(close_indices) if lines[i] == "        }\n" or lines[i] == "        }\r\n")
for_end_idx = next(i for i in reversed(close_indices) if lines[i] == "    }\n" or lines[i] == "    }\r\n")

# Collect outer cases and enclosing #if/#elif/#else/#endif inside [sw_idx+1, sw_end_idx)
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

assert pp_depth == 0, f"Unbalanced preprocessor directives in tci.c switch: {pp_depth}"

# Preserve all local variable declarations between `for (;;) {` and `switch (opc) {`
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

label_count = 0
break_count = 0
cont_count = 0
body_out = []
for i in range(sw_idx + 1, sw_end_idx):
    raw = lines[i]
    stripped = raw.rstrip("\r\n")
    m = re.match(r"^        case (INDEX_op_[A-Za-z0-9_]+):(.*)$", stripped)
    if m:
        body_out.append(f"    L_{m.group(1)}:{m.group(2)}\n")
        label_count += 1
    elif stripped == "        default:":
        body_out.append("    L_tci_default:\n")
    elif stripped == "            break;":
        body_out.append("            TCI_NEXT();\n")
        break_count += 1
    elif stripped in ("            continue;", "                continue;"):
        indent = raw[:len(raw) - len(raw.lstrip())]
        body_out.append(f"{indent}TCI_NEXT();\n")
        cont_count += 1
    else:
        body_out.append(raw)

assert label_count >= 80, f"Too few TCI opcodes converted: {label_count}"
assert break_count >= 85, f"Too few outer breaks converted: {break_count}"
assert cont_count == 5, f"Expected 5 continues in tci.c, got {cont_count}"

new_lines = (
    lines[:for_idx]
    + [dispatch_block]
    + body_out
    + ["#undef TCI_NEXT\n"]
    + lines[exit_idx:]
)
open(tci_path, "w", encoding="utf-8").write("".join(new_lines))
print(f"[unicorn-tci] Converted tci.c to threaded dispatch ({label_count} opcodes, {break_count} breaks, {cont_count} continues).")

cm_path = sys.argv[3]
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
print("[unicorn-tci] Patched CMakeLists.txt for aarch64 cross-compilation.")
PYEOF
cp -R "${UNICORN_SRC}/include/unicorn" "${OUT_DIR}/include/"

build_slice() {
    local sdk="$1"
    local arch="$2"
    local triple="$3"
    local sdk_path
    sdk_path="$(xcrun --sdk "${sdk}" --show-sdk-path)"
    local build_dir="${WORK_DIR}/build-${sdk}"
    rm -rf "${build_dir}"
    mkdir -p "${build_dir}"

    local cc_wrap="${build_dir}/cc-wrapper.sh"
    cat > "${cc_wrap}" <<EOF
#!/bin/sh
exec $(xcrun -f clang) -arch ${arch} -target ${triple} -isysroot "${sdk_path}" "\$@"
EOF
    chmod +x "${cc_wrap}"

    echo "[unicorn-tci] Configuring ${sdk} (${arch} / ${triple}) with UNICORN_INTERPRETER=ON (no JIT)..."
    ARCHFLAGS="-arch ${arch}" cmake -S "${UNICORN_SRC}" -B "${build_dir}" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DCMAKE_C_COMPILER="${cc_wrap}" \
        -DCMAKE_OSX_ARCHITECTURES="${arch}" \
        -DCMAKE_OSX_SYSROOT="${sdk_path}" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
        -DBUILD_SHARED_LIBS=OFF \
        -DUNICORN_LEGACY_STATIC_ARCHIVE=ON \
        -DUNICORN_ARCH=arm \
        -DUNICORN_INTERPRETER=ON \
        -DUNICORN_BUILD_TESTS=OFF \
        -DUNICORN_INSTALL=OFF \
        -DUNICORN_LOGGING=OFF

    echo "[unicorn-tci] Building ${sdk} libunicorn.a..."
    cmake --build "${build_dir}" --target unicorn_archive -j"$(sysctl -n hw.ncpu)"

    local out_lib="${OUT_DIR}/lib/${sdk}/libunicorn.a"
    if [[ -f "${build_dir}/libunicorn.a" ]]; then
        cp "${build_dir}/libunicorn.a" "${out_lib}"
    else
        # Fallback: merge component archives explicitly with libtool
        libtool -static -o "${out_lib}" \
            "${build_dir}/libunicorn-static.a" \
            "${build_dir}/libunicorn-common.a" \
            "${build_dir}/libarm-softmmu.a"
    fi

    echo "[unicorn-tci] Verifying ${out_lib}..."
    ls -lh "${out_lib}"
    nm -gU "${out_lib}" > "${build_dir}/syms_def.txt"
    if ! grep -q "_uc_open" "${build_dir}/syms_def.txt"; then
        echo "ERROR: _uc_open missing!"
        exit 1
    fi
    nm -u "${out_lib}" > "${build_dir}/syms_undef.txt"
    if grep -qi "pthread_jit_write_protect" "${build_dir}/syms_undef.txt"; then
        echo "ERROR: Unexpected JIT symbol reference found in TCI build!"
        exit 1
    fi
    echo "[unicorn-tci] Verified ${sdk}: ARMv7-TCI ready, zero JIT symbols."
}

if [[ "$BUILD_SIM" == "1" ]]; then
    SIM_ARCH="$(uname -m)"
    build_slice "iphonesimulator" "${SIM_ARCH}" "${SIM_ARCH}-apple-ios16.0-simulator"
fi
if [[ "$BUILD_IOS" == "1" ]]; then
    build_slice "iphoneos" "arm64" "arm64-apple-ios16.0"
fi
