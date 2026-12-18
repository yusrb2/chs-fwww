Bahasa: [English](../en/glossary.md) | **Bahasa Indonesia**

# Glosarium

## 1. Tujuan

Mendefinisikan istilah inti sistem, compiler, dan keamanan yang digunakan di seluruh dokumentasi `chs-fwww`.

## 2. Konsep Dasar

Definisi istilah yang konsisten mencegah salah paham antara pemeriksaan statis compiler Chant (`[E002]`, `[E005]`, `[E006]`, `[E011]`) dan mekanisme runtime C (`Arena Allocator`, `epoll`, `writev()`, `WAL`).

## 3. Contoh Implementasi

| Istilah | Definisi |
| --- | --- |
| **Arena Allocator** | Blok memori tetap per worker (`fwww_arena_t`) memakai *bump pointer* 8-byte aligned dengan reset $O(1)$ (`offset = 0`) setelah tiap request. |
| **Codegen Micro-ORM** | Generator kode compile-time (`./fwww make:model`) yang menghasilkan fungsi SQL parameterized `?` eksplisit di `models/` tanpa reflection runtime. |
| **CSRF** | Cross-Site Request Forgery; dicegah lewat token per sesi (`csrf_token()`, `csrf_verify()`) dan cookie `SameSite=Lax`. |
| **`epoll`** | Mekanisme notifikasi event I/O kernel Linux yang dipakai `fwww_httpd` untuk menangani ribuan koneksi `keep-alive` non-blocking. |
| **`ETag` / `304`** | Hash penanda konten (`etag_hash()` / FNV-1a) untuk caching HTTP kondisional dengan respons `304 Not Modified` tanpa body. |
| **`eventfd`** | Deskriptor event kernel Linux yang dipakai thread worker PostgreSQL/MySQL untuk membangunkan loop `epoll` utama saat query selesai. |
| **Guard Clause** | Pengecekan awal `if ... return` agar kedalaman indentasi fungsi tetap dangkal (`[E005]`, maksimal 3). |
| **HMAC** | Hash-based Message Authentication Code (`HMAC-SHA256`) untuk menandatangani cookie sesi (`fwww_sid`) dan Bearer token. |
| **Low Magic** | Gaya arsitektur di mana routing, validasi, SQL, dan rendering ditulis eksplisit dari atas ke bawah tanpa abstraksi tersembunyi. |
| **PBKDF2** | Password-Based Key Derivation Function 2 (`100.000` iterasi SHA-256 + salt acak 128-bit) pada `password_hash()`. |
| **PRG** | Pola Post-Redirect-Get (`303 See Other` + `flash_set()`) untuk mencegah pengiriman ulang `POST` saat halaman di-refresh. |
| **`[pure]`** | Klasifikasi compiler Chant (`chant inspect`) yang menjamin `task` bebas efek samping I/O, env, DB, atau stdout. |
| **`SO_REUSEPORT`** | Opsi socket agar beberapa worker `fwww_httpd` dapat mendengarkan port yang sama dengan distribusi koneksi oleh kernel. |
| **`SSE`** | Server-Sent Events (`Content-Type: text/event-stream`), streaming HTTP satu arah di atas `epoll` non-blocking. |
| **`[TAINTED]`** | Label *taint* compiler Chant pada input luar (`env`, `read`, `query_param`, `input_text`) yang melarang interpolasi ke shell (`[E006]`). |
| **`TCP_NODELAY`** | Opsi socket yang menonaktifkan algoritma Nagle agar header/frame HTTP kecil segera dikirim. |
| **`WAL`** | SQLite Write-Ahead Logging (`PRAGMA journal_mode = WAL;`) agar pembaca paralel tidak memblokir penulis. |
| **`writev()`** | Syscall scatter-gather Linux untuk mengirim array `struct iovec` sekaligus tanpa menyalin ulang ke satu buffer. |
| **Zero-Copy Slice** | `fwww_slice_t { ptr, len }` yang menunjuk langsung ke substring header/URI di buffer baca socket tanpa `malloc`/`strdup`. |

## 4. Konfigurasi & Parameter

Seluruh variabel konfigurasi yang terkait dengan istilah di atas tercantum pada [Referensi Environment (`.env`)](07-reference/env-reference.md).

## 5. Implikasi Keamanan & Performa

Memahami batas `[TAINTED]`, `WAL`, dan siklus hidup `Arena Allocator` mencegah regresi keamanan sekaligus menjaga penggunaan memori tetap datar.

## 6. Kesalahan Umum

1. **Menyamakan `writev()` dengan I/O disk asinkron:** `writev()` adalah syscall scatter-gather socket non-blocking yang digerakkan `EPOLLOUT`.
2. **Mengira `Codegen Micro-ORM` memakai reflection runtime:** `models/*.chs` berisi SQL statis yang dikompilasi langsung ke C.

## 7. Verifikasi

```bash
chant inspect core/validate.chs
./fwww test
```

---
Sebelumnya: [Pemecahan Masalah](07-reference/troubleshooting.md) | Berikutnya: —
