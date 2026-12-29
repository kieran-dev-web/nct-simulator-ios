#include "NCTUnicornLoader.h"

#include <TargetConditionals.h>
#include <dlfcn.h>
#include <libgen.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#ifndef CS_DEBUGGED
#define CS_DEBUGGED 0x10000000u
#endif
#ifndef CS_OPS_STATUS
#define CS_OPS_STATUS 0u
#endif

/* Private Apple syscall declared cleanly for runtime CS_DEBUGGED detection */
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

/* Track active JIT backend count so nct_sim_probe_jit_status never fights XNU's single_jit limit */
static _Atomic int g_active_jit_backends = 0;

void nct_sim_probe_jit_status(NCTSimJITStatus *out_status) {
    if (!out_status) return;
    memset(out_status, 0, sizeof(*out_status));

#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    uint32_t cs_flags = 0;
    if (csops(getpid(), CS_OPS_STATUS, &cs_flags, sizeof(cs_flags)) == 0) {
        out_status->cs_debugged = (cs_flags & CS_DEBUGGED) != 0;
    }

    /* NEVER attempt PROT_EXEC | MAP_JIT unless CS_DEBUGGED is confirmed */
    if (out_status->cs_debugged) {
        if (__c11_atomic_load(&g_active_jit_backends, __ATOMIC_SEQ_CST) > 0) {
            out_status->map_jit_ok = true;
        } else {
            void *probe = mmap(
                NULL, 16384u,
                PROT_READ | PROT_WRITE | PROT_EXEC,
                MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT,
                -1, 0
            );
            if (probe == MAP_FAILED) {
                probe = mmap(
                    NULL, 16384u,
                    PROT_READ | PROT_WRITE | PROT_EXEC,
                    MAP_PRIVATE | MAP_ANONYMOUS,
                    -1, 0
                );
            }
            if (probe != MAP_FAILED) {
                out_status->map_jit_ok = true;
                munmap(probe, 16384u);
            }
        }
    }

    out_status->jit_available = out_status->cs_debugged && out_status->map_jit_ok;
#else
    out_status->cs_debugged = true;
    if (__c11_atomic_load(&g_active_jit_backends, __ATOMIC_SEQ_CST) > 0) {
        out_status->map_jit_ok = true;
    } else {
        void *probe = mmap(
            NULL, 16384u,
            PROT_READ | PROT_WRITE | PROT_EXEC,
            MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT,
            -1, 0
        );
        if (probe == MAP_FAILED) {
            probe = mmap(
                NULL, 16384u,
                PROT_READ | PROT_WRITE | PROT_EXEC,
                MAP_PRIVATE | MAP_ANONYMOUS,
                -1, 0
            );
        }
        if (probe != MAP_FAILED) {
            out_status->map_jit_ok = true;
            munmap(probe, 16384u);
        }
    }
    out_status->jit_available = out_status->map_jit_ok;
#endif
}

static void *open_framework_with_fallback(const char *fw_name, const char **out_dlerr) {
    const char *env_dir = getenv("NCT_UNICORN_LIB_DIR");
    if (env_dir && env_dir[0] != '\0') {
        char dylib_path[PATH_MAX];
        snprintf(dylib_path, sizeof(dylib_path), "%s/lib%s.dylib", env_dir, fw_name);
        void *eh = dlopen(dylib_path, RTLD_LOCAL | RTLD_NOW);
        if (eh) return eh;
    }

    char rpath_buf[128];
    snprintf(rpath_buf, sizeof(rpath_buf), "@rpath/%s.framework/%s", fw_name, fw_name);
    void *h = dlopen(rpath_buf, RTLD_LOCAL | RTLD_NOW);
    if (h) return h;

    /* Fallback: resolve relative to our executable's Frameworks/ directory via dladdr */
    Dl_info dli;
    memset(&dli, 0, sizeof(dli));
    if (dladdr((const void *)nct_unicorn_load_backend, &dli) != 0 && dli.dli_fname) {
        char exe_copy[PATH_MAX];
        snprintf(exe_copy, sizeof(exe_copy), "%s", dli.dli_fname);
        char *dir = dirname(exe_copy);
        if (dir) {
            char abs_path[PATH_MAX];
            snprintf(abs_path, sizeof(abs_path), "%s/Frameworks/%s.framework/%s", dir, fw_name, fw_name);
            h = dlopen(abs_path, RTLD_LOCAL | RTLD_NOW);
            if (h) return h;
        }
    }

    if (out_dlerr) {
        *out_dlerr = dlerror();
    }
    return NULL;
}

bool nct_unicorn_load_backend(bool want_jit, NCTUnicornAPI *out_api, char *err, size_t err_cap) {
    if (!out_api) return false;
    memset(out_api, 0, sizeof(*out_api));

    const char *fw_name = want_jit ? "UnicornJIT" : "UnicornTCI";
    const char *dlerr = NULL;
    void *h = open_framework_with_fallback(fw_name, &dlerr);
    if (!h) {
        if (err && err_cap > 0) {
            snprintf(err, err_cap, "加载 %s.framework 失败: %s", fw_name, dlerr ? dlerr : "unknown");
        }
        return false;
    }

    out_api->is_jit = want_jit;
    out_api->dl_handle = h;
    out_api->open = dlsym(h, "uc_open");
    out_api->close = dlsym(h, "uc_close");
    out_api->ctl = dlsym(h, "uc_ctl");
    out_api->mem_map_ptr = dlsym(h, "uc_mem_map_ptr");
    out_api->reg_read = dlsym(h, "uc_reg_read");
    out_api->reg_write = dlsym(h, "uc_reg_write");
    out_api->reg_read_batch = dlsym(h, "uc_reg_read_batch");
    out_api->reg_write_batch = dlsym(h, "uc_reg_write_batch");
    out_api->hook_add = dlsym(h, "uc_hook_add");
    out_api->emu_start = dlsym(h, "uc_emu_start");
    out_api->emu_stop = dlsym(h, "uc_emu_stop");
    out_api->strerror = dlsym(h, "uc_strerror");

    if (!out_api->open || !out_api->close || !out_api->ctl || !out_api->mem_map_ptr ||
        !out_api->reg_read || !out_api->reg_write || !out_api->reg_read_batch ||
        !out_api->reg_write_batch || !out_api->hook_add || !out_api->emu_start ||
        !out_api->emu_stop || !out_api->strerror) {
        if (err && err_cap > 0) {
            snprintf(err, err_cap, "%s.framework 缺少必要的 Unicorn 导出符号", fw_name);
        }
        dlclose(h);
        memset(out_api, 0, sizeof(*out_api));
        return false;
    }
    if (want_jit) {
        __c11_atomic_fetch_add(&g_active_jit_backends, 1, __ATOMIC_SEQ_CST);
    }
    return true;
}

void nct_unicorn_unload_backend(NCTUnicornAPI *api) {
    if (!api) return;
    if (api->is_jit && api->dl_handle) {
        __c11_atomic_fetch_sub(&g_active_jit_backends, 1, __ATOMIC_SEQ_CST);
    }
    if (api->dl_handle) {
        dlclose(api->dl_handle);
    }
    memset(api, 0, sizeof(*api));
}
