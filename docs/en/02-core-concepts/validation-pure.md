Language: **English** | [Bahasa Indonesia](../../id/02-core-concepts/validation-pure.md)

# Pure Validation (`[pure]`)

## 1. Purpose

Define deterministic, zero-I/O input validation helpers in `core/validate.chs` that `chant inspect` verifies as `[pure]`.

## 2. Mental Model

Keeping business validation pure isolates correctness checks from databases, filesystems, and HTTP transport. Any `task` in `core/validate.chs` takes `TEXT` or `NUMBER` values, trims or inspects them purely in memory, and returns `FLAG` or an educational error `TEXT`.

## 3. Implementation & Working Example

Using the built-in structured validators from `core/validate.chs`:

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

## 4. Configuration & Parameters

| Function (`core/validate.chs`) | Signature | Behavior |
| --- | --- | --- |
| `validate_email` | `(value: TEXT) -> FLAG` | Trims and checks `local@domain.tld` syntax |
| `validate_min_len` | `(value: TEXT, min_len: NUMBER) -> FLAG` | Trimmed length `>= min_len` |
| `validate_max_len` | `(value: TEXT, max_len: NUMBER) -> FLAG` | Trimmed length `<= max_len` |
| `validate_numeric` | `(value: TEXT) -> FLAG` | Clean signed integer or decimal (`-?[0-9]+(\.[0-9]+)?`) |
| `validate_in` | `(value: TEXT, allowed_csv: TEXT) -> FLAG` | Exact match against trimmed CSV allowlist |
| `is_positive_id` | `(raw: TEXT) -> FLAG` | Positive integer `>= 1` |
| `is_length_between` | `(raw: TEXT, min_len: NUMBER, max_len: NUMBER) -> FLAG` | Trimmed length within `[min_len, max_len]` |
| `validate_*_error` | `(raw: TEXT) -> TEXT` | Returns `""` when valid or an error string |

## 5. Security & Performance Implications

Pure functions allocate no persistent state and spawn zero subprocesses. Running them before SQL queries or `mail_send()` blocks malformed input early at negligible CPU cost.

## 6. Common Pitfalls

1. **Calling `log_error()` or `read_env_config()` inside `core/`:** Breaks purity; log inside `features/` or `lib/` after the `[pure]` validator returns `false`.
2. **Adding `test "..."` blocks inside `core/validate.chs`:** Chant forbids top-level imperative statements in imported modules (`[E011]`); place tests in `tests/smoke_test.chs`.

## 7. Verification

```bash
chant inspect core/validate.chs
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [Routing and Context](routing-and-context.md) | Next: [Views and Templates](views-and-templates.md)
