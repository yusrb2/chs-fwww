/* runtime/fwww_arena.h - Per-Request O(1) Bump-Pointer Arena Allocator */
#ifndef FWWW_ARENA_H
#define FWWW_ARENA_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Fallback heap node used only when a single request exceeds `cap`.
 * Automatically freed in `fwww_arena_reset()` so no memory leaks across requests.
 */
typedef struct fwww_arena_overflow {
    struct fwww_arena_overflow *next;
    char data[];
} fwww_arena_overflow_t;

/**
 * Per-worker fixed-capacity bump-pointer arena.
 */
typedef struct {
    char *base;
    size_t cap;
    size_t offset;
    size_t peak;
    fwww_arena_overflow_t *overflow;
} fwww_arena_t;

/**
 * Allocate the backing arena block once per worker at startup.
 * @param arena  Arena instance to initialize.
 * @param cap    Capacity in bytes (default 131072 / 128 KB).
 * @return 0 on success, -1 on invalid arguments or allocation failure.
 */
int fwww_arena_init(fwww_arena_t *arena, size_t cap);

/**
 * Allocate `size` bytes from the arena with 8-byte alignment.
 * Falls back safely to a tracked overflow block if `cap` is exceeded.
 * @param arena  Initialized arena instance.
 * @param size   Requested byte count.
 * @return 8-byte aligned pointer, or NULL on OOM.
 */
void *fwww_arena_alloc(fwww_arena_t *arena, size_t size);

/**
 * Duplicate `len` bytes from `src` into the arena and append a NUL terminator.
 * @param arena  Initialized arena instance.
 * @param src    Source byte buffer.
 * @param len    Number of bytes to copy.
 * @return NUL-terminated string inside the arena, or NULL on OOM.
 */
char *fwww_arena_dup(fwww_arena_t *arena, const char *src, size_t len);

/**
 * Reset the arena offset to `0` in O(1) at the end of each request.
 * Releases any overflow nodes allocated during that request.
 * @param arena  Arena instance to reset.
 */
void fwww_arena_reset(fwww_arena_t *arena);

/**
 * Free the arena backing block and any overflow nodes on worker shutdown.
 * @param arena  Arena instance to destroy.
 */
void fwww_arena_free(fwww_arena_t *arena);

#ifdef __cplusplus
}
#endif

#endif /* FWWW_ARENA_H */
