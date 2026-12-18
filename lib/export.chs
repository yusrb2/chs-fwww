# lib/export.chs - RFC 4180 Safe CSV Escaping & Download Response Helper
#
# Prevents CSV Formula Injection (=, +, -, @, \t, \r) in spreadsheet viewers
# and sanitizes `Content-Disposition` filenames against path traversal and CRLF.

import "./fwww.chs"

# Escape a single CSV cell per RFC 4180 with CSV Formula Injection protection.
# Prefixes cells starting with `=`, `+`, `-`, `@`, `\t`, or `\r` with `'`,
# and quotes cells containing `,`, `"`, `\r`, or `\n`.
# @pure
# @param  value  TEXT  Raw cell text.
# @return TEXT Safely escaped CSV cell string.
# @example
# safe_cell: call csv_escape_cell("=CMD|' /C calc'!A0")
task csv_escape_cell(value: TEXT) -> TEXT:
    mut safe: [value]
    if [safe] starts with "=" or [safe] starts with "+" or [safe] starts with "-" or [safe] starts with "@" or [safe] starts with "\t" or [safe] starts with "\r":
        safe = "'[safe]"
    if [safe] contains "," or [safe] contains "\"" or [safe] contains "\r" or [safe] contains "\n":
        doubled: replace "\"" with "\"\"" in [safe]
        return "\"[doubled]\""
    return [safe]

# Format a list of cell values into one RFC 4180 CSV row terminated with `\r\n`.
# @pure
# @param  cells  LIST<TEXT>  Ordered column values for one row.
# @return TEXT Comma-separated escaped CSV line ending with `\r\n`.
# @example
# line: call csv_row(["1", "Budi", "budi@example.com"])
task csv_row(cells: LIST<TEXT>) -> TEXT:
    mut line: ""
    mut idx: 0
    each cell in [cells]:
        esc: call csv_escape_cell([cell])
        if [idx] == 0:
            line = [esc]
        else:
            line = "[line],[esc]"
        idx += 1
    return "[line]\r\n"

# Validate a safe CSV download filename without traversal or control characters.
# @pure
# @param  filename  TEXT  Candidate download filename (e.g. "users.csv").
# @return FLAG `true` when safe for `Content-Disposition: attachment; filename="..."`.
task csv_is_safe_filename(filename: TEXT) -> FLAG:
    clean: trim [filename]
    if [clean] is empty:
        return false
    if [clean] contains ".." or [clean] contains "/" or [clean] contains "\\":
        return false
    if [clean] contains "\r" or [clean] contains "\n" or [clean] contains "\x00":
        return false
    return [clean] matches "^[A-Za-z0-9._-]{1,120}$"

# Emit a downloadable CSV HTTP response with hardened security and tracing headers.
# Falls back to `"export.csv"` if `filename` fails path-traversal / CRLF validation.
# @param  filename  TEXT  Suggested download filename (e.g. "users.csv").
# @param  csv_body  TEXT  Complete RFC 4180 CSV payload built with `csv_row()`.
# @return void
# @example
# call send_csv("users.csv", [csv_data])
task send_csv(filename: TEXT, csv_body: TEXT):
    mut safe_name: "export.csv"
    if call csv_is_safe_filename([filename]):
        safe_name = trim [filename]
    rid: call request_id()
    show "Status: 200 OK"
    show "Content-Type: text/csv; charset=utf-8"
    show "Content-Disposition: attachment; filename=\"[safe_name]\""
    show "Cache-Control: no-store, private"
    show "X-Content-Type-Options: nosniff"
    show "X-Request-Id: [rid]"
    show ""
    show [csv_body]
