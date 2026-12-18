Language: **English** | [Bahasa Indonesia](../../id/01-getting-started/project-structure.md)

# Project Structure

## 1. Purpose

Explain the directory layout of `chs-fwww` and the strict boundary between protected server-side directories and `public/`.

## 2. Mental Model

Only `public/` (`style.css`, `app.js`) is exposed to HTTP clients directly. Configuration, SQLite files, migrations, raw templates, logs, uploads, and compiled/source code remain outside `public/` so a misconfigured static file server cannot leak secrets or source files.

```text
chs-fwww/
├── .env                  # Runtime secrets & DB settings (outside public/)
├── .env.example          # Configuration template
├── main.chs              # Minimal starter entry point & route dispatcher
├── cli.chs               # Developer CLI entry point (`./fwww`)
├── schema.sql            # Reference schema for `make:model` / `--from-schema`
├── migrations/           # Versioned SQL up/down files
├── seeds/                # Development SQL seed data
├── locales/              # Flat key=value i18n dictionaries (en.env, id.env)
├── logs/                 # Structured logs & internal session/auth state files
├── uploads/              # Randomized safe file uploads (outside public/)
├── runtime/              # C11 runtime (arena, epoll, writev, sqlite/pg/mysql)
├── lib/                  # Chant infrastructure & opt-in helper modules
├── core/                 # [PURE] Zero-I/O business validation functions
├── models/               # [GENERATED] Codegen Micro-ORM (`?` parameterized)
├── features/             # Domain HTTP handlers (list, create, delete)
├── views/                # HTML templates & custom error pages (403, 404, 429, 500)
├── tests/                # End-to-end integration test suite (`smoke_test.chs`)
└── public/               # Sole publicly served static asset directory
```

## 3. Implementation & Working Example

Inspect module purity and side-effect boundaries across directories:

```bash
chant inspect core/validate.chs
chant check --audit lib/mail.chs
```

## 4. Configuration & Parameters

| Directory | Side Effects Allowed | Key Rule |
| --- | --- | --- |
| `core/` | None (`[pure]`) | No file, env, DB, or stdout access |
| `models/` | DB via `lib/fwww.chs` | Parameterized `?` SQL only; generated via `./fwww make:model` |
| `features/` | Orchestrates `core/`, `models/`, `lib/` | Guard clauses, depth <= 3 (`[E005]`), explicit 5-step flow |
| `lib/` | Transport, DB, filesystem, crypto | No global `mut` (`[E011]`) |
| `public/` | Static HTTP delivery | Contains only CSS/JS/images; zero `.env` or `.db` files |

## 5. Security & Performance Implications

Keeping `core/` pure allows compiler-verified unit tests under `--sanitize` (ASan + UBSan) without mocking a database. Keeping `uploads/` and `logs/` outside `public/` prevents direct execution or download of uploaded files and session markers.

## 6. Common Pitfalls

1. **Importing I/O modules into `core/`:** `chant inspect` will stop reporting `core/` tasks as `[pure]`.
2. **Putting `test "..."` blocks inside imported `lib/` or `core/` files:** Chant enforces `[E011]` on imported modules; place `test` blocks in `main.chs` or `tests/smoke_test.chs`.

## 7. Verification

```bash
chant fmt --check main.chs
chant inspect core/validate.chs
```

---
Previous: [Quick Start](quick-start.md) | Next: [First Endpoint](first-endpoint.md)
