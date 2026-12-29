#ifndef NCT_UNICORN_LOADER_H
#define NCT_UNICORN_LOADER_H

#include "NCTSimulatorCore.h"
#include <unicorn/unicorn.h>

typedef struct {
    bool is_jit;
    void *dl_handle;
    uc_err (*open)(uc_arch arch, uc_mode mode, uc_engine **uc);
    uc_err (*close)(uc_engine *uc);
    uc_err (*ctl)(uc_engine *uc, uc_control_type control, ...);
    uc_err (*mem_map_ptr)(uc_engine *uc, uint64_t address, size_t size, uint32_t perms, void *ptr);
    uc_err (*reg_read)(uc_engine *uc, int regid, void *value);
    uc_err (*reg_write)(uc_engine *uc, int regid, const void *value);
    uc_err (*reg_read_batch)(uc_engine *uc, int *regs, void **vals, int count);
    uc_err (*reg_write_batch)(uc_engine *uc, int *regs, void *const *vals, int count);
    uc_err (*hook_add)(uc_engine *uc, uc_hook *hh, int type, void *callback, void *user_data, uint64_t begin, uint64_t end, ...);
    uc_err (*emu_start)(uc_engine *uc, uint64_t begin, uint64_t until, uint64_t timeout, size_t count);
    uc_err (*emu_stop)(uc_engine *uc);
    const char *(*strerror)(uc_err code);
} NCTUnicornAPI;

bool nct_unicorn_load_backend(bool want_jit, NCTUnicornAPI *out_api, char *err, size_t err_cap);
void nct_unicorn_unload_backend(NCTUnicornAPI *api);

#endif /* NCT_UNICORN_LOADER_H */
