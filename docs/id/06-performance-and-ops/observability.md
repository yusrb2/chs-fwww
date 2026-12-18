Bahasa: [English](../../en/06-performance-and-ops/observability.md) | **Bahasa Indonesia**

# Observability

## 1. Tujuan

Memantau kesehatan layanan (`GET /health`), mengekspor metrik Prometheus (`GET /metrics`), serta melacak request ke `logs/app.log` menggunakan `X-Request-Id`.

## 2. Konsep Dasar

`lib/metrics.chs` menyediakan dua endpoint bawaan tanpa agent eksternal:
- `GET /health` memanggil `db_ping()` (`SELECT 1`) dan mengembalikan JSON `200 OK` (`{"status":"ok","db":"up","driver":"..."}`) atau `503 Service Unavailable`.
- `GET /metrics` membaca `FWWW_METRIC_REQUESTS`, `FWWW_METRIC_ERRORS`, `FWWW_METRIC_304`, `FWWW_METRIC_BYTES`, dan `FWWW_METRIC_ACTIVE` dari memori worker `fwww_httpd` (tanpa I/O disk) lalu memformat teks Prometheus v0.0.4.

Setiap response menyertakan header `X-Request-Id`, dan `lib/log.chs` otomatis menulis `req_id=<id>` pada setiap baris log `INFO` / `ERROR`.

## 3. Contoh Implementasi

```bash
curl -s http://127.0.0.1:8080/health
curl -s http://127.0.0.1:8080/metrics
curl -i -H "X-Request-Id: trace-check-42" http://127.0.0.1:8080/missing
grep "req_id=trace-check-42" logs/app.log
```

## 4. Konfigurasi & Parameter

| Metrik | Tipe | Arti |
| --- | --- | --- |
| `fwww_requests_total` | `counter` | Total request HTTP yang ditangani worker |
| `fwww_errors_total` | `counter` | Total error 5xx / internal |
| `fwww_responses_304_total` | `counter` | Total respons cache `304 Not Modified` |
| `fwww_bytes_sent_total` | `counter` | Total byte terkirim via `writev()` |
| `fwww_active_connections` | `gauge` | Jumlah koneksi terbuka saat ini |
| `fwww_db_up` | `gauge` | `1` jika `db_ping()` sukses, `0` jika gagal |

## 5. Implikasi Keamanan & Performa

Pembacaan counter lewat variabel environment tidak menyentuh disk saat `GET /metrics` dipanggil. `X-Request-Id` divalidasi ketat (`^[A-Za-z0-9._-]{1,64}$`) untuk mencegah CRLF/log injection.

## 6. Kesalahan Umum

1. **Mengira counter `FWWW_METRIC_*` bertambah di mode CGI mentah tanpa `fwww_httpd`:** Pada mode CGI tanpa `fwww_httpd`, nilai counter default adalah `0`.
2. **Membiarkan `logs/app.log` tumbuh tanpa rotasi:** Aktifkan `logrotate` di server produksi.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Benchmarking](benchmarking.md) | Berikutnya: [Deployment Produksi](deployment.md)
