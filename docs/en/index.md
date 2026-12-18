Language: **English** | [Bahasa Indonesia](../id/index.md)

# `chs-fwww` Technical Documentation

## 1. Purpose

This documentation provides a complete, operational engineering guide to `chs-fwww`—from local setup and request-flow fundamentals to low-level Linux `epoll` tuning, security hardening, and production deployment.

## 2. Mental Model

`chs-fwww` compiles `.chs` source modules into C and native 64-bit ELF binaries. Business rules live as `[pure]` functions in `core/`, parameterized SQL lives in generated `models/`, HTTP handlers live in `features/`, and transport/security primitives live in `lib/` and `runtime/`. Every handler reads linearly from top to bottom with shallow guard clauses (`[E005]` max depth 3).

```text
+-------------------------------------------------------------------+
|  main.chs (Route Dispatcher)                                      |
|    -> features/<domain>/*.chs (Input, Guard, Model Call, Render)  |
|         +-> core/validate.chs   ([pure] zero-I/O validators)      |
|         +-> models/*.chs        (Codegen Micro-ORM, `?` params)   |
|         +-> lib/*.chs           (CGI/HTTP, Auth, Session, Cache)  |
|               +-> runtime/*.c   (Arena, epoll, writev, DB driver) |
+-------------------------------------------------------------------+
```

## 3. Learning Path (01–07)

### 01. Getting Started
- [Prerequisites](01-getting-started/prerequisites.md)
- [Quick Start](01-getting-started/quick-start.md)
- [Project Structure](01-getting-started/project-structure.md)
- [First Endpoint](01-getting-started/first-endpoint.md)

### 02. Core Concepts
- [Request Lifecycle](02-core-concepts/request-lifecycle.md)
- [Routing and Context](02-core-concepts/routing-and-context.md)
- [Pure Validation (`[pure]`)](02-core-concepts/validation-pure.md)
- [Views and Templates](02-core-concepts/views-and-templates.md)
- [Error Handling](02-core-concepts/error-handling.md)

### 03. Database
- [Database Drivers Overview](03-database/overview-drivers.md)
- [Migrations and Seeds](03-database/migrations-and-seeds.md)
- [Queries and Codegen Micro-ORM](03-database/queries-and-models.md)
- [Transactions and WAL](03-database/transactions-and-wal.md)

### 04. Security and Auth
- [Threat Model](04-security-and-auth/threat-model.md)
- [Security by Default](04-security-and-auth/security-by-default.md)
- [Sessions and Role Guards](04-security-and-auth/sessions-and-roles.md)
- [API Bearer Tokens](04-security-and-auth/api-bearer-tokens.md)
- [Rate Limiting](04-security-and-auth/rate-limiting.md)
- [Safe Files and CSV](04-security-and-auth/safe-files-and-csv.md)

### 05. Features and Utilities
- [Internationalization (`i18n`)](05-features-and-utilities/i18n.md)
- [Mailer (`lib/mail.chs`)](05-features-and-utilities/mail.md)
- [Server-Sent Events (`SSE`)](05-features-and-utilities/sse-realtime.md)
- [HTTP Caching (`ETag`)](05-features-and-utilities/caching-etag.md)
- [CSV Export](05-features-and-utilities/export-csv.md)

### 06. Performance and Operations
- [Fast Mode Architecture](06-performance-and-ops/architecture-fast.md)
- [Memory and I/O (`Arena` & `writev()`)](06-performance-and-ops/memory-and-io.md)
- [Benchmarking](06-performance-and-ops/benchmarking.md)
- [Observability](06-performance-and-ops/observability.md)
- [Production Deployment](06-performance-and-ops/deployment.md)
- [Backup and Recovery](06-performance-and-ops/backup-and-recovery.md)

### 07. Reference
- [CLI Reference (`./fwww`)](07-reference/cli-reference.md)
- [Environment Reference (`.env`)](07-reference/env-reference.md)
- [Library API Reference (`lib/` & `core/`)](07-reference/api-lib-reference.md)
- [Troubleshooting](07-reference/troubleshooting.md)
- [Glossary](glossary.md)

## 4. Verification

```bash
chant inspect core/validate.chs
./fwww test
./fwww bench
```

---
Previous: — | Next: [Prerequisites](01-getting-started/prerequisites.md)
