/* Plugin TCG: instrucciones de invitado ejecutadas por bloque traducido.
 * Declara lo mínimo de la API v1 para no exigir qemu-plugin.h. Solo se usa en
 * el host mediante tests/tcg_profile.py; no forma parte de la imagen. */
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

#define EXPORT __attribute__((visibility("default")))
typedef uint64_t plugin_id;
struct qemu_plugin_tb;
void qemu_plugin_register_vcpu_tb_trans_cb(plugin_id, void (*)(plugin_id, struct qemu_plugin_tb *));
size_t qemu_plugin_tb_n_insns(const struct qemu_plugin_tb *);
uint64_t qemu_plugin_tb_vaddr(const struct qemu_plugin_tb *);
void qemu_plugin_register_vcpu_tb_exec_inline(struct qemu_plugin_tb *, int, void *, uint64_t);
void qemu_plugin_register_atexit_cb(plugin_id, void (*)(plugin_id, void *), void *);

struct block { uint64_t pc, instructions, runs; struct block *next; };
static struct block *blocks;

static void translated(plugin_id id, struct qemu_plugin_tb *tb) {
    struct block *b = calloc(1, sizeof *b);
    if (!b) abort();
    b->pc = qemu_plugin_tb_vaddr(tb);
    b->instructions = qemu_plugin_tb_n_insns(tb);
    b->next = blocks;
    blocks = b;
    qemu_plugin_register_vcpu_tb_exec_inline(tb, 0 /* ADD_U64 */, &b->runs, 1);
}

static void finished(plugin_id id, void *unused) {
    const char *path = getenv("NANO_PROFILE_OUT");
    FILE *f = path ? fopen(path, "w") : NULL;
    if (!f) return;
    for (struct block *b = blocks; b; b = b->next)
        if (b->runs) fprintf(f, "%" PRIx64 " %" PRIu64 "\n", b->pc, b->instructions * b->runs);
    fclose(f);
}

EXPORT int qemu_plugin_version = 1;
EXPORT int qemu_plugin_install(plugin_id id, const void *info, int argc, char **argv) {
    qemu_plugin_register_vcpu_tb_trans_cb(id, translated);
    qemu_plugin_register_atexit_cb(id, finished, NULL);
    return 0;
}
