# lib/upload.chs - Safe File Upload Validator & Storage Helper
#
# Stores validated uploads strictly outside `public/` in `UPLOAD_DIR` (`.env`, default `./uploads`)
# after rejecting path traversal, enforcing extension whitelists, generating random filenames,
# and verifying exact byte size via OS `stat -c %s`.

import "./fwww.chs"
import "./log.chs"

# Check whether lowercase extension `ext` is present in comma-separated `allowed_exts`.
# @param  ext           TEXT  Lowercase alphanumeric extension without dot (e.g. "png").
# @param  allowed_exts  TEXT  Comma-separated whitelist (e.g. "png,jpg,pdf,txt").
# @return FLAG `true` when `ext` matches one of the whitelisted extensions.
# @pure
task upload_ext_allowed(ext: TEXT, allowed_exts: TEXT) -> FLAG:
    if not ([ext] matches "^[a-z0-9]{1,10}$"):
        return false
    items: split [allowed_exts] by ","
    each raw_item in [items]:
        clean_item: trim [raw_item] |> lower
        skip if [clean_item] is empty
        if [ext] is [clean_item]:
            return true
    return false

# Validate, randomly rename, size-check, and persist an uploaded file outside `public/`.
# Rejects path traversal (`..`, `/`, `\`), disallowed extensions, and oversized payloads,
# logging the rejection reason via `log_error("upload", ...)`.
# @param  raw_filename  TEXT    Original untrusted filename submitted by the client.
# @param  content       TEXT    Uploaded file payload bytes/text.
# @param  allowed_exts  TEXT    Comma-separated allowed extensions (e.g. "png,jpg,pdf,txt").
# @param  max_bytes     NUMBER  Maximum allowed size in bytes (<= 0 uses `UPLOAD_MAX_BYTES` in .env).
# @return TEXT Safe generated filename (`<32-hex>.<ext>`) stored inside `UPLOAD_DIR`, or "" if rejected.
# @example
# stored: call upload_save_safe("report.txt", [body_file], "txt,pdf,png", 1048576)
task upload_save_safe(raw_filename: TEXT, content: TEXT, allowed_exts: TEXT, max_bytes: NUMBER) -> TEXT:
    clean_name: trim [raw_filename]
    if [clean_name] is empty:
        call log_error("upload", "Rejected upload with empty filename")
        return ""
    if [clean_name] contains ".." or [clean_name] contains "/" or [clean_name] contains "\\":
        call log_error("upload", "Rejected path traversal attempt in filename: [clean_name]")
        return ""

    parts: split [clean_name] by "."
    calc count of [parts] -> [n]
    if [n] < 2:
        call log_error("upload", "Rejected upload without file extension: [clean_name]")
        return ""
    last_idx: [n] - 1
    get [parts][last_idx] -> [raw_ext] or:
        return ""
    ext: trim [raw_ext] |> lower
    if not (call upload_ext_allowed([ext], [allowed_exts])):
        call log_error("upload", "Rejected disallowed file extension `.[ext]` for: [clean_name]")
        return ""

    mut limit_bytes: [max_bytes]
    if [limit_bytes] <= 0:
        max_cfg: call read_env_config("UPLOAD_MAX_BYTES", "1048576")
        to number [max_cfg] -> [parsed_max] or:
            limit_bytes = 1048576
        limit_bytes = [parsed_max]

    upload_dir_raw: call read_env_config("UPLOAD_DIR", "./uploads")
    upload_dir: trim [upload_dir_raw]
    if [upload_dir] is empty:
        call log_error("upload", "UPLOAD_DIR is empty")
        return ""
    run exec ["mkdir", "-p", [upload_dir]] or:
        call log_error("upload", "Failed creating UPLOAD_DIR: [upload_dir]")
        return ""

    capture exec ["openssl", "rand", "-hex", "16"] -> [raw_hex] or:
        call log_error("upload", "Failed generating random upload filename")
        return ""
    rand_stem: trim [raw_hex] |> lower
    if not ([rand_stem] matches "^[0-9a-f]{32}$"):
        call log_error("upload", "Invalid random hex generated for upload filename")
        return ""

    tmp_path: "[upload_dir]/.tmp_[rand_stem]"
    write [content] to [tmp_path] or:
        call log_error("upload", "Failed writing temporary upload payload")
        return ""

    capture exec ["stat", "-c", "%s", [tmp_path]] -> [sz_raw] or:
        run exec ["rm", "-f", [tmp_path]] or skip
        call log_error("upload", "Failed measuring uploaded payload size")
        return ""
    clean_sz: trim [sz_raw]
    to number [clean_sz] -> [actual_bytes] or:
        run exec ["rm", "-f", [tmp_path]] or skip
        call log_error("upload", "Failed parsing uploaded payload byte count")
        return ""

    if [actual_bytes] <= 0 or [actual_bytes] > [limit_bytes]:
        run exec ["rm", "-f", [tmp_path]] or skip
        call log_error("upload", "Rejected oversized or empty upload ([actual_bytes] bytes, max [limit_bytes])")
        return ""

    safe_filename: "[rand_stem].[ext]"
    final_path: "[upload_dir]/[safe_filename]"
    run exec ["mv", [tmp_path], [final_path]] or:
        run exec ["rm", "-f", [tmp_path]] or skip
        call log_error("upload", "Failed finalizing safe upload file")
        return ""
    return [safe_filename]
