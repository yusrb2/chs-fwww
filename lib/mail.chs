# lib/mail.chs - Lightweight Mailer Wrapper (Log Mode & Shell-Free Sendmail)
#
# Supports development logging (`MAIL_MODE=log` -> `./logs/mail.log`) and
# production delivery (`MAIL_MODE=sendmail`) without `/bin/sh` ([E006] safe).
# Blocks email header injection (`\r`, `\n`, null bytes) in `to` and `subject`.

import "./fwww.chs"
import "./log.chs"
import "../core/validate.chs"

# Return `true` when `raw` contains CR, LF, or NUL bytes (email header injection).
# @pure
# @param  raw  TEXT  Header field value (`To` or `Subject`).
# @return FLAG `true` if unsafe header control characters are present.
task mail_has_header_ctl(raw: TEXT) -> FLAG:
    if [raw] contains "\r" or [raw] contains "\n" or [raw] contains "\x00":
        return true
    return false

# Send an email notification using `MAIL_MODE` (`log` or `sendmail`) from `.env`.
# Validates `recipient` via `validate_email()` and rejects `\r`/`\n`/`\x00` in headers.
# @param  recipient  TEXT  Recipient email address.
# @param  subject    TEXT  Single-line email subject.
# @param  body       TEXT  Plaintext email message body.
# @return FLAG `true` if logged or handed off to `sendmail` cleanly.
# @example
# sent: call mail_send("budi@example.com", "Welcome", "Account created.")
task mail_send(recipient: TEXT, subject: TEXT, body: TEXT) -> FLAG:
    if call mail_has_header_ctl([recipient]) or call mail_has_header_ctl([subject]):
        call log_error("mail", "Rejected email header injection attempt")
        return false
    if not (call validate_email([recipient])):
        call log_error("mail", "Rejected invalid recipient email")
        return false

    clean_to: trim [recipient]
    clean_subj: trim [subject]
    mail_mode: call read_env_config("MAIL_MODE", "log") |> lower
    mail_from: call read_env_config("MAIL_FROM", "noreply@example.local")
    mail_log: call read_env_config("MAIL_LOG_PATH", "./logs/mail.log")

    if [mail_mode] is "log":
        ts: call log_timestamp()
        req_id: call log_request_id()
        safe_body: call log_clean_field([body])
        entry: "[[ts]] req_id=[req_id] From=[mail_from] To=[clean_to] Subject=\"[clean_subj]\" Body=\"[safe_body]\"\n"
        if [mail_log] starts with "./logs/" or [mail_log] starts with "logs/":
            run exec ["mkdir", "-p", "logs"] or skip
        append [entry] to [mail_log] or:
            call log_error("mail", "Failed writing to [mail_log]")
            return false
        return true

    if [mail_mode] is "sendmail":
        run exec ["sendmail", "-f", [mail_from], "--", [clean_to]] or:
            call log_error("mail", "sendmail delivery failed for recipient")
            return false
        return true

    call log_error("mail", "Unsupported MAIL_MODE: [mail_mode]")
    return false
