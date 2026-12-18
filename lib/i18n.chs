# lib/i18n.chs - Lightweight Key=Value Internationalization (i18n) Loader
#
# Loads flat `locales/<locale>.env` dictionaries outside `public/`.
# Enforces strict locale name validation to prevent path traversal (`..`, `/`, `\`).
# Always escape translated text with `html_escape()` before rendering into HTML.

import "./fwww.chs"

# Validate that a locale identifier contains only safe alphanumeric/hyphen/underscore chars.
# @pure
# @param  locale  TEXT  Candidate locale code (e.g. "en", "id", "en-US").
# @return FLAG `true` when safe to use as `locales/<locale>.env`.
task i18n_is_safe_locale(locale: TEXT) -> FLAG:
    clean: trim [locale]
    if [clean] is empty:
        return false
    if [clean] contains ".." or [clean] contains "/" or [clean] contains "\\":
        return false
    return [clean] matches "^[A-Za-z0-9_-]{2,16}$"

# Return the per-process state file path storing the active loaded locale.
# @return TEXT Path under `logs/` for the current process PID.
task i18n_state_path() -> TEXT:
    read text from "/proc/self/stat" -> [stat_raw] or:
        return "logs/.i18n_default"
    parts: split [stat_raw] by " "
    get [parts][0] -> [pid_txt] or:
        return "logs/.i18n_default"
    return "logs/.i18n_[pid_txt]"

# Load `locales/<locale>.env` and activate `locale` for subsequent `t(key)` calls.
# Rejects invalid or traversal locale names (`../`) and missing dictionary files.
# @param  locale  TEXT  Locale code to activate (e.g. "id", "en").
# @return FLAG `true` when `locales/<locale>.env` exists and was activated.
# @example
# ok: call i18n_load("id")
task i18n_load(locale: TEXT) -> FLAG:
    if not (call i18n_is_safe_locale([locale])):
        return false
    clean: trim [locale] |> lower
    dict_path: "locales/[clean].env"
    if [dict_path] does not exist:
        return false
    run exec ["mkdir", "-p", "logs"] or skip
    state_path: call i18n_state_path()
    write [clean] to [state_path] or:
        return false
    return true

# Look up `key` inside a single `locales/<locale>.env` file.
# @param  locale  TEXT  Validated locale identifier.
# @param  key     TEXT  Translation key (e.g. "welcome.title").
# @return TEXT Translated value, or empty string if absent.
task i18n_lookup_locale(locale: TEXT, key: TEXT) -> TEXT:
    if not (call i18n_is_safe_locale([locale])):
        return ""
    dict_path: "locales/[locale].env"
    if [dict_path] does not exist:
        return ""
    read text from [dict_path] -> [raw_dict] or:
        return ""
    lines: split [raw_dict] by "\n"
    each raw_line in [lines]:
        clean: trim [raw_line]
        skip if [clean] is empty or [clean] starts with "#"
        skip if not ([clean] starts with "[key]=")
        return replace "[key]=" with "" in [clean] |> trim
    return ""

# Resolve the currently active locale (loaded via `i18n_load`, `APP_LOCALE`, or `"en"`).
# @return TEXT Safe lowercase locale code.
task i18n_active_locale() -> TEXT:
    state_path: call i18n_state_path()
    if [state_path] exists:
        read text from [state_path] -> [loaded] or:
            return "en"
        clean_loaded: trim [loaded] |> lower
        if call i18n_is_safe_locale([clean_loaded]):
            return [clean_loaded]
    env_loc: call read_env_config("APP_LOCALE", "en") |> lower
    if call i18n_is_safe_locale([env_loc]):
        return [env_loc]
    return "en"

# Translate `key` using the active locale, falling back to `APP_LOCALE`/`en`, then `key`.
# @param  key  TEXT  Translation key (e.g. "welcome.title").
# @return TEXT Translated string (caller should `html_escape()` before HTML output).
# @example
# title: call t("welcome.title")
task t(key: TEXT) -> TEXT:
    clean_key: trim [key]
    if [clean_key] is empty:
        return ""
    active: call i18n_active_locale()
    val: call i18n_lookup_locale([active], [clean_key])
    if [val] is not empty:
        return [val]
    def_loc: call read_env_config("APP_LOCALE", "en") |> lower
    if [def_loc] is not [active]:
        def_val: call i18n_lookup_locale([def_loc], [clean_key])
        if [def_val] is not empty:
            return [def_val]
    if [active] is not "en" and [def_loc] is not "en":
        en_val: call i18n_lookup_locale("en", [clean_key])
        if [en_val] is not empty:
            return [en_val]
    return [clean_key]
