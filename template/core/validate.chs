# core/validate.chs - Pure Business Validation Helpers ([PURE])
#
# All functions in this module are strictly pure (zero I/O, env, DB, or stdout).

# Validate whether `value` is a well-formed email address (`local@domain.tld`).
# @pure
# @param  value  TEXT  Candidate email string.
# @return FLAG `true` when trimmed input matches basic email syntax without spaces.
task validate_email(value: TEXT) -> FLAG:
    clean: trim [value] |> lower
    if not ([clean] matches "^.{5,120}$"):
        return false
    return [clean] matches "^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$"

# Validate that trimmed `value` has at least `min_len` characters.
# @pure
# @param  value    TEXT    Input string to measure after trimming.
# @param  min_len  NUMBER  Minimum required character count.
# @return FLAG `true` if trimmed length is >= `min_len`.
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
task validate_max_len(value: TEXT, max_len: NUMBER) -> FLAG:
    if [max_len] < 0:
        return false
    clean: trim [value]
    if [clean] is empty:
        return true
    return [clean] matches "^.{0,[max_len]}$"

# Validate that trimmed `value` is a valid integer or decimal number.
# @pure
# @param  value  TEXT  Candidate numeric text.
# @return FLAG `true` when trimmed input is a clean signed integer or decimal.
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
# @param  allowed_csv  TEXT  Comma-separated list of allowed values.
# @return FLAG `true` if trimmed `value` matches one of the CSV entries.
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
