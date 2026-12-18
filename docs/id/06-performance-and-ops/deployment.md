Bahasa: [English](../../en/06-performance-and-ops/deployment.md) | **Bahasa Indonesia**

# Deployment Produksi

## 1. Tujuan

Menjalankan `chs-fwww` di belakang reverse proxy (Nginx atau Caddy) dengan supervisor `dinit` atau `systemd` serta tuning kernel Linux (`ulimit -n`, `somaxconn`).

## 2. Konsep Dasar

Jalankan `./fwww_httpd` pada `127.0.0.1:8080` di bawah process supervisor, sementara Nginx atau Caddy menangani TLS pada `:443` dan meneruskan request ke upstream. Pastikan `.env`, `app.db`, `migrations/`, `logs/`, dan `uploads/` berada di luar direktori publik.

## 3. Contoh Implementasi

### Nginx (`/etc/nginx/sites-available/chs-fwww`)

```nginx
server {
    listen 80;
    server_name example.com;

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Request-Id $request_id;
    }
}
```

### Caddy (`Caddyfile`)

```caddyfile
example.com {
    reverse_proxy 127.0.0.1:8080
}
```

### `dinit` (`/etc/dinit.d/chs-fwww`)

```ini
type = process
command = /opt/chs-fwww/fwww_httpd 8080 2 /opt/chs-fwww/app.cgi
working-dir = /opt/chs-fwww
restart = true
```

### `systemd` (`/etc/systemd/system/chs-fwww.service`)

```ini
[Unit]
Description=chs-fwww epoll HTTP server
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt/chs-fwww
ExecStart=/opt/chs-fwww/fwww_httpd 8080 2 /opt/chs-fwww/app.cgi
LimitNOFILE=65535
Restart=always
KillSignal=SIGTERM

[Install]
WantedBy=multi-user.target
```

### Tuning Kernel & File Descriptor

```bash
ulimit -n 65535
sudo sysctl -w net.core.somaxconn=4096
```

## 4. Konfigurasi & Parameter

Atur `APP_ENV=production` dan `APP_SECRET` acak 64 karakter hex di `.env`, lalu jalankan `./fwww migrate && ./fwww build --db=sqlite`.

## 5. Implikasi Keamanan & Performa

Menaikkan `LimitNOFILE` (`ulimit -n`) dan `net.core.somaxconn` mencegah antrean `accept4` penuh saat lonjakan koneksi (`fwww_net.c` memakai `listen(lfd, 1024)`). `KillSignal=SIGTERM` memastikan shutdown bersih.

## 6. Kesalahan Umum

1. **Membuka root proyek sebagai direktori statis Nginx/Caddy:** Membocorkan `.env` dan `app.db`; selalu gunakan `proxy_pass` ke `fwww_httpd`.
2. **Membiarkan `ulimit -n` di angka 1024 pada trafik tinggi:** `FWWW_MAX_CONNS` mendukung 4.096 koneksi per worker, sehingga dibutuhkan `LimitNOFILE >= 8192`.

## 7. Verifikasi

```bash
curl -i https://example.com/health
```

---
Sebelumnya: [Observability](observability.md) | Berikutnya: [Backup dan Recovery](backup-and-recovery.md)
