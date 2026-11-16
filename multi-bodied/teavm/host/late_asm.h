/* Assembler/contract for spike.late modules. Port of teavm/late/host/late-host.mjs. */
#ifndef LATE_ASM_H
#define LATE_ASM_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t n_groups, n_types;
    uint32_t obj_idx, thr_idx, tag_type;
    uint8_t *payload;
    size_t payload_len;
    /* import name -> remapped type index, only lb* and lr_* func exports */
    char **imp_names;
    uint32_t *imp_types;
    uint32_t n_imp;
} LateContract;

int late_contract_from_wasm(const uint8_t *bytes, size_t n, LateContract *out);
void late_contract_free(LateContract *c);
/* returns 0 on success; *out_mod is malloc'd */
int late_assemble(const uint8_t *blob, size_t n, const LateContract *c,
                  uint8_t **out_mod, size_t *out_len, int *nfuncs);

#endif
