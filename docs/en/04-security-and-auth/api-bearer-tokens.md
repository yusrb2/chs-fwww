Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/api-bearer-tokens.md)

# API Bearer Tokens

## 1. Purpose

Provide stateless HMAC-signed API authentication (`lib/api_auth.chs`) with zero database or disk session overhead.

## 2. Mental Model

`api_token_issue(subject, role, ttl_seconds)` encodes `subject|role|exp_epoch` as unpadded `base64url` and signs that segment with `APP_SECRET` (`sess_sign`), returning `<payload_b64>.<sig_hex>`. `api_token_verify(token)` checks format, performs constant-time signature equality (`api_ct_equal`), decodes claims, and verifies `exp_epoch > now_epoch`.

## 3. Implementation & Working Example

```chant
import "./lib/api_auth.chs"

# Issue a 1-hour token
tok: call api_token_issue("user-7", "admin", 3600)

# Guard an API endpoint
payload: call require_bearer()
if [payload] is empty:
    return
claims: split [payload] by "|"
get [claims][0] -> [sub] or return
get [claims][1] -> [role] or return
call render_json(200, "{\"ok\":true,\"sub\":\"[sub]\",\"role\":\"[role]\"}")
```

## 4. Configuration & Parameters

| Function / `.env` | Signature / Default | Description |
| --- | --- | --- |
| `API_TOKEN_TTL_SECONDS` | `86400` (24h) | Used when `ttl_seconds <= 0` in `api_token_issue()` |
| `api_token_issue` | `(subject: TEXT, role: TEXT, ttl_seconds: NUMBER) -> TEXT` | Issues `<b64>.<sig>` token |
| `api_token_verify` | `(token: TEXT) -> TEXT` | Returns `"subject|role|exp"` or `""` |
| `bearer_token_from_header` | `() -> TEXT` | Extracts `Authorization: Bearer <token>` |
| `require_bearer` | `() -> TEXT` | Emits `401` JSON (`{"error":"Unauthorized"}`) on failure |

## 5. Security & Performance Implications

Signature verification performs zero database queries and zero disk writes. Never put secrets inside `subject` or `role`, as `base64url` is readable by any holder of the token.

## 6. Common Pitfalls

1. **Continuing execution when `require_bearer()` returns `""`:** Always `if [payload] is empty: return`.
2. **Omitting `HTTP_AUTHORIZATION` pass-through in web server config:** Ensure Apache/Nginx forwards `Authorization` to CGI.

## 7. Verification

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [Sessions and Role Guards](sessions-and-roles.md) | Next: [Rate Limiting](rate-limiting.md)
