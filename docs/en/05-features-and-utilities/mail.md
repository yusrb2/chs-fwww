Language: **English** | [Bahasa Indonesia](../../id/05-features-and-utilities/mail.md)

# Mailer (`lib/mail.chs`)

## 1. Purpose

Send notification emails safely in development (`MAIL_MODE=log`) or production (`MAIL_MODE=sendmail`) using `lib/mail.chs`.

## 2. Mental Model

`mail_send(recipient, subject, body)` enforces two pre-checks before dispatch: `mail_has_header_ctl()` blocks `\r`, `\n`, and `\x00` in `recipient` and `subject` (preventing email header injection), and `validate_email()` verifies email syntax. In `MAIL_MODE=log`, messages append to `MAIL_LOG_PATH` (`./logs/mail.log`) with timestamp and `req_id`. In `MAIL_MODE=sendmail`, `sendmail` executes shell-free via `execve()`.

## 3. Implementation & Working Example

```chant
import "./lib/mail.chs"

sent: call mail_send("budi@example.com", "Account Created", "Welcome to chs-fwww.")
if not [sent]:
    call log_error("users_create", "Notification delivery failed")
```

## 4. Configuration & Parameters

| `.env` Key | Default | Description |
| --- | --- | --- |
| `MAIL_MODE` | `log` | `log` (writes to file) or `sendmail` (executes `sendmail`) |
| `MAIL_FROM` | `noreply@example.local` | Envelope sender address |
| `MAIL_LOG_PATH` | `./logs/mail.log` | Output file when `MAIL_MODE=log` |

## 5. Security & Performance Implications

Rejecting CR/LF/NUL prevents attackers from injecting `Bcc:` headers. Shell-free `exec` prevents command injection (`[E006]`).

## 6. Common Pitfalls

1. **Setting `MAIL_MODE=sendmail` without an installed MTA:** Calls will fail and log errors via `log_error("mail", ...)`; use `MAIL_MODE=log` locally.
2. **Passing raw user input into `subject`:** `mail_send()` rejects subjects containing `\r` or `\n` and returns `false`.

## 7. Verification

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [Internationalization (`i18n`)](i18n.md) | Next: [Server-Sent Events (`SSE`)](sse-realtime.md)
