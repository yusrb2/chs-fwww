Bahasa: [English](../../en/06-performance-and-ops/memory-and-io.md) | **Bahasa Indonesia**

# Memori dan I/O (`Arena` & `writev()`)

## 1. Tujuan

Menjelaskan cara kerja *Per-Request Arena Allocator*, parser HTTP zero-copy `fwww_slice_t`, dan scatter-gather I/O `writev()` di `runtime/fwww_arena.c` serta `runtime/fwww_net.c`.

## 2. Konsep Dasar

```text
c->rbuf (buffer baca socket)
  ├── fwww_slice_t s_method, s_path, s_query, s_clen, s_inm (0 malloc)
  └── batas ukuran header/body dicek SEBELUM alokasi (431 / 413)

g_worker_arena (blok tetap 128 KB, bump pointer 8-byte aligned)
  ├── Header HTTP response + header CGI
  └── Reset offset = 0 dalam O(1) saat g_arena_in_flight == 0

struct iovec[16]
  ├── iov[0]: Status HTTP/1.1 + headers + X-Request-Id
  └── iov[1]: Pointer body (zero-copy buffer statis/CGI)
        └── flush_or_arm_write() -> writev() -> partial write via EPOLLOUT
```

## 3. Contoh Implementasi

API Arena pada `runtime/fwww_arena.h`:

```c
int fwww_arena_init(fwww_arena_t *arena, size_t cap);
void *fwww_arena_alloc(fwww_arena_t *arena, size_t size);
char *fwww_arena_dup(fwww_arena_t *arena, const char *src, size_t len);
void fwww_arena_reset(fwww_arena_t *arena);
void fwww_arena_free(fwww_arena_t *arena);
```

## 4. Konfigurasi & Parameter

| Parameter | Default | Keterangan |
| --- | --- | --- |
| `ARENA_BYTES` | `131072` (128 KB) | Kapasitas arena tetap per worker |
| `FWWW_MAX_IOV` | `16` | Jumlah maksimal segmen `struct iovec` per koneksi |
| `max_header_bytes` | `16384` (16 KB) | Menolak header berlebih dengan status `431` |
| `max_body_bytes` | `UPLOAD_MAX_BYTES` (`1048576`) | Menolak body berlebih dengan status `413` |

## 5. Implikasi Keamanan & Performa

Jika satu request melebihi `ARENA_BYTES`, `fwww_arena_alloc()` mengalokasikan node `fwww_arena_overflow_t` yang langsung dibebaskan saat `fwww_arena_reset()`, mencegah *buffer overflow* tanpa kebocoran memori. `fwww_net_writev()` menutup koneksi bersih pada `EPIPE`/`ECONNRESET`.

## 6. Kesalahan Umum

1. **Mereset arena saat `writev()` masih memiliki *partial write* tertunda:** `fwww_net.c` menjaga keamanan dengan penghitung `g_arena_in_flight == 0`.
2. **Mengatur `ARENA_BYTES` terlalu kecil (< 4096):** Memicu alokasi fallback ke heap secara berulang.

## 7. Verifikasi

```bash
./fwww bench
```

---
Sebelumnya: [Arsitektur Mode Cepat](architecture-fast.md) | Berikutnya: [Benchmarking](benchmarking.md)
