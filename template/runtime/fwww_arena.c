/* runtime/fwww_arena.c - Per-Request O(1) Bump-Pointer Arena Allocator */
#define _POSIX_C_SOURCE 200809L

#include "fwww_arena.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static size_t align8(size_t n) {
    return (n + 7u) & ~(size_t)7u;
}

int fwww_arena_init(fwww_arena_t *arena, size_t cap) {
    if (!arena || cap == 0) return -1;
    arena->base = malloc(cap);
    if (!arena->base) return -1;
    arena->cap = cap;
    arena->offset = 0;
    arena->peak = 0;
    arena->overflow = NULL;
    return 0;
}

void *fwww_arena_alloc(fwww_arena_t *arena, size_t size) {
    if (!arena) return NULL;
    if (size == 0) size = 1;
    size_t aligned_off = align8(arena->offset);
    if (size <= arena->cap && aligned_off <= arena->cap - size) {
        void *ptr = arena->base + aligned_off;
        arena->offset = aligned_off + size;
        if (arena->offset > arena->peak) {
            arena->peak = arena->offset;
        }
        return ptr;
    }
    /* Safe overflow fallback for unusually large single requests */
    fwww_arena_overflow_t *node = malloc(sizeof(fwww_arena_overflow_t) + size);
    if (!node) return NULL;
    node->next = arena->overflow;
    arena->overflow = node;
    return node->data;
}

char *fwww_arena_dup(fwww_arena_t *arena, const char *src, size_t len) {
    if (!arena || (!src && len > 0)) return NULL;
    char *dst = fwww_arena_alloc(arena, len + 1);
    if (!dst) return NULL;
    if (len > 0) memcpy(dst, src, len);
    dst[len] = '\0';
    return dst;
}

void fwww_arena_reset(fwww_arena_t *arena) {
    if (!arena) return;
    arena->offset = 0;
    fwww_arena_overflow_t *cur = arena->overflow;
    while (cur) {
        fwww_arena_overflow_t *next = cur->next;
        free(cur);
        cur = next;
    }
    arena->overflow = NULL;
}

void fwww_arena_free(fwww_arena_t *arena) {
    if (!arena) return;
    fwww_arena_reset(arena);
    free(arena->base);
    arena->base = NULL;
    arena->cap = 0;
    arena->peak = 0;
}
