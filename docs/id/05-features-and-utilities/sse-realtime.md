Bahasa: [English](../../en/05-features-and-utilities/sse-realtime.md) | **Bahasa Indonesia**

# Server-Sent Events (`SSE`)

## 1. Tujuan

Mengirimkan stream event satu arah secara real-time di atas server `epoll` non-blocking menggunakan `sse_begin()` dan `sse_send()`.

## 2. Konsep Dasar

Saat `handle_cgi()` di `runtime/fwww_net.c` mendeteksi header `Content-Type: text/event-stream`, worker menandai koneksi dengan `c->is_sse = 1`, tidak mengirim `Content-Length`, membiarkan koneksi tetap terbuka, dan mengecualikannya dari *idle timeout* pendek. Saat klien memutus koneksi, `EPOLLRDHUP` / `EPOLLHUP` langsung membersihkannya.

## 3. Contoh Implementasi

```chant
if call route_match("GET /events"):
    call sse_begin()
    call sse_send("ping", "ok")
    return
```

## 4. Konfigurasi & Parameter

| Fungsi | Signature | Output |
| --- | --- | --- |
| `sse_begin` | `() -> void` | Mengirim `Content-Type: text/event-stream; charset=utf-8`, `Cache-Control: no-cache`, `Connection: keep-alive`, `X-Request-Id`, security headers |
| `sse_send` | `(event_name: TEXT, data: TEXT) -> void` | Mengirim `event: <clean_name>\ndata: <line>\n\n` |
| `fwww_sse_format_event` | Helper C di `runtime/fwww_net.h` | Framing `iovec` langsung memakai `fwww_arena_t` |

## 5. Implikasi Keamanan & Performa

`sse_send()` menghapus `\r` dan `\n` dari `event_name` serta memecah `data` multi-baris menjadi baris `data:` terpisah agar payload tidak dapat memalsukan frame SSE tambahan.

## 6. Kesalahan Umum

1. **Memanggil `sse_send()` sebelum `sse_begin()`:** Klien HTTP akan menolak frame karena header HTTP belum dikirim.
2. **Membaca stream SSE sampai EOF pada skrip uji:** Baca baris demi baris hingga baris kosong `\n\n` alih-alih menunggu koneksi tutup.

## 7. Verifikasi

```bash
curl -N -i http://127.0.0.1:8080/events
./fwww test
```

---
Sebelumnya: [Mailer (`lib/mail.chs`)](mail.md) | Berikutnya: [HTTP Caching (`ETag`)](caching-etag.md)
