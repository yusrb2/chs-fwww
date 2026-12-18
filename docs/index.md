# `chs-fwww` Documentation

`chs-fwww` is a native-compiled web foundation for `chant-lang` (`.chs`) designed around two constraints: **zero-bloat** (no VM, no reflection ORM, no external runtime frameworks beyond `libc`/`glibc`, `pthread`, and one selected database client library) and **low magic** (explicit `Input -> Validate -> Parameterize -> SQL -> Render` control flow).

## Select Language / Pilih Bahasa

- [English Technical Documentation](en/index.md)
- [Dokumentasi Teknis Bahasa Indonesia](id/index.md)

## Runtime Modes at a Glance

| Mode | Binary | Transport | Use Case |
| --- | --- | --- | --- |
| Classic CGI | `./app.cgi` | Process-per-request via web server | Low-traffic or shared CGI hosting |
| Persistent `epoll` (`--fast`) | `./fwww_httpd` + `./app.cgi` | Non-blocking `epoll`, `Arena Allocator`, `writev()`, `TCP_NODELAY`, `SO_REUSEPORT` | High-concurrency keep-alive HTTP/1.1 & SSE |
