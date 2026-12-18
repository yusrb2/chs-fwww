Bahasa: [English](../../en/06-performance-and-ops/benchmarking.md) | **Bahasa Indonesia**

# Benchmarking

## 1. Tujuan

Mengukur throughput HTTP (RPS), persentil latency (`avg`, `p50`, `p95`, `p99`), dan kestabilan memori `VmRSS` menggunakan `./fwww bench`.

## 2. Konsep Dasar

`./fwww bench` mengompilasi `main.chs` dan `fwww_httpd` (`-O3 -flto -DNDEBUG`), menyalakan 1 worker terisolasi di port `18988`, membaca `VmRSS` idle dari `/proc/<pid>/status`, mengirim 1.000 request `keep-alive` ke `/public/style.css` dan 200 request ke `/`, memastikan `VmRSS` tetap datar, lalu menutup server dengan `SIGTERM`.

## 3. Contoh Implementasi

```bash
./fwww bench
```

Hasil terukur Before vs After (1 worker, localhost keep-alive):

| Metrik (`GET /public/style.css`, 1.000 req) | Before (`-O2`, copy parser) | After (`-O3 -flto -DNDEBUG`, zero-copy + `TCP_NODELAY` + fast `writev`) |
| --- | --- | --- |
| Throughput | 7.157 req/s | **10.778 req/s** (+50,6%) |
| Latency (`avg`) | 0,139 ms | **0,092 ms** (-33,8%) |
| Latency (`p50` / `p95` / `p99`) | 0,087 / 0,327 / 0,432 ms | **0,080 / 0,154 / 0,205 ms** (-52,5% p99) |
| `VmRSS` (`idle -> load`) | 2.564 KB -> 2.732 KB | **2.564 KB -> 2.728 KB** (datar) |

Endpoint dinamis `GET /` (`fork+exec` `./app.cgi`) mencatat ~66–74 req/s (avg ~13,6–15,2 ms) karena biaya spawn proses CGI per request.

## 4. Konfigurasi & Parameter

`./fwww bench` mendukung `--native` untuk menambahkan `-march=native` saat mengompilasi `fwww_httpd`.

## 5. Implikasi Keamanan & Performa

Nilai `VmRSS` yang datar membuktikan *Arena Allocator* melakukan reset ke `0` tanpa kebocoran memori.

## 6. Kesalahan Umum

1. **Membandingkan RPS CGI dinamis langsung dengan aset statis `/public/*`:** Aset statis dilayani langsung di memori `fwww_httpd`, sedangkan route dinamis men-spawn `./app.cgi`.
2. **Menjalankan benchmark saat CPU sibuk:** Jalankan di kondisi mesin tenang agar angka `p95`/`p99` konsisten.

## 7. Verifikasi

```bash
./fwww bench
```

---
Sebelumnya: [Memori dan I/O (`Arena` & `writev()`)](memory-and-io.md) | Berikutnya: [Observability](observability.md)
