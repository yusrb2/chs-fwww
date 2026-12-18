Bahasa: [English](../../en/03-database/migrations-and-seeds.md) | **Bahasa Indonesia**

# Migrasi dan Seed

## 1. Tujuan

Mengelola perubahan skema SQL berversi (`migrations/*.sql` + `*.down.sql`) yang dilacak di tabel `_migrations` serta mengisi data awal dari `seeds/seed.sql`.

## 2. Konsep Dasar

`./fwww migrate` membuat tabel `_migrations` jika belum ada, memindai `migrations/*.sql` secara berurutan, melewati versi yang sudah tercatat, menjalankan tiap file SQL yang tertunda melalui `./fwww_db exec-file` (atau fallback CLI driver), lalu mencatatnya ke `_migrations`. `./fwww migrate:rollback` mengambil versi terbaru dan mengeksekusi pasangan `<stem>.down.sql`-nya.

## 3. Contoh Implementasi

```bash
./fwww migrate:status
./fwww migrate
./fwww db:seed
./fwww migrate:rollback
```

## 4. Konfigurasi & Parameter

| Perintah CLI | File Sumber | Perilaku |
| --- | --- | --- |
| `./fwww migrate` | `migrations/*.sql` | Menerapkan seluruh migrasi `PENDING` secara berurutan |
| `./fwww migrate:status` | `migrations/*.sql` vs `_migrations` | Menampilkan `APPLIED` atau `PENDING` per file |
| `./fwww migrate:rollback` | `migrations/<stem>.down.sql` | Mengembalikan migrasi terakhir; menolak jika `.down.sql` tidak ada |
| `./fwww db:seed` | `seeds/seed.sql` | Menjalankan SQL seed development |

## 5. Implikasi Keamanan & Performa

Migrasi `001_create_users.sql` dan `002_perf_hardening.sql` mengaktifkan SQLite `WAL` serta membuat index pada `users(email)` dan `_rate_limits(reset_at)` sehingga query pencarian dan cleanup tetap cepat.

## 6. Kesalahan Umum

1. **Mengubah file migrasi yang sudah berstatus `APPLIED`:** File yang sudah tercatat di `_migrations` tidak dijalankan ulang; buat file migrasi baru bernomor urut berikutnya.
2. **Isi `seeds/seed.sql` tidak idempoten:** Gunakan `INSERT OR IGNORE` agar `./fwww db:seed` aman dijalankan berulang kali.

## 7. Verifikasi

```bash
./fwww migrate:status
```

---
Sebelumnya: [Ikhtisar Driver Database](overview-drivers.md) | Berikutnya: [Query dan Codegen Micro-ORM](queries-and-models.md)
