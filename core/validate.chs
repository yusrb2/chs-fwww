# core/validate.chs - Pure Business Validation Helpers ([PURE])
#
# All functions in this module are strictly pure:
# - Zero database, filesystem, environment, stdin, or stdout side effects.
# - Every task must report `[pure]` under `chant inspect core/validate.chs`.

# Check whether trimmed text length falls within `[min_len, max_len]`.
# @pure
# @param  raw      TEXT    Raw text input to measure after trimming.
# @param  min_len  NUMBER  Minimum allowed character count.
# @param  max_len  NUMBER  Maximum allowed character count.
# @return FLAG `true` when trimmed text matches the required length bounds.
task is_length_between(raw: TEXT, min_len: NUMBER, max_len: NUMBER) -> FLAG:
    clean: trim [raw]
    if [min_len] <= 0 and [clean] is empty:
        return true
    if [clean] is empty:
        return false
    return [clean] matches "^.{[min_len],[max_len]}$"

# Check whether text represents a positive whole integer ID (>= 1).
# @pure
# @param  raw  TEXT  Candidate identifier string.
# @return FLAG `true` when trimmed input matches digits >= 1 without signs or SQL tokens.
task is_positive_id(raw: TEXT) -> FLAG:
    clean: trim [raw]
    if not ([clean] matches "^[1-9][0-9]*$"):
        return false
    to number [clean] -> [parsed] or:
        return false
    return [parsed] > 0

# Check whether text matches a basic `local@domain.tld` email pattern without spaces.
# @pure
# @param  raw  TEXT  Candidate email address.
# @return FLAG `true` if trimmed lowercase input satisfies length and email syntax.
task is_valid_email(raw: TEXT) -> FLAG:
    clean: trim [raw] |> lower
    if not ([clean] matches "^.{5,120}$"):
        return false
    return [clean] matches "^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$"

# Validate a user display name and return an educational error message on failure.
# @pure
# @param  raw  TEXT  Raw submitted name.
# @return TEXT Empty string if valid, or a descriptive validation error message.
task validate_name_error(raw: TEXT) -> TEXT:
    clean: trim [raw]
    if [clean] is empty:
        return "Nama wajib diisi dan tidak boleh hanya berisi spasi."
    if not (call is_length_between([clean], 2, 80)):
        return "Panjang nama harus antara 2 sampai 80 karakter."
    return ""

# Validate an email address and return an educational error message on failure.
# @pure
# @param  raw  TEXT  Raw submitted email address.
# @return TEXT Empty string if valid, or a descriptive validation error message.
task validate_email_error(raw: TEXT) -> TEXT:
    clean: trim [raw]
    if [clean] is empty:
        return "Email wajib diisi agar pengguna dapat diidentifikasi."
    if not (call is_valid_email([clean])):
        return "Format email tidak valid. Gunakan format seperti nama@domain.com."
    return ""

# Validate a numeric record ID and return an educational error message on failure.
# @pure
# @param  raw  TEXT  Raw submitted record ID.
# @return TEXT Empty string if valid, or a descriptive validation error message.
task validate_id_error(raw: TEXT) -> TEXT:
    clean: trim [raw]
    if [clean] is empty:
        return "ID pengguna tidak boleh kosong."
    if not (call is_positive_id([clean])):
        return "ID pengguna harus berupa angka bulat positif (misalnya 1, 2, 3)."
    return ""

# Validate an optional search query string (empty or between 1 and 50 characters).
# @pure
# @param  raw  TEXT  Raw query filter string.
# @return TEXT Empty string if valid, or a descriptive validation error message.
task validate_search_error(raw: TEXT) -> TEXT:
    clean: trim [raw]
    if [clean] is empty:
        return ""
    if not (call is_length_between([clean], 1, 50)):
        return "Kata kunci pencarian maksimal 50 karakter."
    return ""

# Validate whether `value` is a well-formed email address (`local@domain.tld`).
# @pure
# @param  value  TEXT  Candidate email string.
# @return FLAG `true` when trimmed input matches basic email syntax without spaces.
# @example
# ok: call validate_email("budi@example.com")
task validate_email(value: TEXT) -> FLAG:
    return call is_valid_email([value])

# Validate that trimmed `value` has at least `min_len` characters.
# @pure
# @param  value    TEXT    Input string to measure after trimming.
# @param  min_len  NUMBER  Minimum required character count.
# @return FLAG `true` if trimmed length is >= `min_len`.
# @example
# ok: call validate_min_len("chant", 3)
task validate_min_len(value: TEXT, min_len: NUMBER) -> FLAG:
    if [min_len] <= 0:
        return true
    clean: trim [value]
    if [clean] is empty:
        return false
    return [clean] matches "^.{[min_len],}$"

# Validate that trimmed `value` has at most `max_len` characters.
# @pure
# @param  value    TEXT    Input string to measure after trimming.
# @param  max_len  NUMBER  Maximum permitted character count.
# @return FLAG `true` if trimmed length is <= `max_len`.
# @example
# ok: call validate_max_len("chant", 10)
task validate_max_len(value: TEXT, max_len: NUMBER) -> FLAG:
    if [max_len] < 0:
        return false
    clean: trim [value]
    if [clean] is empty:
        return true
    return [clean] matches "^.{0,[max_len]}$"

# Validate that trimmed `value` is a valid integer or decimal number.
# Rejects empty strings, whitespace-padded garbage, and non-numeric tokens.
# @pure
# @param  value  TEXT  Candidate numeric text.
# @return FLAG `true` when trimmed input is a clean signed integer or decimal.
# @example
# ok: call validate_numeric("42.5")
task validate_numeric(value: TEXT) -> FLAG:
    clean: trim [value]
    if [clean] is empty:
        return false
    if not ([clean] matches "^-?[0-9]+(\\.[0-9]+)?$"):
        return false
    to number [clean] -> [_parsed] or:
        return false
    return true

# Validate that trimmed `value` matches one of the comma-separated options in `allowed_csv`.
# @pure
# @param  value        TEXT  Candidate value string.
# @param  allowed_csv  TEXT  Comma-separated list of allowed values (e.g. "admin,member,guest").
# @return FLAG `true` if trimmed `value` equals one of the trimmed CSV entries.
# @example
# ok: call validate_in("admin", "admin,member,guest")
task validate_in(value: TEXT, allowed_csv: TEXT) -> FLAG:
    clean_val: trim [value]
    if [clean_val] is empty:
        return false
    items: split [allowed_csv] by ","
    each raw_opt in [items]:
        opt: trim [raw_opt]
        skip if [opt] is empty
        if [clean_val] is [opt]:
            return true
    return false
