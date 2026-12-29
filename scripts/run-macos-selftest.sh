#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/.build-unicorn-host"
OUT_LIB_DIR="${WORK_DIR}/libs"
UNICORN_SRC="${WORK_DIR}/repo/unicorn-engine-sys-tci"
REPO_URL="https://github.com/1rhino2/unicorn-tci.git"
PINNED_COMMIT="e3f075a62742913bb734a55a474aec65c9e5745e"

mkdir -p "${WORK_DIR}" "${OUT_LIB_DIR}"

if [[ ! -f "${OUT_LIB_DIR}/libUnicornTCI.dylib" || ! -f "${OUT_LIB_DIR}/libUnicornJIT.dylib" || ! -f "${WORK_DIR}/include/unicorn/unicorn.h" ]]; then
    if [[ ! -d "${WORK_DIR}/repo/.git" ]]; then
        echo "[selftest] Cloning unicorn-tci for macOS host verification..."
        git clone --no-checkout "${REPO_URL}" "${WORK_DIR}/repo"
        git -C "${WORK_DIR}/repo" fetch --depth 1 origin "${PINNED_COMMIT}"
        git -C "${WORK_DIR}/repo" checkout "${PINNED_COMMIT}"
    fi

    mkdir -p "${WORK_DIR}/include"
    cp -R "${UNICORN_SRC}/include/unicorn" "${WORK_DIR}/include/"

    build_host_dylib() {
        local mode="$1"
        local interp="$2"
        local bdir="${WORK_DIR}/build-${mode}"
        rm -rf "${bdir}"
        mkdir -p "${bdir}"
        cmake -S "${UNICORN_SRC}" -B "${bdir}" \
            -DCMAKE_BUILD_TYPE=Release \
            -DBUILD_SHARED_LIBS=OFF \
            -DUNICORN_LEGACY_STATIC_ARCHIVE=ON \
            -DUNICORN_ARCH=arm \
            -DUNICORN_INTERPRETER="${interp}" \
            -DUNICORN_BUILD_TESTS=OFF \
            -DUNICORN_INSTALL=OFF \
            -DUNICORN_LOGGING=OFF
        cmake --build "${bdir}" --target unicorn_archive -j"$(sysctl -n hw.ncpu)"
        local static_a="${bdir}/libunicorn.a"
        if [[ ! -f "${static_a}" ]]; then
            libtool -static -o "${static_a}" \
                "${bdir}/libunicorn-static.a" \
                "${bdir}/libunicorn-common.a" \
                "${bdir}/libarm-softmmu.a"
        fi
        clang -dynamiclib \
            -Wl,-force_load,"${static_a}" \
            -o "${OUT_LIB_DIR}/libUnicorn${mode}.dylib"
    }

    build_host_dylib "TCI" "ON"
    build_host_dylib "JIT" "OFF"
fi

echo "[selftest] Compiling C core + sim_selftest (UBSan)..."
clang -std=gnu11 -O2 -g -Wall -Wextra -Werror \
    -Wno-unused-function -Wno-deprecated-declarations \
    -fsanitize=undefined -fno-sanitize-recover=all \
    -I"${WORK_DIR}/include" \
    -I"${ROOT_DIR}/NCTSimulator/Engine" \
    "${ROOT_DIR}/NCTSimulator/Engine/NCTSimulatorCore.c" \
    "${ROOT_DIR}/NCTSimulator/Engine/NCTUnicornLoader.c" \
    "${ROOT_DIR}/tests/sim_selftest.c" \
    -lm \
    -o "${WORK_DIR}/sim_selftest"

echo "[selftest] Compiling TCI ASan binary..."
clang -std=gnu11 -O1 -g \
    -fsanitize=address -fno-sanitize-recover=all \
    -I"${WORK_DIR}/include" \
    -I"${ROOT_DIR}/NCTSimulator/Engine" \
    "${ROOT_DIR}/NCTSimulator/Engine/NCTSimulatorCore.c" \
    "${ROOT_DIR}/NCTSimulator/Engine/NCTUnicornLoader.c" \
    "${ROOT_DIR}/tests/sim_selftest.c" \
    -lm \
    -o "${WORK_DIR}/sim_selftest_asan"

REPORT_DIR="${ROOT_DIR}/selftest-out"
mkdir -p "${REPORT_DIR}"

echo "[selftest] Running TCI + JIT full verification..."
NCT_UNICORN_LIB_DIR="${OUT_LIB_DIR}" "${WORK_DIR}/sim_selftest" "${REPORT_DIR}/selftest_frame.ppm" | tee "${REPORT_DIR}/selftest.log"

echo "[selftest] Running TCI AddressSanitizer memory check..."
ASAN_OPTIONS=detect_leaks=1 NCT_UNICORN_LIB_DIR="${OUT_LIB_DIR}" "${WORK_DIR}/sim_selftest_asan" "${REPORT_DIR}/selftest_frame.ppm" --no-jit | tee -a "${REPORT_DIR}/selftest.log"

python3 - "${REPORT_DIR}/selftest_frame.ppm" "${REPORT_DIR}/selftest_frame.png" <<'PYEOF'
import struct, sys, zlib

ppm_path, png_path = sys.argv[1], sys.argv[2]
with open(ppm_path, "rb") as f:
    magic = f.readline().strip()
    dims = f.readline().split()
    maxv = f.readline().strip()
    assert magic == b"P6" and maxv == b"255"
    w, h = int(dims[0]), int(dims[1])
    rgb = f.read(w * h * 3)
    assert len(rgb) == w * h * 3

raw_rows = b"".join(b"\x00" + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
idat = zlib.compress(raw_rows, 6)
with open(png_path, "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b""))
print(f"[selftest] Wrote {png_path} ({w}x{h})")
PYEOF
