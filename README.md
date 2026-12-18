# `chs-fwww`

A **low-magic**, **zero-bloat** Server-Side Rendering (SSR) and HTTP API foundation for `chant-lang` (`.chs`). Compiled directly into native 64-bit ELF binaries (`./app.cgi`, `./fwww`, `./fwww_db`, and the non-blocking Linux `epoll` HTTP/1.1 worker `./fwww_httpd`).

## Quick Install

Install `fwww` globally to `~/.local/bin/fwww` and the blank project skeleton to `~/.local/share/chs-fwww/skeleton` (no `sudo` required):

```bash
# Option 1: One-liner via curl
curl -fsSL https://raw.githubusercontent.com/yusrb2/chs-fwww/main/install.sh | sh

# Option 2: From local clone
git clone https://github.com/yusrb2/chs-fwww.git
cd chs-fwww
bash install.sh
```

## Create Blank Project

```bash
fwww new my-app
cd my-app
fwww serve --fast
```

## Quick Start (Full Starter Repository)

```bash
cp .env.example .env
chant build cli.chs -o fwww
./fwww migrate
./fwww db:seed
./fwww serve --fast
```

Verify the default endpoints and test suite:

```bash
curl -i http://127.0.0.1:8080/health
curl -i http://127.0.0.1:8080/users
./fwww test
./fwww bench
```

## Documentation

Select your preferred language:

- **English:** [docs/en/index.md](docs/en/index.md)
- **Bahasa Indonesia:** [docs/id/index.md](docs/id/index.md)
- **Language Hub:** [docs/index.md](docs/index.md)
