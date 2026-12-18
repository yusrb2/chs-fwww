Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/deployment.md)

# Production Deployment

## 1. Purpose

Deploy `chs-fwww` behind Caddy or Nginx with `dinit` or `systemd` supervision and Linux kernel socket tuning (`ulimit -n`, `somaxconn`).

## 2. Mental Model

Run `./fwww_httpd` bound to `127.0.0.1:8080` under a process supervisor, while Caddy or Nginx terminates TLS on `:443` and proxies traffic upstream. Keep `.env`, `app.db`, `migrations/`, `logs/`, and `uploads/` outside any web-accessible directory.

## 3. Implementation & Working Example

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

### Kernel & File Descriptor Tuning

```bash
ulimit -n 65535
sudo sysctl -w net.core.somaxconn=4096
```

## 4. Configuration & Parameters

Set `APP_ENV=production` and a random 64-char hex `APP_SECRET` in `.env`, then run `./fwww migrate && ./fwww build --db=sqlite`.

## 5. Security & Performance Implications

Raising `LimitNOFILE` (`ulimit -n`) and `net.core.somaxconn` prevents `accept4` queue drops under connection bursts (`fwww_net.c` calls `listen(lfd, 1024)`). `KillSignal=SIGTERM` ensures graceful shutdown.

## 6. Common Pitfalls

1. **Serving the project root directly in Nginx/Caddy:** Exposes `.env` and `app.db`; always proxy to `fwww_httpd` or expose only `public/`.
2. **Leaving `ulimit -n` at 1024 under high concurrency:** `FWWW_MAX_CONNS` supports 4,096 connections per worker, which requires `LimitNOFILE >= 8192`.

## 7. Verification

```bash
curl -i https://example.com/health
```

---
Previous: [Observability](observability.md) | Next: [Backup and Recovery](backup-and-recovery.md)
