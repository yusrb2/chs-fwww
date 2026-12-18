Bahasa: [English](../../en/01-getting-started/project-structure.md) | **Bahasa Indonesia**

# Struktur Proyek

## 1. Tujuan

Menjelaskan pembagian direktori di `chs-fwww` serta batas tegas antara direktori server terproteksi dan `public/`.

## 2. Konsep Dasar

Hanya direktori `public/` (`style.css`, `app.js`) yang boleh diakses langsung oleh klien HTTP. Konfigurasi `.env`, database SQLite, migrasi, template mentah, log, file upload, dan kode sumber tetap berada di luar `public/` agar tidak pernah bocor ke browser.

```text
chs-fwww/
├── .env                  # Rahasia runtime & konfigurasi DB (di luar public/)
├── .env.example          # Template konfigurasi resmi
├── main.chs              # Entry point minimal starter & peta route utama
├── cli.chs               # Sumber CLI developer (`./fwww`)
├── schema.sql            # Skema referensi untuk `make:model` / `--from-schema`
├── migrations/           # File migrasi SQL berversi (up/down)
├── seeds/                # Data seed SQL untuk development
├── locales/              # Kamus i18n datar key=value (en.env, id.env)
├── logs/                 # Log terstruktur & state internal sesi/auth
├── uploads/              # Penyimpanan file upload acak yang aman (di luar public/)
├── runtime/              # Runtime C11 (arena, epoll, writev, sqlite/pg/mysql)
├── lib/                  # Modul infrastruktur & helper opt-in Chant
├── core/                 # [PURE] Fungsi validasi bisnis tanpa I/O
├── models/               # [GENERATED] Codegen Micro-ORM (parameterized `?`)
├── features/             # Handler HTTP per domain (list, create, delete)
├── views/                # Template HTML & halaman error kustom (403, 404, 429, 500)
├── tests/                # Suite integration test (`smoke_test.chs`)
└── public/               # Satu-satunya direktori aset statis publik
```

## 3. Contoh Implementasi

Memeriksa kemurnian modul `core/` dan mengaudit efek samping pada `lib/`:

```bash
chant inspect core/validate.chs
chant check --audit lib/mail.chs
```

## 4. Konfigurasi & Parameter

| Direktori | Efek Samping | Aturan Utama |
| --- | --- | --- |
| `core/` | Tidak ada (`[pure]`) | Dilarang menyentuh file, env, DB, atau stdout |
| `models/` | DB via `lib/fwww.chs` | Wajib query parameterized `?`; dibuat lewat `./fwww make:model` |
| `features/` | Orkestrasi `core/`, `models/`, `lib/` | Guard clause, indentasi <= 3 (`[E005]`), alur eksplisit 5 langkah |
| `lib/` | Transport, DB, filesystem, kripto | Tanpa `mut` global (`[E011]`) |
| `public/` | Aset statis HTTP | Hanya CSS/JS/gambar; tanpa `.env` atau `.db` |

## 5. Implikasi Keamanan & Performa

Mempertahankan `core/` tetap `[pure]` memungkinkan pengujian cepat dengan `--sanitize` (ASan + UBSan) tanpa database. Menaruh `uploads/` dan `logs/` di luar `public/` mencegah eksekusi atau pengunduhan file internal secara langsung.

## 6. Kesalahan Umum

1. **Mengimpor modul ber-I/O ke dalam `core/`:** `chant inspect` akan menandai fungsi tersebut bukan lagi `[pure]`.
2. **Menaruh blok `test "..."` di dalam modul `lib/` atau `core/`:** Compiler Chant menolak statement top-level di modul yang diimpor (`[E011]`); taruh blok `test` di `main.chs` atau `tests/smoke_test.chs`.

## 7. Verifikasi

```bash
chant fmt --check main.chs
chant inspect core/validate.chs
```

---
Sebelumnya: [Quick Start](quick-start.md) | Berikutnya: [Endpoint Pertama](first-endpoint.md)
