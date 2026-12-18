Bahasa: [English](../en/index.md) | **Bahasa Indonesia**

# Dokumentasi Teknis `chs-fwww`

## 1. Tujuan

Dokumentasi ini menyajikan panduan teknis lengkap dan operasional untuk `chs-fwww`—mulai dari instalasi lokal dan konsep dasar siklus request hingga optimasi Linux `epoll`, pengerasan keamanan, dan deployment produksi.

## 2. Konsep Dasar

`chs-fwww` mengompilasi modul `.chs` menjadi kode C dan binary native ELF 64-bit. Aturan bisnis murni (`[pure]`) ditempatkan di `core/`, SQL parameterized di `models/`, handler HTTP di `features/`, serta primitif transport dan keamanan di `lib/` dan `runtime/`. Setiap handler ditulis lurus dari atas ke bawah dengan *guard clause* dangkal (batas kedalaman `[E005]` maksimal 3).

```text
+-------------------------------------------------------------------+
|  main.chs (Route Dispatcher)                                      |
|    -> features/<domain>/*.chs (Input, Guard, Model Call, Render)  |
|         +-> core/validate.chs   (Validator [pure] nol-I/O)        |
|         +-> models/*.chs        (Codegen Micro-ORM, param `?`)    |
|         +-> lib/*.chs           (CGI/HTTP, Auth, Session, Cache)  |
|               +-> runtime/*.c   (Arena, epoll, writev, DB driver) |
+-------------------------------------------------------------------+
```

## 3. Alur Belajar (01–07)

### 01. Memulai
- [Prasyarat Sistem](01-getting-started/prerequisites.md)
- [Quick Start](01-getting-started/quick-start.md)
- [Struktur Proyek](01-getting-started/project-structure.md)
- [Endpoint Pertama](01-getting-started/first-endpoint.md)

### 02. Konsep Inti
- [Siklus Request](02-core-concepts/request-lifecycle.md)
- [Routing dan Context](02-core-concepts/routing-and-context.md)
- [Validasi Murni (`[pure]`)](02-core-concepts/validation-pure.md)
- [View dan Template](02-core-concepts/views-and-templates.md)
- [Penanganan Error](02-core-concepts/error-handling.md)

### 03. Database
- [Ikhtisar Driver Database](03-database/overview-drivers.md)
- [Migrasi dan Seed](03-database/migrations-and-seeds.md)
- [Query dan Codegen Micro-ORM](03-database/queries-and-models.md)
- [Transaksi dan WAL](03-database/transactions-and-wal.md)

### 04. Keamanan & Autentikasi
- [Threat Model](04-security-and-auth/threat-model.md)
- [Security by Default](04-security-and-auth/security-by-default.md)
- [Session dan Role Guard](04-security-and-auth/sessions-and-roles.md)
- [API Bearer Token](04-security-and-auth/api-bearer-tokens.md)
- [Rate Limiting](04-security-and-auth/rate-limiting.md)
- [Keamanan File & Export CSV](04-security-and-auth/safe-files-and-csv.md)

### 05. Fitur & Utilitas
- [Internationalization (`i18n`)](05-features-and-utilities/i18n.md)
- [Mailer (`lib/mail.chs`)](05-features-and-utilities/mail.md)
- [Server-Sent Events (`SSE`)](05-features-and-utilities/sse-realtime.md)
- [HTTP Caching (`ETag`)](05-features-and-utilities/caching-etag.md)
- [Export CSV](05-features-and-utilities/export-csv.md)

### 06. Performa & Operasional
- [Arsitektur Mode Cepat (`--fast`)](06-performance-and-ops/architecture-fast.md)
- [Memori dan I/O (`Arena` & `writev()`)](06-performance-and-ops/memory-and-io.md)
- [Benchmarking](06-performance-and-ops/benchmarking.md)
- [Observability](06-performance-and-ops/observability.md)
- [Deployment Produksi](06-performance-and-ops/deployment.md)
- [Backup dan Recovery](06-performance-and-ops/backup-and-recovery.md)

### 07. Referensi
- [Referensi CLI (`./fwww`)](07-reference/cli-reference.md)
- [Referensi Environment (`.env`)](07-reference/env-reference.md)
- [Referensi API Pustaka (`lib/` & `core/`)](07-reference/api-lib-reference.md)
- [Pemecahan Masalah](07-reference/troubleshooting.md)
- [Glosarium](glossary.md)

## 4. Verifikasi

```bash
chant inspect core/validate.chs
./fwww test
./fwww bench
```

---
Sebelumnya: — | Berikutnya: [Prasyarat Sistem](01-getting-started/prerequisites.md)
