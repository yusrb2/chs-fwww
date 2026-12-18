Bahasa: [English](../../en/02-core-concepts/validation-pure.md) | **Bahasa Indonesia**

# Validasi Murni (`[pure]`)

## 1. Tujuan

Menjelaskan cara menulis dan menggunakan validator deterministik bebas I/O di `core/validate.chs` yang terverifikasi `[pure]` oleh `chant inspect`.

## 2. Konsep Dasar

Memisahkan logika validasi murni dari database, filesystem, dan HTTP membuat aturan validasi mudah diuji secara terisolasi. Setiap `task` di `core/validate.chs` hanya menerima argumen `TEXT` atau `NUMBER` di memori dan mengembalikan `FLAG` atau pesan error `TEXT`.

## 3. Contoh Implementasi

Memakai validator terstruktur bawaan dari `core/validate.chs`:

```chant
import "../../core/validate.chs"

if not (call validate_email([email])):
    call render_error(400, "Invalid email address")
    return
if not (call validate_min_len([name], 2)) or not (call validate_max_len([name], 80)):
    call render_error(400, "Name must be 2..80 characters")
    return
if not (call validate_numeric([age_raw])):
    call render_error(400, "Age must be numeric")
    return
if not (call validate_in([role], "admin,member,guest")):
    call render_error(400, "Role must be admin, member, or guest")
    return
```

## 4. Konfigurasi & Parameter

| Fungsi (`core/validate.chs`) | Signature | Perilaku |
| --- | --- | --- |
| `validate_email` | `(value: TEXT) -> FLAG` | Trim dan cek sintaks `local@domain.tld` |
| `validate_min_len` | `(value: TEXT, min_len: NUMBER) -> FLAG` | Panjang setelah trim `>= min_len` |
| `validate_max_len` | `(value: TEXT, max_len: NUMBER) -> FLAG` | Panjang setelah trim `<= max_len` |
| `validate_numeric` | `(value: TEXT) -> FLAG` | Angka bulat atau desimal bertanda opsional |
| `validate_in` | `(value: TEXT, allowed_csv: TEXT) -> FLAG` | Kecocokan eksak terhadap daftar CSV |
| `is_positive_id` | `(raw: TEXT) -> FLAG` | Bilangan bulat positif `>= 1` |
| `is_length_between` | `(raw: TEXT, min_len: NUMBER, max_len: NUMBER) -> FLAG` | Panjang setelah trim di `[min_len, max_len]` |
| `validate_*_error` | `(raw: TEXT) -> TEXT` | Mengembalikan `""` jika valid atau pesan error |

## 5. Implikasi Keamanan & Performa

Fungsi murni tidak melakukan I/O maupun spawn subprocess. Memvalidasi input lebih awal di `core/` menolak payload cacat sebelum menyentuh database atau mailer.

## 6. Kesalahan Umum

1. **Memanggil `log_error()` atau `read_env_config()` di dalam `core/`:** Melanggar kemurnian; catat log di `features/` atau `lib/` setelah validator mengembalikan `false`.
2. **Menaruh blok `test "..."` di dalam `core/validate.chs`:** Chant melarang statement top-level di modul yang diimpor (`[E011]`); taruh blok uji di `tests/smoke_test.chs`.

## 7. Verifikasi

```bash
chant inspect core/validate.chs
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [Routing dan Context](routing-and-context.md) | Berikutnya: [View dan Template](views-and-templates.md)
