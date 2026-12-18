# cli.chs - Laravel Artisan-Style Developer CLI for chs-fwww (Build target: ./fwww)
#
# Provides zero-bloat terminal commands for scaffolding features (manual or
# schema-driven), generating Codegen Micro-ORM models, managing versioned SQL
# migrations, listing dynamic routes, and launching a local CGI dev server.

import "./lib/fwww.chs"
import "./lib/log.chs"
import "./lib/session.chs"
import "./lib/rate_limit.chs"

# -----------------------------------------------------------------------------
# 1. Argument Validation & Filesystem Helpers
# -----------------------------------------------------------------------------

# Validate a CLI identifier (`domain`, `name`) to block path traversal and invalid symbols.
# Accepts lowercase letters, digits, hyphens, and underscores (2..40 chars).
# @param  raw  TEXT  Untrusted CLI identifier argument.
# @return FLAG `true` if `raw` matches `^[a-z][a-z0-9_-]{1,39}$`.
task cli_is_safe_ident(raw: TEXT) -> FLAG:
    clean: trim [raw]
    return [clean] matches "^[a-z][a-z0-9_-]{1,39}$"

# Validate a SQL table name using strictly lowercase letters, digits, and underscores.
# Blocks path traversal, spaces, quotes, and punctuation.
# @param  raw  TEXT  Table name argument.
# @return FLAG `true` when `raw` matches `^[a-z][a-z0-9_]{1,39}$`.
task cli_is_safe_table(raw: TEXT) -> FLAG:
    clean: trim [raw]
    return [clean] matches "^[a-z][a-z0-9_]{1,39}$"

# Convert hyphens in a CLI domain name into underscores for valid Chant task names.
# @param  domain  TEXT  Validated domain name (e.g. "order-items").
# @return TEXT Underscore identifier prefix (e.g. "order_items").
task cli_task_prefix(domain: TEXT) -> TEXT:
    return replace "-" with "_" in [domain]

# Convert a plural SQL table name into its singular Chant module/function stem.
# Uses a sentinel token so suffix replacement never alters inner substrings.
# @param  table_name  TEXT  Validated SQL table name (e.g. "users", "categories").
# @return TEXT Singular stem (e.g. "user", "category").
task cli_singularize(table_name: TEXT) -> TEXT:
    with_end: "[table_name]__END__"
    if [table_name] ends with "ies":
        return replace "ies__END__" with "y" in [with_end]
    if [table_name] ends with "s" and not ([table_name] ends with "ss"):
        return replace "s__END__" with "" in [with_end]
    return [table_name]

# Append a non-empty item onto a delimited accumulator string cleanly.
# @param  acc   TEXT  Existing accumulated text.
# @param  item  TEXT  Item to append.
# @param  sep   TEXT  Delimiter placed between items.
# @return TEXT Combined delimited string.
task cli_join_item(acc: TEXT, item: TEXT, sep: TEXT) -> TEXT:
    if [acc] is empty:
        return [item]
    return "[acc][sep][item]"

# Create a directory path recursively using shell-free `run exec ["mkdir", "-p", ...]`.
# @param  dir_path  TEXT  Target relative directory path.
# @return FLAG `true` if `mkdir -p` succeeded.
task cli_mkdir(dir_path: TEXT) -> FLAG:
    run exec ["mkdir", "-p", [dir_path]] or:
        return false
    return true

# Write generated content to `target_path` if it does not exist yet.
# Reports `[OK]` on creation or `[ERR]` if the file already exists.
# @param  target_path  TEXT  Relative output file path.
# @param  content      TEXT  Full UTF-8 file contents to write.
# @return FLAG `true` if written successfully.
task cli_write_new(target_path: TEXT, content: TEXT) -> FLAG:
    if [target_path] exists:
        show "\e[31m[ERR]\e[0m File already exists: [target_path]"
        return false
    write [content] to [target_path] or:
        show "\e[31m[ERR]\e[0m Failed to write file: [target_path]"
        return false
    show "\e[32m[OK]\e[0m  Created [target_path]"
    return true

# -----------------------------------------------------------------------------
# 2. Help Command
# -----------------------------------------------------------------------------

# Print the CLI command reference banner and usage examples.
# @return void
task cmd_help():
    show "chs-fwww CLI (Artisan-style workflow for chant-lang)"
    show ""
    show "Usage:"
    show "  ./fwww <command> [arguments]"
    show ""
    show "Available commands:"
    show "  help                         Show this command reference"
    show "  --version, -v                Print chs-fwww CLI version"
    show "  new <dir> [--force]          Create a new blank chs-fwww project in <dir>"
    show "  init [--force]               Initialize a blank chs-fwww project in current directory"
    show "  make:model <table>           Generate Codegen Micro-ORM in models/<singular>.chs"
    show "  make:feature <domain>        Scaffold CRUD feature & views manually"
    show "  make:feature --from-schema <table>"
    show "                               Scaffold model + CSRF/PRG features + form views from schema"
    show "  make:view <dom/name>         Create a standard HTML view at views/<dom>/<name>.html"
    show "  make:core <name>             Create a pure [pure] module in core/<name>.chs + test file"
    show "  migrate                      Apply pending migrations/*.sql tracked in _migrations"
    show "  migrate:rollback             Revert the latest applied migration via *.down.sql"
    show "  migrate:status               Show APPLIED / PENDING status of migrations/*.sql"
    show "  db:seed                      Seed development data from seeds/seed.sql"
    show "  route:list                   Parse main.chs and list registered static/dynamic routes"
    show "  build [--db=DRIVER]          Build app.cgi, fwww_db, and fwww_httpd (sqlite|postgres|mysql)"
    show "  test                         Build isolated app + epoll server and run automated tests"
    show "  bench                        Benchmark 1,000+ sequential keep-alive requests & check RSS stability"
    show "  cleanup                      Purge expired rate-limit rows and stale session/flash files"
    show "  watch                        Rebuild app.cgi automatically when .chs sources change"
    show "  serve [--fast]               Build app.cgi and start dev server (or epoll fwww_httpd with --fast)"
    show ""
    show "Examples:"
    show "  ./fwww migrate"
    show "  ./fwww db:seed"
    show "  ./fwww test"
    show "  ./fwww cleanup"
    show "  ./fwww migrate:rollback"
    show "  ./fwww migrate:status"
    show "  ./fwww make:model users"
    show "  ./fwww make:feature --from-schema products"
    show "  ./fwww watch"

# -----------------------------------------------------------------------------
# 3. Versioned SQL Migrations (`migrations/` + `_migrations`)
# -----------------------------------------------------------------------------

# Return lexicographically sorted `.sql` filenames inside `migrations/`.
# Uses `ls -1 migrations` shell-free so version order (`001_...`, `002_...`) is deterministic.
# @return LIST<TEXT> Sorted migration filenames (without directory prefix).
task list_migration_files() -> LIST<TEXT>:
    mut files: LIST<TEXT> = []
    if "migrations" does not exist:
        return [files]
    capture exec ["ls", "-1", "migrations"] -> [raw_ls] or:
        return [files]
    lines: split [raw_ls] by "\n"
    each raw_name in [lines]:
        fname: trim [raw_name]
        skip if [fname] is empty or not ([fname] ends with ".sql")
        skip if [fname] ends with ".down.sql"
        skip if not ([fname] matches "^[0-9A-Za-z_.-]+\\.sql$")
        add [fname] to [files]
    return [files]

# Ensure the `_migrations` tracking table exists in the configured database.
# @return FLAG `true` when table creation/check succeeds.
task ensure_migrations_table() -> FLAG:
    driver: call db_driver()
    mut ddl: "CREATE TABLE IF NOT EXISTS _migrations (version TEXT PRIMARY KEY, applied_at TEXT NOT NULL DEFAULT (datetime('now')));"
    if [driver] is "postgres":
        ddl = "CREATE TABLE IF NOT EXISTS _migrations (version TEXT PRIMARY KEY, applied_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);"
    if [driver] is "mysql":
        ddl = "CREATE TABLE IF NOT EXISTS _migrations (version VARCHAR(255) PRIMARY KEY, applied_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP);"
    return call db_exec([ddl])

# Check whether a migration version filename has already been recorded in `_migrations`.
# @param  version_name  TEXT  Migration SQL filename (e.g. "001_create_users.sql").
# @return FLAG `true` if `version_name` exists in `_migrations`.
task is_migration_applied(version_name: TEXT) -> FLAG:
    sql: TEXT = "SELECT version FROM _migrations WHERE version = ? LIMIT 1;"
    rows: call db_query_params([sql], [[version_name]])
    return [rows] is not empty

# Execute a single SQL migration file against the configured database driver shell-free.
# @param  driver    TEXT  Database driver ("sqlite", "postgres", or "mysql").
# @param  target    TEXT  Database path or connection URI.
# @param  sql_path  TEXT  Relative path to migration file (e.g. "migrations/001_create_users.sql").
# @return FLAG `true` if SQL execution returned exit code 0.
task run_sql_file(driver: TEXT, target: TEXT, sql_path: TEXT) -> FLAG:
    if "./fwww_db" exists:
        run exec ["./fwww_db", "exec-file", [driver], [target], [sql_path]] or:
            return false
        return true
    if [driver] is "sqlite":
        run exec ["sqlite3", "-batch", "-cmd", ".read [sql_path]", [target], ""] or:
            return false
        return true
    if [driver] is "postgres":
        run exec ["psql", [target], "-v", "ON_ERROR_STOP=1", "-f", [sql_path]] or:
            return false
        return true
    if [driver] is "mysql":
        run exec ["mysql", [target], "-e", "source [sql_path]"] or:
            return false
        return true
    return false

# Apply all pending `migrations/*.sql` files in filename order and record them in `_migrations`.
# @return void
task cmd_migrate():
    if not (call connect_db()):
        show "\e[31m[ERR]\e[0m Invalid or missing `.env` (check DB_DRIVER and DB_TARGET)."
        stop "migrate failed"
    if not (call ensure_migrations_table()):
        show "\e[31m[ERR]\e[0m Failed initializing `_migrations` table."
        stop "migrate failed"

    files: call list_migration_files()
    if [files] is empty:
        show "\e[31m[ERR]\e[0m No `.sql` migration files found under `migrations/`."
        stop "migrate failed"

    pair: call read_db_pair()
    dparts: split [pair] by "\x1f"
    get [dparts][0] -> [driver] or:
        stop "migrate failed"
    get [dparts][1] -> [target] or:
        stop "migrate failed"
    mut applied_count: 0
    each fname in [files]:
        skip if call is_migration_applied([fname])
        fpath: "migrations/[fname]"
        if not (call run_sql_file([driver], [target], [fpath])):
            call log_error("migrate", "Migration failed: [fpath]")
            show "\e[31m[ERR]\e[0m Migration failed at `[fpath]`."
            stop "migrate failed"
        rec_sql: TEXT = "INSERT INTO _migrations (version) VALUES (?);"
        if not (call db_exec_params([rec_sql], [[fname]])):
            show "\e[31m[ERR]\e[0m Applied `[fpath]` but failed recording `_migrations`."
            stop "migrate failed"
        show "\e[32m[OK]\e[0m  Applied [fname]"
        applied_count += 1

    if [applied_count] == 0:
        show "\e[32m[OK]\e[0m  Nothing to migrate ([driver]: [target] is up to date)"
    else:
        show "\e[32m[OK]\e[0m  Applied [applied_count] migration(s) -> [driver] ([target])"

# Display a status table showing APPLIED or PENDING for every file in `migrations/*.sql`.
# @return void
task cmd_migrate_status():
    if not (call connect_db()):
        show "\e[31m[ERR]\e[0m Invalid or missing `.env` (check DB_DRIVER and DB_TARGET)."
        stop "migrate:status failed"
    if not (call ensure_migrations_table()):
        show "\e[31m[ERR]\e[0m Failed checking `_migrations` table."
        stop "migrate:status failed"

    files: call list_migration_files()
    show "STATUS    MIGRATION"
    show "------    ---------"
    each fname in [files]:
        if call is_migration_applied([fname]):
            show "APPLIED   [fname]"
        else:
            show "PENDING   [fname]"

# -----------------------------------------------------------------------------
# 4. Schema Parser & Codegen Micro-ORM Generator (`make:model`)
# -----------------------------------------------------------------------------

# Check whether a trimmed lowercase SQL line introduces `CREATE TABLE <table>`.
# @param  clean_lower  TEXT  Trimmed lowercase SQL line.
# @param  tbl          TEXT  Validated table name.
# @return FLAG `true` if the line starts the target table definition.
task schema_line_starts_table(clean_lower: TEXT, tbl: TEXT) -> FLAG:
    if not ([clean_lower] starts with "create table "):
        return false
    if [clean_lower] contains " [tbl](" or [clean_lower] contains " [tbl] ":
        return true
    return [clean_lower] ends with " [tbl]"

# Check whether a line inside `CREATE TABLE (...)` is a constraint/comment rather than a column.
# @param  clean_lower  TEXT  Trimmed lowercase line inside table body.
# @return FLAG `true` if line should be skipped during column extraction.
task schema_is_non_col(clean_lower: TEXT) -> FLAG:
    if [clean_lower] is empty or [clean_lower] starts with "--" or [clean_lower] starts with "/*":
        return true
    if [clean_lower] starts with "primary key" or [clean_lower] starts with "unique(" or [clean_lower] starts with "unique (":
        return true
    if [clean_lower] starts with "foreign key" or [clean_lower] starts with "constraint " or [clean_lower] starts with "check(" or [clean_lower] starts with "check (" or [clean_lower] starts with ")":
        return true
    return false

# Detect whether a SQL column is auto-generated and omitted from `create`/`update` params.
# @param  col_name     TEXT  Parsed column name.
# @param  clean_lower  TEXT  Trimmed lowercase column definition line.
# @return FLAG `true` for primary keys (`id`), timestamps, `AUTOINCREMENT`, or `DEFAULT (...)`.
task schema_is_auto_col(col_name: TEXT, clean_lower: TEXT) -> FLAG:
    if [col_name] is "id" or [col_name] is "created_at" or [col_name] is "updated_at":
        return true
    if [clean_lower] contains "autoincrement" or [clean_lower] contains "auto_increment" or [clean_lower] contains " serial ":
        return true
    if [clean_lower] contains "default (" or [clean_lower] contains "default current_timestamp":
        return true
    return false

# Map a SQL column definition line to a strict Chant type (`NUMBER` or `TEXT`).
# @param  clean_lower  TEXT  Trimmed lowercase column definition line.
# @return TEXT Chant parameter type ("NUMBER" or "TEXT").
task schema_col_chant_type(clean_lower: TEXT) -> TEXT:
    if [clean_lower] contains " integer" or [clean_lower] contains " int " or [clean_lower] contains " bigint" or [clean_lower] contains " real" or [clean_lower] contains " numeric":
        return "NUMBER"
    return "TEXT"

# Extract column descriptors (`name|TYPE|auto_0_or_1`) for `tbl` from a single SQL file.
# @param  sql_path  TEXT  Relative SQL file path to scan.
# @param  tbl       TEXT  Validated target SQL table name.
# @return LIST<TEXT> Parsed column descriptors or empty list if `tbl` is absent in `sql_path`.
task parse_columns_in_file(sql_path: TEXT, tbl: TEXT) -> LIST<TEXT>:
    mut cols: LIST<TEXT> = []
    if [sql_path] does not exist:
        return [cols]
    mut in_table: false
    mut finished: false
    each raw_line in file [sql_path] or skip:
        skip if [finished]
        clean: trim [raw_line]
        low: lower [clean]
        if not [in_table] and call schema_line_starts_table([low], [tbl]):
            in_table = true
            skip
        skip if not [in_table]
        if [low] starts with ");" or [low] is ")":
            finished = true
            skip
        skip if call schema_is_non_col([low])
        tokens: split [clean] by " "
        get [tokens][0] -> [raw_col] or skip
        col_no_q: replace "\"" with "" in [raw_col]
        col_no_bt: replace "`" with "" in [col_no_q]
        col_name: lower [col_no_bt]
        skip if [col_name] is empty
        c_type: call schema_col_chant_type([low])
        mut auto_flag: "0"
        if call schema_is_auto_col([col_name], [low]):
            auto_flag = "1"
        add "[col_name]|[c_type]|[auto_flag]" to [cols]
    return [cols]

# Scan `migrations/*.sql` first, falling back to `schema.sql`, to parse `CREATE TABLE <table>`.
# @param  tbl  TEXT  Validated SQL table name.
# @return LIST<TEXT> Ordered list of parsed column descriptors.
task parse_schema_columns(tbl: TEXT) -> LIST<TEXT>:
    mig_files: call list_migration_files()
    each fname in [mig_files]:
        found: call parse_columns_in_file("migrations/[fname]", [tbl])
        if [found] is not empty:
            return [found]
    return call parse_columns_in_file("schema.sql", [tbl])

# Build Codegen Micro-ORM source for `models/<singular>.chs` with pagination & update.
# Generates `<singular>_all`, `_count`, `_paginate`, `_find`, `_search`, `_create`, `_update`, `_delete`.
# @param  tbl        TEXT        Validated SQL table name.
# @param  singular   TEXT        Singular stem for model file and function names.
# @param  cols_info  LIST<TEXT>  Parsed column descriptors.
# @return TEXT Complete `.chs` source file content.
task tpl_model_chs(tbl: TEXT, singular: TEXT, cols_info: LIST<TEXT>) -> TEXT:
    mut select_cols: ""
    mut insert_cols: ""
    mut insert_qmarks: ""
    mut update_sets: ""
    mut create_sig: ""
    mut create_doc: ""
    mut create_binds: ""
    mut search_where: ""
    mut search_binds: ""

    each info in [cols_info]:
        parts: split [info] by "|"
        get [parts][0] -> [cname] or skip
        get [parts][1] -> [ctype] or skip
        get [parts][2] -> [is_auto] or skip
        select_cols = call cli_join_item([select_cols], [cname], ", ")
        skip if [is_auto] is "1"
        insert_cols = call cli_join_item([insert_cols], [cname], ", ")
        insert_qmarks = call cli_join_item([insert_qmarks], "?", ", ")
        update_sets = call cli_join_item([update_sets], "[cname] = ?", ", ")
        create_sig = call cli_join_item([create_sig], "[cname]: [ctype]", ", ")
        create_doc = "[create_doc]# @param  [cname]  [ctype]  Value for `[tbl].[cname]` column.\n"
        create_binds = "[create_binds]    add \"\[[cname]\]\" to \[params\]\n"
        if [ctype] is "TEXT":
            search_where = call cli_join_item([search_where], "[cname] LIKE ?", " OR ")
            search_binds = "[search_binds]    add \[like_pattern\] to \[params\]\n"

    mut m: "# models/[singular].chs - Codegen Micro-ORM Model for `[tbl]`\n"
    m = "[m]#\n"
    m = "[m]# Generated by `./fwww make:model [tbl]` from migrations/schema.\n"
    m = "[m]# Zero runtime reflection overhead; uses parameterized `?` SQL queries.\n\n"
    m = "[m]import \"../lib/fwww.chs\"\n\n"
    m = "[m]# Fetch all rows from `[tbl]` ordered by newest ID descending.\n"
    m = "[m]# @return LIST<TEXT> Structured rows delimited by ASCII control separators.\n"
    m = "[m]task [singular]_all() -> LIST<TEXT>:\n"
    m = "[m]    no_params: LIST<TEXT> = \[\]\n"
    m = "[m]    sql: TEXT = \"SELECT [select_cols] FROM [tbl] ORDER BY id DESC;\"\n"
    m = "[m]    return call db_query_params(\[sql\], \[no_params\])\n\n"
    m = "[m]# Count total rows currently stored in `[tbl]`.\n"
    m = "[m]# @return NUMBER Total row count (>= 0).\n"
    m = "[m]task [singular]_count() -> NUMBER:\n"
    m = "[m]    no_params: LIST<TEXT> = \[\]\n"
    m = "[m]    sql: TEXT = \"SELECT COUNT(*) FROM [tbl];\"\n"
    m = "[m]    rows: call db_query_params(\[sql\], \[no_params\])\n"
    m = "[m]    get \[rows\]\[0\] -> \[raw_rec\] or:\n"
    m = "[m]        return 0\n"
    m = "[m]    fields: call split_fields(\[raw_rec\])\n"
    m = "[m]    get \[fields\]\[0\] -> \[cnt_txt\] or:\n"
    m = "[m]        return 0\n"
    m = "[m]    to number \[cnt_txt\] -> \[total\] or:\n"
    m = "[m]        return 0\n"
    m = "[m]    return \[total\]\n\n"
    m = "[m]# Fetch one page of `[tbl]` rows using parameterized LIMIT and OFFSET.\n"
    m = "[m]# @param  limit   NUMBER  Maximum rows per page.\n"
    m = "[m]# @param  offset  NUMBER  Zero-based row offset (`(page - 1) * limit`).\n"
    m = "[m]# @return LIST<TEXT> Structured row records for the requested page.\n"
    m = "[m]task [singular]_paginate(limit: NUMBER, offset: NUMBER) -> LIST<TEXT>:\n"
    m = "[m]    params: \[\"\[limit\]\", \"\[offset\]\"\]\n"
    m = "[m]    sql: TEXT = \"SELECT [select_cols] FROM [tbl] ORDER BY id DESC LIMIT ? OFFSET ?;\"\n"
    m = "[m]    return call db_query_params(\[sql\], \[params\])\n\n"
    m = "[m]# Find a single `[tbl]` row matching primary key `id`.\n"
    m = "[m]# @param  id  NUMBER  Primary key identifier.\n"
    m = "[m]# @return LIST<TEXT> Zero or one structured row record.\n"
    m = "[m]task [singular]_find(id: NUMBER) -> LIST<TEXT>:\n"
    m = "[m]    params: \[\"\[id\]\"\]\n"
    m = "[m]    sql: TEXT = \"SELECT [select_cols] FROM [tbl] WHERE id = ? LIMIT 1;\"\n"
    m = "[m]    return call db_query_params(\[sql\], \[params\])\n\n"
    if [search_where] is not empty:
        m = "[m]# Search `[tbl]` text columns matching substring `keyword`.\n"
        m = "[m]# @param  keyword  TEXT  Trimmed search keyword.\n"
        m = "[m]# @return LIST<TEXT> Structured matching rows ordered by ID descending.\n"
        m = "[m]task [singular]_search(keyword: TEXT) -> LIST<TEXT>:\n"
        m = "[m]    like_pattern: \"%\[keyword\]%\"\n"
        m = "[m]    mut params: \[\]\n"
        m = "[m][search_binds]"
        m = "[m]    sql: TEXT = \"SELECT [select_cols] FROM [tbl] WHERE [search_where] ORDER BY id DESC;\"\n"
        m = "[m]    return call db_query_params(\[sql\], \[params\])\n\n"
    if [insert_cols] is not empty:
        m = "[m]# Insert a new row into `[tbl]` using bound SQL parameters.\n"
        m = "[m][create_doc]# @return FLAG `true` when the INSERT statement succeeds.\n"
        m = "[m]task [singular]_create([create_sig]) -> FLAG:\n"
        m = "[m]    mut params: \[\]\n"
        m = "[m][create_binds]"
        m = "[m]    sql: TEXT = \"INSERT INTO [tbl] ([insert_cols]) VALUES ([insert_qmarks]);\"\n"
        m = "[m]    return call db_exec_params(\[sql\], \[params\])\n\n"
        m = "[m]# Update an existing row in `[tbl]` matching primary key `id`.\n"
        m = "[m]# @param  id  NUMBER  Primary key identifier to update.\n"
        m = "[m][create_doc]# @return FLAG `true` when the UPDATE statement succeeds.\n"
        m = "[m]task [singular]_update(id: NUMBER, [create_sig]) -> FLAG:\n"
        m = "[m]    mut params: \[\]\n"
        m = "[m][create_binds]"
        m = "[m]    add \"\[id\]\" to \[params\]\n"
        m = "[m]    sql: TEXT = \"UPDATE [tbl] SET [update_sets] WHERE id = ?;\"\n"
        m = "[m]    return call db_exec_params(\[sql\], \[params\])\n\n"
    m = "[m]# Delete a row from `[tbl]` by primary key `id`.\n"
    m = "[m]# @param  id  NUMBER  Primary key identifier to remove.\n"
    m = "[m]# @return FLAG `true` when the DELETE command exits cleanly.\n"
    m = "[m]task [singular]_delete(id: NUMBER) -> FLAG:\n"
    m = "[m]    params: \[\"\[id\]\"\]\n"
    m = "[m]    sql: TEXT = \"DELETE FROM [tbl] WHERE id = ?;\"\n"
    m = "[m]    return call db_exec_params(\[sql\], \[params\])\n"
    return [m]

# Parse `CREATE TABLE <table>` from `migrations/` or `schema.sql` and write `models/<singular>.chs`.
# @param  table_raw  TEXT  Target SQL table name passed on CLI.
# @return void
task cmd_make_model(table_raw: TEXT):
    tbl: trim [table_raw]
    if not (call cli_is_safe_table([tbl])):
        show "\e[31m[ERR]\e[0m Invalid table name `[tbl]`. Use lowercase letters, digits, and '_' only."
        stop "make:model failed"

    cols_info: call parse_schema_columns([tbl])
    if [cols_info] is empty:
        show "\e[31m[ERR]\e[0m Table `[tbl]` was not found in migrations/ or schema.sql."
        stop "make:model failed"
    if not (call cli_mkdir("models")):
        show "\e[31m[ERR]\e[0m Failed to create `models/` directory."
        stop "make:model failed"

    singular: call cli_singularize([tbl])
    model_src: call tpl_model_chs([tbl], [singular], [cols_info])
    out_path: "models/[singular].chs"
    if not (call cli_write_new([out_path], [model_src])):
        stop "make:model aborted"
    show "\e[32m[OK]\e[0m  Next step: import \"../../[out_path]\" inside features/"

# -----------------------------------------------------------------------------
# 5. Feature, Schema-Driven Scaffolding, View, & Core Generators
# -----------------------------------------------------------------------------

# Build manual scaffold content for `features/<domain>/list.chs`.
# @param  domain  TEXT  Validated feature domain folder name.
# @param  prefix  TEXT  Sanitized task name prefix.
# @return TEXT Complete `.chs` source with CSRF, pagination, PRG flash, and ChantDoc.
task tpl_feature_list(domain: TEXT, prefix: TEXT) -> TEXT:
    mut s: "# features/[domain]/list.chs - List & Pagination Handler (GET /[domain])\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../core/validate.chs\"\n\n"
    s = "[s]# Render `[domain]` directory view with PRG flash and CSRF tokens.\n"
    s = "[s]# @return void\n"
    s = "[s]task [prefix]_list():\n"
    s = "[s]    # 1. INPUT      - Read and normalize request data\n"
    s = "[s]    raw_query: call query_param(\"q\")\n"
    s = "[s]    keyword: trim \[raw_query\]\n\n"
    s = "[s]    # 2. VALIDATION - Enforce business rules using pure core functions\n"
    s = "[s]    search_err: call validate_search_error(\[keyword\])\n"
    s = "[s]    if \[search_err\] is not empty:\n"
    s = "[s]        call render_page(400, \"views/message.html\", \"Invalid Search\", \"msg\", \[search_err\])\n"
    s = "[s]        return\n\n"
    s = "[s]    # 3. PARAMS     - Prepare bound parameters for safe SQL execution\n"
    s = "[s]    like_pattern: \"%\[keyword\]%\"\n"
    s = "[s]    mut params: \[\]\n"
    s = "[s]    if \[keyword\] is not empty:\n"
    s = "[s]        add \[like_pattern\] to \[params\]\n\n"
    s = "[s]    # 4. SQL        - Execute explicit SQL query with `?` placeholders\n"
    s = "[s]    mut sql: \"SELECT id, name, created_at FROM [prefix] ORDER BY id DESC;\"\n"
    s = "[s]    if \[keyword\] is not empty:\n"
    s = "[s]        sql = \"SELECT id, name, created_at FROM [prefix] WHERE name LIKE ? ORDER BY id DESC;\"\n"
    s = "[s]    records: call db_query_params(\[sql\], \[params\])\n\n"
    s = "[s]    # 5. RENDER     - Send HTTP status code and escaped HTML response\n"
    s = "[s]    row_tpl: call load_view(\"views/[domain]/row.html\")\n"
    s = "[s]    mut table_rows: \"\"\n"
    s = "[s]    each record in \[records\]:\n"
    s = "[s]        fields: call split_fields(\[record\])\n"
    s = "[s]        get \[fields\]\[0\] -> \[raw_id\] or skip\n"
    s = "[s]        get \[fields\]\[1\] -> \[raw_name\] or skip\n"
    s = "[s]        get \[fields\]\[2\] -> \[raw_created\] or skip\n"
    s = "[s]        safe_id: call html_escape(\[raw_id\])\n"
    s = "[s]        safe_name: call html_escape(\[raw_name\])\n"
    s = "[s]        safe_created: call html_escape(\[raw_created\])\n"
    s = "[s]        r1: call tpl_replace(\[row_tpl\], \"id\", \[safe_id\])\n"
    s = "[s]        r2: call tpl_replace(\[r1\], \"name\", \[safe_name\])\n"
    s = "[s]        r3: call tpl_replace(\[r2\], \"created_at\", \[safe_created\])\n"
    s = "[s]        table_rows = \"\[table_rows\]\[r3\]\"\n"
    s = "[s]    if \[table_rows\] is empty:\n"
    s = "[s]        table_rows = \"<tr><td colspan=\\\"4\\\" class=\\\"empty-row\\\">No records found.</td></tr>\"\n"
    s = "[s]    call render_page_html(200, \"views/[domain]/list.html\", \"[domain]\", \"rows\", \[table_rows\])\n"
    return [s]

# Build manual scaffold content for `features/<domain>/create.chs` with CSRF and PRG.
# @param  domain  TEXT  Validated feature domain folder name.
# @param  prefix  TEXT  Sanitized task name prefix.
# @return TEXT Complete `.chs` source following 5-step PRG flow.
task tpl_feature_create(domain: TEXT, prefix: TEXT) -> TEXT:
    mut s: "# features/[domain]/create.chs - Create Handler (POST /[domain])\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../core/validate.chs\"\n\n"
    s = "[s]# Verify CSRF token, validate form input, insert record, and PRG redirect.\n"
    s = "[s]# @return void\n"
    s = "[s]task [prefix]_create():\n"
    s = "[s]    # 1. INPUT      - Read and normalize request data\n"
    s = "[s]    body: call read_body()\n"
    s = "[s]    csrf_tok: call input_text(\[body\], \"_csrf\")\n"
    s = "[s]    if not (call csrf_verify(\[csrf_tok\])):\n"
    s = "[s]        call log_error(\"csrf\", \"Rejected POST /[domain] with invalid CSRF token\")\n"
    s = "[s]        call render_page(403, \"views/message.html\", \"Forbidden\", \"msg\", \"Invalid or expired security token.\")\n"
    s = "[s]        return\n"
    s = "[s]    raw_name: call input_text(\[body\], \"name\")\n"
    s = "[s]    name: trim \[raw_name\]\n\n"
    s = "[s]    # 2. VALIDATION - Enforce business rules using pure core functions\n"
    s = "[s]    name_err: call validate_name_error(\[name\])\n"
    s = "[s]    if \[name_err\] is not empty:\n"
    s = "[s]        call flash_set(\"error\", \[name_err\])\n"
    s = "[s]        call redirect(\"/[domain]\")\n"
    s = "[s]        return\n\n"
    s = "[s]    # 3. PARAMS     - Prepare bound parameters for safe SQL execution\n"
    s = "[s]    params: \[\[name\]\]\n\n"
    s = "[s]    # 4. SQL        - Execute explicit SQL query with `?` placeholders\n"
    s = "[s]    sql: TEXT = \"INSERT INTO [prefix] (name) VALUES (?);\"\n"
    s = "[s]    ok: call db_exec_params(\[sql\], \[params\])\n"
    s = "[s]    if not \[ok\]:\n"
    s = "[s]        call flash_set(\"error\", \"Failed to save record into [prefix].\")\n"
    s = "[s]        call redirect(\"/[domain]\")\n"
    s = "[s]        return\n\n"
    s = "[s]    # 5. RENDER     - Redirect with one-time flash notification (PRG)\n"
    s = "[s]    call flash_set(\"success\", \"Saved \[name\] into [prefix].\")\n"
    s = "[s]    call redirect(\"/[domain]\")\n"
    return [s]

# Build manual scaffold content for `features/<domain>/delete.chs` with CSRF and PRG.
# @param  domain  TEXT  Validated feature domain folder name.
# @param  prefix  TEXT  Sanitized task name prefix.
# @return TEXT Complete `.chs` source following 5-step PRG flow.
task tpl_feature_delete(domain: TEXT, prefix: TEXT) -> TEXT:
    mut s: "# features/[domain]/delete.chs - Delete Handler (POST /[domain]/delete)\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../core/validate.chs\"\n\n"
    s = "[s]# Verify CSRF token, validate target ID, delete record, and PRG redirect.\n"
    s = "[s]# @return void\n"
    s = "[s]task [prefix]_delete():\n"
    s = "[s]    # 1. INPUT      - Read and normalize request data\n"
    s = "[s]    body: call read_body()\n"
    s = "[s]    csrf_tok: call input_text(\[body\], \"_csrf\")\n"
    s = "[s]    if not (call csrf_verify(\[csrf_tok\])):\n"
    s = "[s]        call log_error(\"csrf\", \"Rejected POST /[domain]/delete with invalid CSRF token\")\n"
    s = "[s]        call render_page(403, \"views/message.html\", \"Forbidden\", \"msg\", \"Invalid or expired security token.\")\n"
    s = "[s]        return\n"
    s = "[s]    raw_id: call input_text(\[body\], \"id\")\n"
    s = "[s]    item_id: trim \[raw_id\]\n\n"
    s = "[s]    # 2. VALIDATION - Enforce business rules using pure core functions\n"
    s = "[s]    id_err: call validate_id_error(\[item_id\])\n"
    s = "[s]    if \[id_err\] is not empty:\n"
    s = "[s]        call render_page(400, \"views/message.html\", \"Validation Failed\", \"msg\", \[id_err\])\n"
    s = "[s]        return\n\n"
    s = "[s]    # 3. PARAMS     - Prepare bound parameters for safe SQL execution\n"
    s = "[s]    params: \[\[item_id\]\]\n\n"
    s = "[s]    # 4. SQL        - Execute explicit SQL query with `?` placeholders\n"
    s = "[s]    delete_sql: TEXT = \"DELETE FROM [prefix] WHERE id = ?;\"\n"
    s = "[s]    ok: call db_exec_params(\[delete_sql\], \[params\])\n"
    s = "[s]    if not \[ok\]:\n"
    s = "[s]        call flash_set(\"error\", \"Database error while deleting record.\")\n"
    s = "[s]        call redirect(\"/[domain]\")\n"
    s = "[s]        return\n\n"
    s = "[s]    # 5. RENDER     - Redirect with one-time flash notification (PRG)\n"
    s = "[s]    call flash_set(\"success\", \"Deleted record ID \[item_id\].\")\n"
    s = "[s]    call redirect(\"/[domain]\")\n"
    return [s]

# Build HTML view content for `views/<domain>/list.html` with `_csrf` token.
# @param  domain  TEXT  Validated feature domain folder name.
# @return TEXT Standard HTML list and creation form view.
task tpl_view_list(domain: TEXT) -> TEXT:
    mut s: "<section class=\"page-head\">\n"
    s = "[s]    <h1>[domain]</h1>\n"
    s = "[s]    <p class=\"subtitle\">SSR flow: CSRF &rarr; Validation &rarr; Model &rarr; PRG Redirect</p>\n"
    s = "[s]</section>\n\n"
    s = "[s]<div class=\"grid-layout\">\n"
    s = "[s]    <section class=\"panel\">\n"
    s = "[s]        <h2>Add Item</h2>\n"
    s = "[s]        <form method=\"POST\" action=\"/[domain]\" class=\"stack-form\">\n"
    s = "[s]            <input type=\"hidden\" name=\"_csrf\" value=\"{{csrf}}\">\n"
    s = "[s]            <div class=\"field\">\n"
    s = "[s]                <label for=\"name\">Name</label>\n"
    s = "[s]                <input id=\"name\" name=\"name\" type=\"text\" required minlength=\"2\" maxlength=\"80\">\n"
    s = "[s]            </div>\n"
    s = "[s]            <button type=\"submit\" class=\"btn-primary\">Save</button>\n"
    s = "[s]        </form>\n"
    s = "[s]    </section>\n\n"
    s = "[s]    <section class=\"panel\">\n"
    s = "[s]        <div class=\"panel-header\">\n"
    s = "[s]            <h2>Directory</h2>\n"
    s = "[s]            <form method=\"GET\" action=\"/[domain]\" class=\"search-form\">\n"
    s = "[s]                <input name=\"q\" type=\"search\" placeholder=\"Search...\" aria-label=\"Search\">\n"
    s = "[s]                <button type=\"submit\" class=\"btn-secondary\">Search</button>\n"
    s = "[s]            </form>\n"
    s = "[s]        </div>\n"
    s = "[s]        <div class=\"table-wrap\">\n"
    s = "[s]            <table>\n"
    s = "[s]                <thead>\n"
    s = "[s]                    <tr><th>ID</th><th>Name</th><th>Created</th><th>Action</th></tr>\n"
    s = "[s]                </thead>\n"
    s = "[s]                <tbody>\n"
    s = "[s]                    {{rows}}\n"
    s = "[s]                </tbody>\n"
    s = "[s]            </table>\n"
    s = "[s]        </div>\n"
    s = "[s]    </section>\n"
    s = "[s]</div>\n"
    return [s]

# Build HTML partial content for `views/<domain>/row.html` with `_csrf` token.
# @param  domain  TEXT  Validated feature domain folder name.
# @return TEXT Partial HTML table row template.
task tpl_view_row(domain: TEXT) -> TEXT:
    mut s: "<tr>\n"
    s = "[s]    <td>{{id}}</td>\n"
    s = "[s]    <td class=\"cell-pre\">{{name}}</td>\n"
    s = "[s]    <td>{{created_at}}</td>\n"
    s = "[s]    <td>\n"
    s = "[s]        <form method=\"POST\" action=\"/[domain]/delete\" class=\"inline-form\">\n"
    s = "[s]            <input type=\"hidden\" name=\"_csrf\" value=\"{{csrf}}\">\n"
    s = "[s]            <input type=\"hidden\" name=\"id\" value=\"{{id}}\">\n"
    s = "[s]            <button type=\"submit\" class=\"btn-danger\" data-confirm-delete=\"true\">Delete</button>\n"
    s = "[s]        </form>\n"
    s = "[s]    </td>\n"
    s = "[s]</tr>\n"
    return [s]

# Scaffold a complete CRUD domain manually (`features/<domain>/` and `views/<domain>/`).
# Prints `import` and `route_match()` snippets to add to `main.chs`.
# @param  domain_raw  TEXT  Target feature domain name.
# @return void
task cmd_make_feature(domain_raw: TEXT):
    domain: trim [domain_raw]
    if not (call cli_is_safe_ident([domain])):
        show "\e[31m[ERR]\e[0m Invalid feature domain `[domain]`. Use lowercase letters, digits, '-' or '_'."
        stop "make:feature failed"

    prefix: call cli_task_prefix([domain])
    feat_dir: "features/[domain]"
    view_dir: "views/[domain]"
    if not (call cli_mkdir([feat_dir])) or not (call cli_mkdir([view_dir])):
        show "\e[31m[ERR]\e[0m Could not create directories for feature `[domain]`."
        stop "make:feature failed"

    c_list: call tpl_feature_list([domain], [prefix])
    c_create: call tpl_feature_create([domain], [prefix])
    c_delete: call tpl_feature_delete([domain], [prefix])
    v_list: call tpl_view_list([domain])
    v_row: call tpl_view_row([domain])

    ok1: call cli_write_new("[feat_dir]/list.chs", [c_list])
    ok2: call cli_write_new("[feat_dir]/create.chs", [c_create])
    ok3: call cli_write_new("[feat_dir]/delete.chs", [c_delete])
    ok4: call cli_write_new("[view_dir]/list.html", [v_list])
    ok5: call cli_write_new("[view_dir]/row.html", [v_row])

    if not ([ok1] and [ok2] and [ok3] and [ok4] and [ok5]):
        stop "make:feature aborted"

    show ""
    show "\e[32m[OK]\e[0m  Next step: add imports & routes in main.chs:"
    show "  import \"./features/[domain]/list.chs\""
    show "  import \"./features/[domain]/create.chs\""
    show "  import \"./features/[domain]/delete.chs\""
    show "  if call route_match(\"GET /[domain]\"): do [prefix]_list"
    show "  if call route_match(\"POST /[domain]\"): do [prefix]_create"
    show "  if call route_match(\"POST /[domain]/delete\"): do [prefix]_delete"

# Build schema-driven list feature using generated Micro-ORM model (`models/<singular>.chs`).
# @param  tbl       TEXT        SQL table name.
# @param  singular  TEXT        Singular model stem.
# @param  cols_info LIST<TEXT>  Parsed schema column descriptors.
# @return TEXT Complete `.chs` handler with pagination and partial rendering.
task tpl_schema_feature_list(tbl: TEXT, singular: TEXT, cols_info: LIST<TEXT>) -> TEXT:
    mut gets: ""
    mut escapes: ""
    mut replaces: ""
    mut prev_var: "row_tpl"
    mut col_idx: 0
    mut total_cols: 1

    each info in [cols_info]:
        parts: split [info] by "|"
        get [parts][0] -> [cname] or skip
        gets = "[gets]        get \[fields\]\[[col_idx]\] -> \[raw_[cname]\] or skip\n"
        escapes = "[escapes]        safe_[cname]: call html_escape(\[raw_[cname]\])\n"
        step_var: "r_[col_idx]"
        replaces = "[replaces]        [step_var]: call tpl_replace(\[[prev_var]\], \"[cname]\", \[safe_[cname]\])\n"
        prev_var = [step_var]
        col_idx += 1
        total_cols += 1

    mut s: "# features/[tbl]/list.chs - Schema-Generated List Handler (GET /[tbl])\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../core/validate.chs\"\n"
    s = "[s]import \"../../models/[singular].chs\"\n\n"
    s = "[s]# Render `[tbl]` directory with pagination (`?page=`), PRG flash, and CSRF forms.\n"
    s = "[s]# @return void\n"
    s = "[s]task [tbl]_list():\n"
    s = "[s]    # 1. INPUT      - Read and normalize page number\n"
    s = "[s]    raw_page: call query_param(\"page\")\n"
    s = "[s]    mut page: 1\n"
    s = "[s]    to number \[raw_page\] -> [p_parsed] or:\n"
    s = "[s]        page = 1\n"
    s = "[s]    if \[p_parsed\] >= 1:\n"
    s = "[s]        page = \[p_parsed\]\n\n"
    s = "[s]    # 2. VALIDATION - Compute safe page offset\n"
    s = "[s]    per_page: 10\n"
    s = "[s]    offset: (\[page\] - 1) * \[per_page\]\n\n"
    s = "[s]    # 3. PARAMS     - Typed pagination arguments for Micro-ORM\n"
    s = "[s]    total_rows: call [singular]_count()\n\n"
    s = "[s]    # 4. SQL        - Execute compiled Micro-ORM paginated query\n"
    s = "[s]    records: call [singular]_paginate(\[per_page\], \[offset\])\n\n"
    s = "[s]    # 5. RENDER     - Send HTTP status code and escaped HTML response\n"
    s = "[s]    row_tpl: call load_view(\"views/[tbl]/row.html\")\n"
    s = "[s]    mut table_rows: \"\"\n"
    s = "[s]    each record in \[records\]:\n"
    s = "[s]        fields: call split_fields(\[record\])\n"
    s = "[s][gets]"
    s = "[s][escapes]"
    s = "[s][replaces]"
    s = "[s]        table_rows = \"\[table_rows\]\[[prev_var]\]\"\n"
    s = "[s]    if \[table_rows\] is empty:\n"
    s = "[s]        table_rows = \"<tr><td colspan=\\\"[total_cols]\\\" class=\\\"empty-row\\\">No records found (total: \[total_rows\]).</td></tr>\"\n"
    s = "[s]    call render_page_html(200, \"views/[tbl]/list.html\", \"[tbl]\", \"rows\", \[table_rows\])\n"
    return [s]

# Build schema-driven create feature using `models/<singular>.chs`, CSRF check, and PRG.
# @param  tbl       TEXT        SQL table name.
# @param  singular  TEXT        Singular model stem.
# @param  cols_info LIST<TEXT>  Parsed schema column descriptors.
# @return TEXT Complete `.chs` create handler.
task tpl_schema_feature_create(tbl: TEXT, singular: TEXT, cols_info: LIST<TEXT>) -> TEXT:
    mut read_inputs: ""
    mut call_args: ""
    mut valid_checks: ""
    each info in [cols_info]:
        parts: split [info] by "|"
        get [parts][0] -> [cname] or skip
        get [parts][1] -> [ctype] or skip
        get [parts][2] -> [is_auto] or skip
        skip if [is_auto] is "1"
        read_inputs = "[read_inputs]    raw_[cname]: call input_text(\[body\], \"[cname]\")\n"
        if [ctype] is "NUMBER":
            read_inputs = "[read_inputs]    to number \[raw_[cname]\] -> \[[cname]\] or:\n"
            read_inputs = "[read_inputs]        call flash_set(\"error\", \"Invalid number for [cname].\")\n"
            read_inputs = "[read_inputs]        call redirect(\"/[tbl]\")\n"
            read_inputs = "[read_inputs]        return\n"
        else:
            read_inputs = "[read_inputs]    [cname]: trim \[raw_[cname]\]\n"
            valid_checks = "[valid_checks]    if \[[cname]\] is empty:\n"
            valid_checks = "[valid_checks]        call flash_set(\"error\", \"Field [cname] is required.\")\n"
            valid_checks = "[valid_checks]        call redirect(\"/[tbl]\")\n"
            valid_checks = "[valid_checks]        return\n"
        call_args = call cli_join_item([call_args], "\[[cname]\]", ", ")

    mut s: "# features/[tbl]/create.chs - Schema-Generated Create Handler (POST /[tbl])\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../models/[singular].chs\"\n\n"
    s = "[s]# Verify CSRF token, validate fields, insert via `[singular]_create`, and PRG redirect.\n"
    s = "[s]# @return void\n"
    s = "[s]task [tbl]_create():\n"
    s = "[s]    # 1. INPUT      - Verify CSRF token and read submitted fields\n"
    s = "[s]    body: call read_body()\n"
    s = "[s]    csrf_tok: call input_text(\[body\], \"_csrf\")\n"
    s = "[s]    if not (call csrf_verify(\[csrf_tok\])):\n"
    s = "[s]        call log_error(\"csrf\", \"Rejected POST /[tbl] with invalid CSRF token\")\n"
    s = "[s]        call render_page(403, \"views/message.html\", \"Forbidden\", \"msg\", \"Invalid or expired security token.\")\n"
    s = "[s]        return\n"
    s = "[s][read_inputs]\n"
    s = "[s]    # 2. VALIDATION - Enforce required fields before model write\n"
    s = "[s][valid_checks]\n"
    s = "[s]    # 3. PARAMS     - Bound arguments ready for Micro-ORM\n"
    s = "[s]    # 4. SQL        - Execute compiled Micro-ORM INSERT\n"
    s = "[s]    ok: call [singular]_create([call_args])\n"
    s = "[s]    if not \[ok\]:\n"
    s = "[s]        call log_error(\"[tbl]_create\", \"[singular]_create failed\")\n"
    s = "[s]        call flash_set(\"error\", \"Failed to save record into [tbl].\")\n"
    s = "[s]        call redirect(\"/[tbl]\")\n"
    s = "[s]        return\n\n"
    s = "[s]    # 5. RENDER     - Redirect with PRG success flash\n"
    s = "[s]    call flash_set(\"success\", \"Saved new record in [tbl].\")\n"
    s = "[s]    call redirect(\"/[tbl]\")\n"
    return [s]

# Build schema-driven delete feature using `models/<singular>.chs`, CSRF check, and PRG.
# @param  tbl       TEXT  SQL table name.
# @param  singular  TEXT  Singular model stem.
# @return TEXT Complete `.chs` delete handler.
task tpl_schema_feature_delete(tbl: TEXT, singular: TEXT) -> TEXT:
    mut s: "# features/[tbl]/delete.chs - Schema-Generated Delete Handler (POST /[tbl]/delete)\n\n"
    s = "[s]import \"../../lib/fwww.chs\"\n"
    s = "[s]import \"../../core/validate.chs\"\n"
    s = "[s]import \"../../models/[singular].chs\"\n\n"
    s = "[s]# Verify CSRF token, validate ID, delete via `[singular]_delete`, and PRG redirect.\n"
    s = "[s]# @return void\n"
    s = "[s]task [tbl]_delete():\n"
    s = "[s]    # 1. INPUT      - Verify CSRF token and read ID\n"
    s = "[s]    body: call read_body()\n"
    s = "[s]    csrf_tok: call input_text(\[body\], \"_csrf\")\n"
    s = "[s]    if not (call csrf_verify(\[csrf_tok\])):\n"
    s = "[s]        call log_error(\"csrf\", \"Rejected POST /[tbl]/delete with invalid CSRF token\")\n"
    s = "[s]        call render_page(403, \"views/message.html\", \"Forbidden\", \"msg\", \"Invalid or expired security token.\")\n"
    s = "[s]        return\n"
    s = "[s]    raw_id: call input_text(\[body\], \"id\")\n"
    s = "[s]    item_id: trim \[raw_id\]\n\n"
    s = "[s]    # 2. VALIDATION - Enforce positive integer ID\n"
    s = "[s]    id_err: call validate_id_error(\[item_id\])\n"
    s = "[s]    if \[id_err\] is not empty:\n"
    s = "[s]        call render_page(400, \"views/message.html\", \"Validation Failed\", \"msg\", \[id_err\])\n"
    s = "[s]        return\n\n"
    s = "[s]    # 3. PARAMS     - Convert validated ID to typed NUMBER\n"
    s = "[s]    to number \[item_id\] -> \[num_id\] or:\n"
    s = "[s]        return\n\n"
    s = "[s]    # 4. SQL        - Delete record via Micro-ORM model\n"
    s = "[s]    ok: call [singular]_delete(\[num_id\])\n"
    s = "[s]    if not \[ok\]:\n"
    s = "[s]        call log_error(\"[tbl]_delete\", \"[singular]_delete failed\")\n"
    s = "[s]        call flash_set(\"error\", \"Database error while deleting record.\")\n"
    s = "[s]        call redirect(\"/[tbl]\")\n"
    s = "[s]        return\n\n"
    s = "[s]    # 5. RENDER     - Redirect with PRG success flash\n"
    s = "[s]    call flash_set(\"success\", \"Deleted record ID \[item_id\] from [tbl].\")\n"
    s = "[s]    call redirect(\"/[tbl]\")\n"
    return [s]

# Build schema-driven HTML `views/<table>/list.html` matching parsed columns and `_csrf`.
# @param  tbl       TEXT        SQL table name.
# @param  cols_info LIST<TEXT>  Parsed schema column descriptors.
# @return TEXT Complete HTML list template with column-matching form inputs.
task tpl_schema_view_list(tbl: TEXT, cols_info: LIST<TEXT>) -> TEXT:
    mut form_fields: ""
    mut ths: ""
    each info in [cols_info]:
        parts: split [info] by "|"
        get [parts][0] -> [cname] or skip
        get [parts][1] -> [ctype] or skip
        get [parts][2] -> [is_auto] or skip
        ths = "[ths]<th>[cname]</th>"
        skip if [is_auto] is "1"
        mut in_type: "text"
        if [ctype] is "NUMBER":
            in_type = "number"
        if [cname] is "email":
            in_type = "email"
        form_fields = "[form_fields]            <div class=\"field\">\n"
        form_fields = "[form_fields]                <label for=\"[cname]\">[cname]</label>\n"
        form_fields = "[form_fields]                <input id=\"[cname]\" name=\"[cname]\" type=\"[in_type]\" required>\n"
        form_fields = "[form_fields]            </div>\n"

    mut s: "<section class=\"page-head\">\n"
    s = "[s]    <h1>[tbl]</h1>\n"
    s = "[s]    <p class=\"subtitle\">Schema-scaffolded SSR resource with CSRF protection and PRG</p>\n"
    s = "[s]</section>\n\n"
    s = "[s]<div class=\"grid-layout\">\n"
    s = "[s]    <section class=\"panel\">\n"
    s = "[s]        <h2>Create [tbl]</h2>\n"
    s = "[s]        <form method=\"POST\" action=\"/[tbl]\" class=\"stack-form\">\n"
    s = "[s]            <input type=\"hidden\" name=\"_csrf\" value=\"{{csrf}}\">\n"
    s = "[s][form_fields]            <button type=\"submit\" class=\"btn-primary\">Save</button>\n"
    s = "[s]        </form>\n"
    s = "[s]    </section>\n\n"
    s = "[s]    <section class=\"panel\">\n"
    s = "[s]        <h2>Records</h2>\n"
    s = "[s]        <div class=\"table-wrap\">\n"
    s = "[s]            <table>\n"
    s = "[s]                <thead><tr>[ths]<th>Action</th></tr></thead>\n"
    s = "[s]                <tbody>\n"
    s = "[s]                    {{rows}}\n"
    s = "[s]                </tbody>\n"
    s = "[s]            </table>\n"
    s = "[s]        </div>\n"
    s = "[s]    </section>\n"
    s = "[s]</div>\n"
    return [s]

# Build schema-driven HTML `views/<table>/row.html` matching parsed columns and `_csrf`.
# @param  tbl       TEXT        SQL table name.
# @param  cols_info LIST<TEXT>  Parsed schema column descriptors.
# @return TEXT Partial HTML table row template.
task tpl_schema_view_row(tbl: TEXT, cols_info: LIST<TEXT>) -> TEXT:
    mut tds: ""
    each info in [cols_info]:
        parts: split [info] by "|"
        get [parts][0] -> [cname] or skip
        tds = "[tds]    <td class=\"cell-pre\">{{[cname]}}</td>\n"

    mut s: "<tr>\n[tds]    <td>\n"
    s = "[s]        <form method=\"POST\" action=\"/[tbl]/delete\" class=\"inline-form\">\n"
    s = "[s]            <input type=\"hidden\" name=\"_csrf\" value=\"{{csrf}}\">\n"
    s = "[s]            <input type=\"hidden\" name=\"id\" value=\"{{id}}\">\n"
    s = "[s]            <button type=\"submit\" class=\"btn-danger\" data-confirm-delete=\"true\">Delete</button>\n"
    s = "[s]        </form>\n"
    s = "[s]    </td>\n</tr>\n"
    return [s]

# Generate model, CSRF/PRG CRUD handlers, and HTML views end-to-end from schema definition.
# @param  table_raw  TEXT  Target SQL table name passed after `--from-schema`.
# @return void
task cmd_make_feature_from_schema(table_raw: TEXT):
    tbl: trim [table_raw]
    if not (call cli_is_safe_table([tbl])):
        show "\e[31m[ERR]\e[0m Invalid table name `[tbl]`. Use lowercase letters, digits, and '_' only."
        stop "make:feature failed"

    cols_info: call parse_schema_columns([tbl])
    if [cols_info] is empty:
        show "\e[31m[ERR]\e[0m Table `[tbl]` was not found in migrations/ or schema.sql."
        stop "make:feature failed"

    if not (call cli_mkdir("models")) or not (call cli_mkdir("features/[tbl]")) or not (call cli_mkdir("views/[tbl]")):
        show "\e[31m[ERR]\e[0m Could not create target directories."
        stop "make:feature failed"

    singular: call cli_singularize([tbl])
    model_path: "models/[singular].chs"
    if [model_path] does not exist:
        model_src: call tpl_model_chs([tbl], [singular], [cols_info])
        _mok: call cli_write_new([model_path], [model_src])

    c_list: call tpl_schema_feature_list([tbl], [singular], [cols_info])
    c_create: call tpl_schema_feature_create([tbl], [singular], [cols_info])
    c_delete: call tpl_schema_feature_delete([tbl], [singular])
    v_list: call tpl_schema_view_list([tbl], [cols_info])
    v_row: call tpl_schema_view_row([tbl], [cols_info])

    _ok1: call cli_write_new("features/[tbl]/list.chs", [c_list])
    _ok2: call cli_write_new("features/[tbl]/create.chs", [c_create])
    _ok3: call cli_write_new("features/[tbl]/delete.chs", [c_delete])
    _ok4: call cli_write_new("views/[tbl]/list.html", [v_list])
    _ok5: call cli_write_new("views/[tbl]/row.html", [v_row])

    show ""
    show "\e[32m[OK]\e[0m  Next step: register routes in main.chs:"
    show "  import \"./features/[tbl]/list.chs\""
    show "  import \"./features/[tbl]/create.chs\""
    show "  import \"./features/[tbl]/delete.chs\""
    show "  if call route_match(\"GET /[tbl]\"): do [tbl]_list"
    show "  if call route_match(\"POST /[tbl]\"): do [tbl]_create"
    show "  if call route_match(\"POST /[tbl]/delete\"): do [tbl]_delete"

# Scaffold a standalone HTML view template under `views/<domain>/<name>.html`.
# @param  target_raw  TEXT  Slash-delimited view target formatted as `domain/name`.
# @return void
task cmd_make_view(target_raw: TEXT):
    clean: trim [target_raw]
    parts: split [clean] by "/"
    calc count of [parts] -> [n]
    if [n] != 2:
        show "\e[31m[ERR]\e[0m Usage: ./fwww make:view <domain/name> (e.g. products/show)"
        stop "make:view failed"

    get [parts][0] -> [domain] or:
        stop "make:view failed"
    get [parts][1] -> [vname] or:
        stop "make:view failed"

    if not (call cli_is_safe_ident([domain])) or not (call cli_is_safe_ident([vname])):
        show "\e[31m[ERR]\e[0m Invalid view path `[clean]`. Use lowercase alphanumeric names only."
        stop "make:view failed"

    view_dir: "views/[domain]"
    if not (call cli_mkdir([view_dir])):
        show "\e[31m[ERR]\e[0m Could not create directory `[view_dir]`."
        stop "make:view failed"

    mut html: "<section class=\"panel\">\n"
    html = "[html]    <h1>[domain] / [vname]</h1>\n"
    html = "[html]    <p>{{content}}</p>\n"
    html = "[html]</section>\n"

    _ok: call cli_write_new("[view_dir]/[vname].html", [html])

# Scaffold a pure `[pure]` module in `core/<name>.chs` and companion `core/<name>_test.chs`.
# @param  name_raw  TEXT  Pure module base name from CLI argument 2.
# @return void
task cmd_make_core(name_raw: TEXT):
    name: trim [name_raw]
    if not (call cli_is_safe_ident([name])):
        show "\e[31m[ERR]\e[0m Invalid module name `[name]`. Use lowercase letters, digits, '-' or '_'."
        stop "make:core failed"

    prefix: call cli_task_prefix([name])
    if not (call cli_mkdir("core")):
        show "\e[31m[ERR]\e[0m Could not ensure `core/` directory."
        stop "make:core failed"

    mut mod_src: "# core/[name].chs - Pure Business Logic Module ([PURE])\n\n"
    mod_src = "[mod_src]# Verify non-empty trimmed text inside `[prefix]` domain rules.\n"
    mod_src = "[mod_src]# @pure\n"
    mod_src = "[mod_src]# @param  raw  TEXT  Raw input string.\n"
    mod_src = "[mod_src]# @return FLAG `true` if trimmed input is non-empty.\n"
    mod_src = "[mod_src]task [prefix]_is_present(raw: TEXT) -> FLAG:\n"
    mod_src = "[mod_src]    clean: trim \[raw\]\n"
    mod_src = "[mod_src]    return \[clean\] is not empty\n"

    mut tst_src: "# core/[name]_test.chs - Standalone Unit Tests for core/[name].chs\n\n"
    tst_src = "[tst_src]import \"./[name].chs\"\n\n"
    tst_src = "[tst_src]test \"[prefix]_is_present validates non-empty text\":\n"
    tst_src = "[tst_src]    assert call [prefix]_is_present(\"ok\") is true\n"
    tst_src = "[tst_src]    assert call [prefix]_is_present(\"   \") is false\n"

    ok1: call cli_write_new("core/[name].chs", [mod_src])
    ok2: call cli_write_new("core/[name]_test.chs", [tst_src])
    if not ([ok1] and [ok2]):
        stop "make:core aborted"

    show "\e[32m[OK]\e[0m  Inspect purity: chant inspect core/[name].chs"
    show "\e[32m[OK]\e[0m  Run tests:      chant test --sanitize core/[name]_test.chs"

# -----------------------------------------------------------------------------
# 6. Route Inspection & Local CGI Dev Server
# -----------------------------------------------------------------------------

# Read `main.chs` and render registered static and dynamic (`:id`) routes cleanly.
# @return void
task cmd_route_list():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "route:list failed"

    show "METHOD   PATH                     HANDLER"
    show "------   ----                     -------"
    mut in_match: false
    mut count: 0
    each raw_line in file "main.chs" or stop "Failed reading main.chs":
        clean_line: trim [raw_line]
        if [clean_line] starts with "test ":
            in_match = false
            skip
        if [clean_line] starts with "match ":
            in_match = true
            skip
        if [clean_line] starts with "if call route_match(\"":
            q_parts: split [clean_line] by "\""
            get [q_parts][1] -> [pat] or skip
            show "[pat]"
            count += 1
            skip
        skip if not [in_match]
        skip if not ([clean_line] starts with "\"") or not ([clean_line] contains "->")
        arms: split [clean_line] by "->"
        get [arms][0] -> [lhs_raw] or skip
        get [arms][1] -> [rhs_raw] or skip
        lhs_no_q: replace "\"" with "" in [lhs_raw]
        lhs_clean: trim [lhs_no_q]
        rhs_clean: trim [rhs_raw]
        route_parts: split [lhs_clean] by " "
        get [route_parts][0] -> [method] or skip
        get [route_parts][1] -> [path] or skip
        show "[method]     [path]                 [rhs_clean]"
        count += 1
    show ""
    show "\e[32m[OK]\e[0m  Listed [count] route(s) from main.chs"

# Build `app.cgi` and launch a lightweight local HTTP+CGI development server on :8080.
# Resolve `--db=<driver>` from CLI arguments or fall back to `.env` `DB_DRIVER`.
# @return TEXT Normalized driver ("sqlite", "postgres", or "mysql").
task resolve_db_arg_or_env() -> TEXT:
    arg 2 or "" -> [a2]
    arg 3 or "" -> [a3]
    mut candidate: ""
    if [a2] starts with "--db=":
        candidate = replace "--db=" with "" in [a2]
    if [a3] starts with "--db=":
        candidate = replace "--db=" with "" in [a3]
    clean: trim [candidate] |> lower
    if [clean] is "sqlite" or [clean] is "postgres" or [clean] is "mysql":
        return [clean]
    return call db_driver()

# Map a database driver name to its C runtime implementation file.
# @pure
# @param  driver  TEXT  Driver name ("sqlite", "postgres", or "mysql").
# @return TEXT Path to C driver source file.
task driver_c_source(driver: TEXT) -> TEXT:
    if [driver] is "postgres":
        return "runtime/fwww_pg.c"
    if [driver] is "mysql":
        return "runtime/fwww_mysql.c"
    return "runtime/fwww_sqlite.c"

# Map a database driver name to its C linker library flag.
# @pure
# @param  driver  TEXT  Driver name ("sqlite", "postgres", or "mysql").
# @return TEXT Linker flag (e.g. "-lsqlite3", "-lpq", "-lmariadb").
task driver_link_flag(driver: TEXT) -> TEXT:
    if [driver] is "postgres":
        return "-lpq"
    if [driver] is "mysql":
        return "-lmariadb"
    return "-lsqlite3"

# Compile `runtime/fwww_db_cli.c` with the single selected DB driver into `out_path`.
# @param  driver    TEXT  Selected driver ("sqlite", "postgres", or "mysql").
# @param  out_path  TEXT  Output binary path (e.g. "fwww_db").
# @return FLAG `true` on clean compilation.
task compile_fwww_db(driver: TEXT, out_path: TEXT) -> FLAG:
    drv_src: call driver_c_source([driver])
    drv_lib: call driver_link_flag([driver])
    run exec ["gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-Iruntime", "runtime/fwww_db_cli.c", [drv_src], [drv_lib], "-o", [out_path]] or:
        return false
    return true

# Compile the Linux `epoll` keep-alive HTTP/1.1 server (`runtime/fwww_net.c`) into `out_path`.
# Uses `-O3 -flto -DNDEBUG` (plus `-march=native` when `--native` is passed).
# @param  driver    TEXT  Selected driver ("sqlite", "postgres", or "mysql").
# @param  out_path  TEXT  Output binary path (e.g. "fwww_httpd").
# @return FLAG `true` on clean compilation.
task compile_fwww_httpd(driver: TEXT, out_path: TEXT) -> FLAG:
    drv_src: call driver_c_source([driver])
    drv_lib: call driver_link_flag([driver])
    arg 2 or "" -> [a2]
    arg 3 or "" -> [a3]
    if [a2] is "--native" or [a3] is "--native":
        run exec ["gcc", "-std=c11", "-O3", "-flto", "-DNDEBUG", "-march=native", "-Wall", "-Wextra", "-Iruntime", "-DFWWW_NET_MAIN", "runtime/fwww_arena.c", "runtime/fwww_net.c", [drv_src], [drv_lib], "-lpthread", "-o", [out_path]] or:
            return false
        return true
    run exec ["gcc", "-std=c11", "-O3", "-flto", "-DNDEBUG", "-Wall", "-Wextra", "-Iruntime", "-DFWWW_NET_MAIN", "runtime/fwww_arena.c", "runtime/fwww_net.c", [drv_src], [drv_lib], "-lpthread", "-o", [out_path]] or:
        return false
    return true

# Build production binaries: `./app.cgi`, `./fwww_db`, and `./fwww_httpd`.
# Links only the selected `--db=DRIVER` client library (zero unused driver bloat).
# @return void
task cmd_build():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "build failed"
    chant_bin: call resolve_chant_bin()
    if [chant_bin] is empty:
        show "\e[31m[ERR]\e[0m `chant` compiler binary not found in PATH."
        stop "build failed"
    driver: call resolve_db_arg_or_env()
    run exec [[chant_bin], "build", "main.chs", "-o", "app.cgi"] or:
        show "\e[31m[ERR]\e[0m Failed compiling main.chs -> app.cgi"
        stop "build failed"
    show "\e[32m[OK]\e[0m  Built ./app.cgi"
    if call compile_fwww_db([driver], "fwww_db"):
        show "\e[32m[OK]\e[0m  Built ./fwww_db (driver=[driver])"
    else:
        show "\e[31m[ERR]\e[0m Failed compiling ./fwww_db for driver=[driver] (install dev library headers)."
        stop "build failed"
    if call compile_fwww_httpd([driver], "fwww_httpd"):
        show "\e[32m[OK]\e[0m  Built ./fwww_httpd (epoll multi-worker, driver=[driver])"
    else:
        show "\e[31m[ERR]\e[0m Failed compiling ./fwww_httpd for driver=[driver]."
        stop "build failed"

# Build `main.chs` and start a local HTTP server (`--fast` uses native `epoll` `./fwww_httpd`).
# Serves `/public/*` statically and forwards dynamic routes + headers to `./app.cgi`.
# @return void
task cmd_serve():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "serve failed"

    chant_bin: call resolve_chant_bin()
    if [chant_bin] is empty:
        show "\e[31m[ERR]\e[0m `chant` compiler binary not found in PATH."
        show "      Build manually: chant build main.chs -o app.cgi"
        stop "serve failed"

    run exec [[chant_bin], "build", "main.chs", "-o", "app.cgi"] or:
        show "\e[31m[ERR]\e[0m Failed to compile main.chs -> app.cgi"
        stop "serve failed"
    show "\e[32m[OK]\e[0m  Built ./app.cgi"

    arg 2 or "" -> [serve_flag]
    if [serve_flag] is "--fast":
        driver: call db_driver()
        if not (call compile_fwww_db([driver], "fwww_db")):
            show "\e[31m[ERR]\e[0m Failed compiling ./fwww_db for --fast mode."
            stop "serve failed"
        if not (call compile_fwww_httpd([driver], "fwww_httpd")):
            show "\e[31m[ERR]\e[0m Failed compiling ./fwww_httpd for --fast mode."
            stop "serve failed"
        port: call read_env_config("HTTP_PORT", "8080")
        workers: call read_env_config("WORKER_COUNT", "2")
        show "\e[32m[OK]\e[0m  Starting epoll fwww_httpd on :[port] (workers=[workers], db=[driver])"
        run exec ["./fwww_httpd", [port], [workers], "./app.cgi"] or:
            show "\e[31m[ERR]\e[0m fwww_httpd stopped with error."
        return

    capture exec ["which", "python3"] -> [_py_bin] or:
        show "\e[31m[ERR]\e[0m python3 not found for local CGI dev server."
        stop "serve failed"

    mut srv: "import http.server, mimetypes, os, subprocess, urllib.parse\n"
    srv = "[srv]class H(http.server.BaseHTTPRequestHandler):\n"
    srv = "[srv]    def handle_cgi(self):\n"
    srv = "[srv]        u = urllib.parse.urlsplit(self.path)\n"
    srv = "[srv]        if u.path.startswith('/public/'):\n"
    srv = "[srv]            fp = os.path.normpath(u.path.lstrip('/'))\n"
    srv = "[srv]            if fp.startswith('public/') and os.path.isfile(fp):\n"
    srv = "[srv]                mt = mimetypes.guess_type(fp)\[0\] or 'application/octet-stream'\n"
    srv = "[srv]                data = open(fp, 'rb').read()\n"
    srv = "[srv]                self.send_response(200)\n"
    srv = "[srv]                self.send_header('Content-Type', mt)\n"
    srv = "[srv]                self.end_headers()\n"
    srv = "[srv]                self.wfile.write(data)\n"
    srv = "[srv]                return\n"
    srv = "[srv]        cl = int(self.headers.get('Content-Length', '0') or '0')\n"
    srv = "[srv]        body = self.rfile.read(cl) if cl > 0 else b''\n"
    srv = "[srv]        env = os.environ.copy()\n"
    srv = "[srv]        env\['REQUEST_METHOD'\] = self.command\n"
    srv = "[srv]        env\['PATH_INFO'\] = u.path or '/'\n"
    srv = "[srv]        env\['QUERY_STRING'\] = u.query\n"
    srv = "[srv]        env\['CONTENT_LENGTH'\] = str(len(body))\n"
    srv = "[srv]        if 'Cookie' in self.headers: env\['HTTP_COOKIE'\] = self.headers\['Cookie'\]\n"
    srv = "[srv]        p = subprocess.run(\['./app.cgi'\], input=body, env=env, capture_output=True)\n"
    srv = "[srv]        head, _, payload = p.stdout.partition(b'\\n\\n')\n"
    srv = "[srv]        code = 200\n"
    srv = "[srv]        hdrs = \[\]\n"
    srv = "[srv]        for ln in head.decode('utf-8', 'replace').splitlines():\n"
    srv = "[srv]            if ':' in ln:\n"
    srv = "[srv]                k, v = ln.split(':', 1)\n"
    srv = "[srv]                if k.lower() == 'status': code = int(v.strip().split()\[0\])\n"
    srv = "[srv]                else: hdrs.append((k.strip(), v.strip()))\n"
    srv = "[srv]        self.send_response(code)\n"
    srv = "[srv]        for k, v in hdrs: self.send_header(k, v)\n"
    srv = "[srv]        self.end_headers()\n"
    srv = "[srv]        self.wfile.write(payload)\n"
    srv = "[srv]    def do_GET(self): self.handle_cgi()\n"
    srv = "[srv]    def do_POST(self): self.handle_cgi()\n"
    srv = "[srv]print('\[OK\]  Listening at http://127.0.0.1:8080/users (Ctrl+C to stop)', flush=True)\n"
    srv = "[srv]http.server.HTTPServer(('127.0.0.1', 8080), H).serve_forever()\n"

    run exec ["python3", "-c", [srv]] or:
        show "\e[31m[ERR]\e[0m Dev server stopped with error."

# Seed development data from `seeds/seed.sql` into the database configured in `.env`.
# @return void
task cmd_db_seed():
    if not (call connect_db()):
        show "\e[31m[ERR]\e[0m Invalid or missing `.env` (check DB_DRIVER and DB_TARGET)."
        stop "db:seed failed"
    if "seeds/seed.sql" does not exist:
        show "\e[31m[ERR]\e[0m Missing `seeds/seed.sql`."
        stop "db:seed failed"
    pair: call read_db_pair()
    dparts: split [pair] by "\x1f"
    get [dparts][0] -> [driver] or:
        stop "migrate failed"
    get [dparts][1] -> [target] or:
        stop "migrate failed"
    if not (call run_sql_file([driver], [target], "seeds/seed.sql")):
        call log_error("db:seed", "Failed applying seeds/seed.sql")
        show "\e[31m[ERR]\e[0m Seed failed on `[driver]` (`[target]`)."
        stop "db:seed failed"
    show "\e[32m[OK]\e[0m  Seeded database from seeds/seed.sql -> [driver] ([target])"

# Revert the latest applied migration using its `migrations/<stem>.down.sql` pair.
# Refuses cleanly with `[ERR]` without deleting from `_migrations` if `.down.sql` is absent.
# @return void
task cmd_migrate_rollback():
    if not (call connect_db()):
        show "\e[31m[ERR]\e[0m Invalid or missing `.env` (check DB_DRIVER and DB_TARGET)."
        stop "migrate:rollback failed"
    if not (call ensure_migrations_table()):
        show "\e[31m[ERR]\e[0m Failed checking `_migrations` table."
        stop "migrate:rollback failed"

    no_params: LIST<TEXT> = []
    latest_sql: TEXT = "SELECT version FROM _migrations ORDER BY version DESC LIMIT 1;"
    rows: call db_query_params([latest_sql], [no_params])
    get [rows][0] -> [raw_rec] or:
        show "\e[32m[OK]\e[0m  No applied migrations to roll back."
        return
    fields: call split_fields([raw_rec])
    get [fields][0] -> [version] or:
        show "\e[31m[ERR]\e[0m Failed reading latest version from `_migrations`."
        stop "migrate:rollback failed"

    with_end: "[version]__END__"
    down_name: replace ".sql__END__" with ".down.sql" in [with_end]
    down_path: "migrations/[down_name]"
    if [down_path] does not exist:
        show "\e[31m[ERR]\e[0m Missing rollback file `[down_path]` for `[version]`."
        stop "migrate:rollback failed"

    pair: call read_db_pair()
    dparts: split [pair] by "\x1f"
    get [dparts][0] -> [driver] or:
        stop "migrate failed"
    get [dparts][1] -> [target] or:
        stop "migrate failed"
    if not (call run_sql_file([driver], [target], [down_path])):
        call log_error("migrate:rollback", "Rollback SQL failed: [down_path]")
        show "\e[31m[ERR]\e[0m Rollback failed while running `[down_path]`."
        stop "migrate:rollback failed"

    del_sql: TEXT = "DELETE FROM _migrations WHERE version = ?;"
    if not (call db_exec_params([del_sql], [[version]])):
        show "\e[31m[ERR]\e[0m Executed `[down_path]` but failed removing `[version]` from `_migrations`."
        stop "migrate:rollback failed"
    show "\e[32m[OK]\e[0m  Rolled back [version] via [down_path]"

# Capture modification timestamps for `.chs` source files across core app directories.
# @return TEXT Combined `<path>:<mtime>` fingerprint string.
task watch_snapshot() -> TEXT:
    capture exec ["find", "main.chs", "lib", "core", "models", "features", "-type", "f", "-name", "*.chs", "-exec", "stat", "-c", "%n:%Y", "{}", "+"] -> [snap] or:
        return ""
    return [snap]

# Read millisecond epoch timestamp via `date +%s%3N` for rebuild timing reports.
# @return NUMBER Epoch milliseconds.
task watch_now_ms() -> NUMBER:
    capture exec ["date", "+%s%3N"] -> [raw_ms] or:
        return 0
    clean: trim [raw_ms]
    to number [clean] -> [ms] or:
        return 0
    return [ms]

# Perform one build of `main.chs -> app.cgi` and print timed `[OK]` / `[ERR]` status.
# @return void
task watch_rebuild_once():
    chant_bin: call resolve_chant_bin()
    t0: call watch_now_ms()
    mut ok: true
    run exec [[chant_bin], "build", "main.chs", "-o", "app.cgi"] or:
        ok = false
    t1: call watch_now_ms()
    elapsed: [t1] - [t0]
    if [ok]:
        show "\e[32m[OK]\e[0m  Rebuilt ./app.cgi in [elapsed] ms"
    else:
        show "\e[31m[ERR]\e[0m Build failed ([elapsed] ms) — waiting for fixes..."

# Poll project `.chs` modification timestamps and auto-rebuild `app.cgi` on save.
# @return void
task cmd_watch():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "watch failed"
    chant_bin: call resolve_chant_bin()
    if [chant_bin] is empty:
        show "\e[31m[ERR]\e[0m `chant` compiler binary not found in PATH."
        stop "watch failed"

    show "\e[32m[OK]\e[0m  Watching main.chs, lib/, core/, models/, features/ (Ctrl+C to stop)..."
    mut prev_sig: call watch_snapshot()
    do watch_rebuild_once
    repeat forever:
        run exec ["sleep", "1"] or stop "watch interrupted"
        cur_sig: call watch_snapshot()
        if [cur_sig] is not [prev_sig]:
            prev_sig = [cur_sig]
            do watch_rebuild_once

# Resolve the `chant` compiler binary path (`CHANT_BIN`, workspace target, or PATH).
# @return TEXT Executable `chant` path or empty string if unavailable.
task resolve_chant_bin() -> TEXT:
    env "CHANT_BIN" or "" -> [env_bin]
    clean_env: trim [env_bin]
    if [clean_env] is not empty and [clean_env] exists:
        return [clean_env]
    if "/home/yusrTix/Projects/chant-lang/target/release/chant" exists:
        return "/home/yusrTix/Projects/chant-lang/target/release/chant"
    capture exec ["which", "chant"] -> [path_bin] or:
        return ""
    clean_path: trim [path_bin]
    if [clean_path] is not empty:
        return [clean_path]
    return ""

# Clean expired rate-limit records and stale session/flash files (`cron` / `systemd timer` friendly).
# @return void
task cmd_cleanup():
    rl_purged: call rate_limit_cleanup(0)
    sess_purged: call session_cleanup(86400)
    show "\e[32m[OK]\e[0m  Cleaned [rl_purged] expired rate-limit row(s) and [sess_purged] expired session/flash file(s)."

# Build `main.chs` and run automated HTTP/CGI integration scenarios against an isolated temp DB.
# Exits non-zero if any scenario fails and removes all temporary test artifacts afterward.
# @return void
task cmd_test():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "test failed"
    chant_bin: call resolve_chant_bin()
    if [chant_bin] is empty:
        show "\e[31m[ERR]\e[0m `chant` compiler binary not found in PATH or CHANT_BIN."
        stop "test failed"

    tmp_cgi: "/tmp/chs_fwww_cli_test.cgi"
    tmp_db: "/tmp/chs_fwww_cli_test.db"
    tmp_log: "/tmp/chs_fwww_cli_test.log"
    tmp_httpd: "/tmp/chs_fwww_cli_test_httpd"
    run exec ["rm", "-f", [tmp_cgi], [tmp_db], [tmp_log], [tmp_httpd]] or skip
    run exec [[chant_bin], "build", "main.chs", "-o", [tmp_cgi]] or:
        show "\e[31m[ERR]\e[0m Failed compiling main.chs for test run."
        stop "test failed"
    if not (call compile_fwww_httpd("sqlite", [tmp_httpd])):
        run exec ["rm", "-f", [tmp_cgi], [tmp_db], [tmp_log], [tmp_httpd]] or skip
        show "\e[31m[ERR]\e[0m Failed compiling epoll fwww_httpd for test run."
        stop "test failed"

    mig_files: call list_migration_files()
    each fname in [mig_files]:
        if not (call run_sql_file("sqlite", [tmp_db], "migrations/[fname]")):
            run exec ["rm", "-f", [tmp_cgi], [tmp_db], [tmp_log]] or skip
            show "\e[31m[ERR]\e[0m Failed applying test migration migrations/[fname]."
            stop "test failed"

    capture exec ["which", "python3"] -> [_py_bin] or:
        run exec ["rm", "-f", [tmp_cgi], [tmp_db], [tmp_log]] or skip
        show "\e[31m[ERR]\e[0m python3 is required to drive simulated HTTP/CGI stdin tests."
        stop "test failed"

    mut py: "import http.client, os, re, signal, subprocess, sys, time, urllib.parse\n"
    py = "[py]cgi_bin, tmp_db, tmp_log, httpd_bin = sys.argv\[1:5\]\n"
    py = "[py]passed = 0\n"
    py = "[py]failed = 0\n"
    py = "[py]def run_req(method, path, body='', cookie='', app_env='development', drv='sqlite', ip='10.7.0.1'):\n"
    py = "[py]    env = os.environ.copy()\n"
    py = "[py]    env\['REQUEST_METHOD'\] = method\n"
    py = "[py]    env\['PATH_INFO'\] = path\n"
    py = "[py]    env\['QUERY_STRING'\] = ''\n"
    py = "[py]    env\['CONTENT_TYPE'\] = 'application/x-www-form-urlencoded'\n"
    py = "[py]    env\['CONTENT_LENGTH'\] = str(len(body.encode('utf-8')))\n"
    py = "[py]    env\['DB_TARGET'\] = tmp_db\n"
    py = "[py]    env\['LOG_PATH'\] = tmp_log\n"
    py = "[py]    env\['APP_ENV'\] = app_env\n"
    py = "[py]    env\['DB_DRIVER'\] = drv\n"
    py = "[py]    env\['REMOTE_ADDR'\] = ip\n"
    py = "[py]    if cookie: env\['HTTP_COOKIE'\] = cookie\n"
    py = "[py]    else: env.pop('HTTP_COOKIE', None)\n"
    py = "[py]    return subprocess.run(\[cgi_bin\], input=body, env=env, text=True, capture_output=True).stdout\n"
    py = "[py]def check(name, cond):\n"
    py = "[py]    global passed, failed\n"
    py = "[py]    if cond:\n"
    py = "[py]        passed += 1\n"
    py = "[py]        print(f'\[PASS\] {name}')\n"
    py = "[py]    else:\n"
    py = "[py]        failed += 1\n"
    py = "[py]        print(f'\[FAIL\] {name}')\n"
    py = "[py]r_root = run_req('GET', '/')\n"
    py = "[py]check('GET / returns 200 OK', 'Status: 200 OK' in r_root)\n"
    py = "[py]r_get = run_req('GET', '/users')\n"
    py = "[py]sec_ok = all(h in r_get for h in \['X-Content-Type-Options: nosniff', 'X-Frame-Options: DENY', 'Referrer-Policy: strict-origin-when-cross-origin', \"Content-Security-Policy: default-src 'self'\"\])\n"
    py = "[py]cm = re.search(r'^Set-Cookie:\\s*(fwww_sid=\[^;\\r\\n\]+)', r_get, re.M)\n"
    py = "[py]tm = re.search(r'name=\"_csrf\" value=\"(\[0-9a-f\]{32})\"', r_get)\n"
    py = "[py]ck = cm.group(1) if cm else ''\n"
    py = "[py]csrf = tm.group(1) if tm else ''\n"
    py = "[py]check('GET /users returns 200, security headers, cookie, and _csrf', ('Status: 200 OK' in r_get and sec_ok and bool(ck) and bool(csrf)))\n"
    py = "[py]r_health = run_req('GET', '/health')\n"
    py = "[py]check('GET /health returns 200 JSON with db up', ('Status: 200 OK' in r_health and '\"status\":\"ok\"' in r_health and '\"db\":\"up\"' in r_health))\n"
    py = "[py]r_metrics = run_req('GET', '/metrics')\n"
    py = "[py]check('GET /metrics returns Prometheus metrics', ('Status: 200 OK' in r_metrics and 'fwww_requests_total' in r_metrics and 'fwww_db_up 1' in r_metrics))\n"
    py = "[py]r_404 = run_req('GET', '/route-tidak-ada', cookie=ck)\n"
    py = "[py]check('GET /route-tidak-ada renders custom 404 page', ('Status: 404 Not Found' in r_404 and 'Halaman Tidak Ditemukan' in r_404))\n"
    py = "[py]r_403 = run_req('POST', '/users', body=urllib.parse.urlencode({'name':'Mallory','email':'m@x.com'}), cookie=ck)\n"
    py = "[py]check('POST /users without _csrf returns custom 403 page', ('Status: 403 Forbidden' in r_403 and 'Akses Ditolak' in r_403))\n"
    py = "[py]r_303 = run_req('POST', '/users', body=urllib.parse.urlencode({'_csrf':csrf,'name':'Budi','email':'budi@x.com'}), cookie=ck, ip='10.7.0.2')\n"
    py = "[py]check('POST /users with valid _csrf issues 303 See Other -> /users', ('Status: 303 See Other' in r_303 and 'Location: /users' in r_303))\n"
    py = "[py]run_req('POST', '/users', body=urllib.parse.urlencode({'_csrf':csrf,'name':'<script>alert(1)</script>','email':'xss@x.com'}), cookie=ck, ip='10.7.0.3')\n"
    py = "[py]run_req('POST', '/users', body=urllib.parse.urlencode({'_csrf':csrf,'name':\"' OR 1=1 --\",'email':'sqli@x.com'}), cookie=ck, ip='10.7.0.4')\n"
    py = "[py]r_list = run_req('GET', '/users', cookie=ck)\n"
    py = "[py]check('XSS and SQLi payloads escaped in HTML without breaking DB queries', ('&lt;script&gt;alert(1)&lt;/script&gt;' in r_list and '<script>alert(1)</script>' not in r_list and '&#39; OR 1=1 --' in r_list))\n"
    py = "[py]r_500 = run_req('GET', '/users', cookie=ck, app_env='production', drv='invalid_driver')\n"
    py = "[py]check('APP_ENV=production hides technical detail on 500 error page', ('Status: 500 Internal Server Error' in r_500 and 'Missing or invalid DB_DRIVER' not in r_500))\n"
    py = "[py]srv_env = os.environ.copy()\n"
    py = "[py]srv_env\['DB_TARGET'\] = tmp_db\n"
    py = "[py]srv_env\['LOG_PATH'\] = tmp_log\n"
    py = "[py]srv_env\['DB_DRIVER'\] = 'sqlite'\n"
    py = "[py]srv = subprocess.Popen(\[httpd_bin, '18987', '1', cgi_bin\], env=srv_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)\n"
    py = "[py]time.sleep(0.25)\n"
    py = "[py]try:\n"
    py = "[py]    c = http.client.HTTPConnection('127.0.0.1', 18987, timeout=3)\n"
    py = "[py]    c.request('GET', '/health', headers={'X-Request-Id': 'trace-test-123'})\n"
    py = "[py]    rh = c.getresponse()\n"
    py = "[py]    rh_body = rh.read().decode('utf-8')\n"
    py = "[py]    check('epoll fwww_httpd GET /health keep-alive 200 OK + X-Request-Id', (rh.status == 200 and '\"status\":\"ok\"' in rh_body and rh.getheader('X-Frame-Options') == 'DENY' and rh.getheader('X-Request-Id') == 'trace-test-123'))\n"
    py = "[py]    c.request('GET', '/route-tidak-ada', headers={'X-Request-Id': 'trace-err-999'})\n"
    py = "[py]    r404 = c.getresponse()\n"
    py = "[py]    _ = r404.read()\n"
    py = "[py]    log_txt = open(tmp_log, 'r', encoding='utf-8').read() if os.path.exists(tmp_log) else ''\n"
    py = "[py]    check('X-Request-Id trace-err-999 logged to logs/app.log', (r404.status == 404 and 'req_id=trace-err-999' in log_txt))\n"
    py = "[py]    c.request('GET', '/events')\n"
    py = "[py]    rsse = c.getresponse()\n"
    py = "[py]    sse_lines = \[\]\n"
    py = "[py]    for _ in range(4):\n"
    py = "[py]        ln = rsse.fp.readline().decode('utf-8')\n"
    py = "[py]        sse_lines.append(ln)\n"
    py = "[py]        if ln in ('\\n', '\\r\\n', ''): break\n"
    py = "[py]    sse_body = ''.join(sse_lines)\n"
    py = "[py]    check('GET /events emits valid SSE event/data frame', (rsse.status == 200 and 'text/event-stream' in (rsse.getheader('Content-Type') or '') and 'event: ping\\ndata: ok' in sse_body))\n"
    py = "[py]    c.close()\n"
    py = "[py]    c = http.client.HTTPConnection('127.0.0.1', 18987, timeout=3)\n"
    py = "[py]    c.request('GET', '/public/style.css')\n"
    py = "[py]    rs1 = c.getresponse()\n"
    py = "[py]    _ = rs1.read()\n"
    py = "[py]    etag = rs1.getheader('ETag') or ''\n"
    py = "[py]    check('epoll fwww_httpd /public/style.css returns 200 + ETag', (rs1.status == 200 and bool(etag)))\n"
    py = "[py]    c.request('GET', '/public/style.css', headers={'If-None-Match': etag})\n"
    py = "[py]    rs2 = c.getresponse()\n"
    py = "[py]    b2 = rs2.read()\n"
    py = "[py]    check('epoll fwww_httpd If-None-Match returns 304 Not Modified with empty body', (rs2.status == 304 and len(b2) == 0))\n"
    py = "[py]    c.request('GET', '/metrics')\n"
    py = "[py]    rm = c.getresponse()\n"
    py = "[py]    rm_body = rm.read().decode('utf-8')\n"
    py = "[py]    check('epoll fwww_httpd /metrics reports worker counters', (rm.status == 200 and 'fwww_requests_total ' in rm_body and 'fwww_responses_304_total 1' in rm_body))\n"
    py = "[py]    c.close()\n"
    py = "[py]    import socket\n"
    py = "[py]    s413 = socket.create_connection(('127.0.0.1', 18987), timeout=3)\n"
    py = "[py]    s413.sendall(b'POST /users HTTP/1.1\\r\\nHost: localhost\\r\\nContent-Length: 99999999\\r\\n\\r\\n')\n"
    py = "[py]    resp413 = s413.recv(1024).decode('utf-8', 'replace')\n"
    py = "[py]    s413.close()\n"
    py = "[py]    check('epoll fwww_httpd rejects oversized Content-Length with 413', '413 Payload Too Large' in resp413)\n"
    py = "[py]finally:\n"
    py = "[py]    srv.send_signal(signal.SIGTERM)\n"
    py = "[py]    rc = srv.wait(timeout=3)\n"
    py = "[py]    check('epoll fwww_httpd exits cleanly (0) on SIGTERM', rc == 0)\n"
    py = "[py]print('--------------------------------------------')\n"
    py = "[py]print(f'{passed} passed, {failed} failed')\n"
    py = "[py]sys.exit(1 if failed > 0 else 0)\n"

    mut suite_ok: true
    run exec ["python3", "-c", [py], [tmp_cgi], [tmp_db], [tmp_log], [tmp_httpd]] or:
        suite_ok = false
    run exec ["rm", "-f", [tmp_cgi], [tmp_db], [tmp_log], [tmp_httpd]] or skip
    _sess_purged: call session_cleanup(0)
    if not [suite_ok]:
        stop "integration tests failed"

# Benchmark 1,000 sequential keep-alive requests against `fwww_httpd` and check RSS stability.
# @return void
task cmd_bench():
    if "main.chs" does not exist:
        show "\e[31m[ERR]\e[0m Missing `main.chs` in current directory."
        stop "bench failed"
    chant_bin: call resolve_chant_bin()
    if [chant_bin] is empty:
        show "\e[31m[ERR]\e[0m `chant` compiler binary not found."
        stop "bench failed"

    tmp_cgi: "/tmp/chs_fwww_bench.cgi"
    tmp_httpd: "/tmp/chs_fwww_bench_httpd"
    run exec ["rm", "-f", [tmp_cgi], [tmp_httpd]] or skip
    run exec [[chant_bin], "build", "main.chs", "-o", [tmp_cgi]] or:
        stop "bench failed"
    if not (call compile_fwww_httpd("sqlite", [tmp_httpd])):
        run exec ["rm", "-f", [tmp_cgi], [tmp_httpd]] or skip
        stop "bench failed"

    mut py: "import http.client, os, signal, subprocess, sys, time\n"
    py = "[py]httpd_bin, cgi_bin = sys.argv\[1:3\]\n"
    py = "[py]srv = subprocess.Popen(\[httpd_bin, '18988', '1', cgi_bin\], stdout=subprocess.PIPE, stderr=subprocess.PIPE)\n"
    py = "[py]time.sleep(0.2)\n"
    py = "[py]def rss_kb(pid):\n"
    py = "[py]    for ln in open(f'/proc/{pid}/status'):\n"
    py = "[py]        if ln.startswith('VmRSS:'): return int(ln.split()\[1\])\n"
    py = "[py]    return 0\n"
    py = "[py]def run_ep(path, count):\n"
    py = "[py]    c = http.client.HTTPConnection('127.0.0.1', 18988, timeout=5)\n"
    py = "[py]    c.request('GET', path)\n"
    py = "[py]    _ = c.getresponse().read()\n"
    py = "[py]    lats = \[\]\n"
    py = "[py]    t0 = time.perf_counter()\n"
    py = "[py]    for _ in range(count):\n"
    py = "[py]        ts = time.perf_counter()\n"
    py = "[py]        c.request('GET', path)\n"
    py = "[py]        r = c.getresponse()\n"
    py = "[py]        _ = r.read()\n"
    py = "[py]        if r.status != 200: raise RuntimeError(f'bad status {r.status}')\n"
    py = "[py]        lats.append((time.perf_counter() - ts) * 1000.0)\n"
    py = "[py]    dt = time.perf_counter() - t0\n"
    py = "[py]    c.close()\n"
    py = "[py]    lats.sort()\n"
    py = "[py]    avg = sum(lats) / count\n"
    py = "[py]    p50 = lats\[int(count * 0.50)\]\n"
    py = "[py]    p95 = lats\[int(count * 0.95)\]\n"
    py = "[py]    p99 = lats\[int(count * 0.99)\]\n"
    py = "[py]    print(f'\[OK\]  {path}: {count/dt:.0f} req/s | avg={avg:.3f}ms p50={p50:.3f}ms p95={p95:.3f}ms p99={p99:.3f}ms')\n"
    py = "[py]try:\n"
    py = "[py]    rss_idle = rss_kb(srv.pid)\n"
    py = "[py]    run_ep('/public/style.css', 1000)\n"
    py = "[py]    run_ep('/', 200)\n"
    py = "[py]    rss_load = rss_kb(srv.pid)\n"
    py = "[py]    print(f'\[OK\]  VmRSS: idle={rss_idle} KB -> load={rss_load} KB')\n"
    py = "[py]    if rss_load - rss_idle > 512:\n"
    py = "[py]        raise RuntimeError(f'RSS grew unexpectedly: {rss_idle} -> {rss_load} KB')\n"
    py = "[py]finally:\n"
    py = "[py]    srv.send_signal(signal.SIGTERM)\n"
    py = "[py]    rc = srv.wait(timeout=3)\n"
    py = "[py]    if rc != 0: sys.exit(1)\n"

    mut ok: true
    run exec ["python3", "-c", [py], [tmp_httpd], [tmp_cgi]] or:
        ok = false
    run exec ["rm", "-f", [tmp_cgi], [tmp_httpd]] or skip
    if not [ok]:
        stop "bench failed"

# Print the current `chs-fwww` CLI version.
# @return void
task cmd_version():
    show "chs-fwww 1.0.0"

# Resolve the blank skeleton directory from XDG_DATA_HOME, ~/.local/share, or ./template.
# @return TEXT Path to skeleton directory, or "" if not found.
task resolve_skeleton_dir() -> TEXT:
    env "XDG_DATA_HOME" or "" -> [xdg]
    clean_xdg: trim [xdg]
    if [clean_xdg] is not empty:
        cand_xdg: "[clean_xdg]/chs-fwww/skeleton"
        if "[cand_xdg]/main.chs" exists:
            return [cand_xdg]
    env "HOME" or "" -> [home]
    clean_home: trim [home]
    if [clean_home] is not empty:
        cand_home: "[clean_home]/.local/share/chs-fwww/skeleton"
        if "[cand_home]/main.chs" exists:
            return [cand_home]
    if "template/main.chs" exists:
        return "template"
    return ""

# Check whether a CLI flag (such as `--force`) appears in positional arguments 2..4.
# @param  flag  TEXT  Exact flag string to check.
# @return FLAG `true` if present.
task cli_has_flag(flag: TEXT) -> FLAG:
    arg 2 or "" -> [a2]
    arg 3 or "" -> [a3]
    arg 4 or "" -> [a4]
    if [a2] is [flag] or [a3] is [flag] or [a4] is [flag]:
        return true
    return false

# Generate a random 64-character hex `APP_SECRET` using OpenSSL or /dev/urandom.
# @return TEXT 64-char hex secret string.
task cli_generate_secret() -> TEXT:
    capture exec ["openssl", "rand", "-hex", "32"] -> [raw_hex] or:
        return "change-this-to-a-long-random-hex-secret"
    clean: trim [raw_hex]
    if [clean] matches "^[0-9a-fA-F]{32,128}$":
        return [clean]
    return "change-this-to-a-long-random-hex-secret"

# Copy the blank project skeleton into `target_dir` and initialize `.env`.
# Refuses non-empty targets unless `force` is `true`.
# @param  target_dir  TEXT  Destination directory path.
# @param  force       FLAG  Allow populating a non-empty directory.
# @return void
task cli_populate_project(target_dir: TEXT, force: FLAG):
    skel_dir: call resolve_skeleton_dir()
    if [skel_dir] is empty:
        show "\e[31m[ERR]\e[0m Blank skeleton not found. Re-run `install.sh` or run from repo root."
        stop "missing skeleton"

    if [target_dir] exists and not [force]:
        capture exec ["ls", "-A", [target_dir]] -> [existing] or:
            show "\e[31m[ERR]\e[0m Unable to inspect `[target_dir]`."
            stop "new failed"
        if trim [existing] is not empty:
            show "\e[31m[ERR]\e[0m Directory `[target_dir]` is not empty (pass --force to overwrite)."
            stop "non-empty target"

    run exec ["mkdir", "-p", [target_dir]] or:
        show "\e[31m[ERR]\e[0m Failed creating `[target_dir]`."
        stop "mkdir failed"
    run exec ["cp", "-R", "[skel_dir]/.", "[target_dir]/"] or:
        show "\e[31m[ERR]\e[0m Failed copying skeleton into `[target_dir]`."
        stop "copy failed"

    env_path: "[target_dir]/.env"
    ex_path: "[target_dir]/.env.example"
    if [env_path] does not exist and [ex_path] exists:
        read text from [ex_path] -> [ex_txt] or:
            return
        secret: call cli_generate_secret()
        env_txt: replace "change-this-to-a-long-random-hex-secret" with [secret] in [ex_txt]
        write [env_txt] to [env_path] or skip

    show "Created blank chs-fwww project in [target_dir]"
    show ""
    show "Next steps:"
    show "  cd [target_dir]"
    show "  fwww serve --fast"

# Create a new blank `chs-fwww` project in `<dir>`.
# @return void
task cmd_new():
    arg 2 or "" -> [dir_raw]
    target_dir: trim [dir_raw]
    if [target_dir] is empty or [target_dir] starts with "-":
        show "\e[31m[ERR]\e[0m Usage: fwww new <project-dir> [--force]"
        stop "missing project dir"
    force: call cli_has_flag("--force")
    call cli_populate_project([target_dir], [force])

# Initialize a blank `chs-fwww` project in the current working directory.
# @return void
task cmd_init():
    force: call cli_has_flag("--force")
    call cli_populate_project(".", [force])

# Dispatch `make:feature` sub-modes cleanly with shallow nesting ([E005]).
# @return void
task cli_dispatch_make_feature():
    arg 2 or "" -> [domain_arg]
    if [domain_arg] is empty:
        show "\e[31m[ERR]\e[0m Missing domain or --from-schema <table>."
        stop "missing domain"
    if [domain_arg] is "--from-schema":
        arg 3 or "" -> [schema_tbl]
        if [schema_tbl] is empty:
            show "\e[31m[ERR]\e[0m Usage: ./fwww make:feature --from-schema <table>"
            stop "missing table"
        call cmd_make_feature_from_schema([schema_tbl])
        return
    call cmd_make_feature([domain_arg])

# -----------------------------------------------------------------------------
# 7. CLI Dispatcher
# -----------------------------------------------------------------------------

arg 1 or "help" -> [cmd_raw]
cmd: lower [cmd_raw]

if [cmd] is "help" or [cmd] is "--help" or [cmd] is "-h":
    do cmd_help
else:
    if [cmd] is "--version" or [cmd] is "-v":
        do cmd_version
    if [cmd] is "new":
        do cmd_new
    if [cmd] is "init":
        do cmd_init
    if [cmd] is "make:model":
        arg 2 or "" -> [table_arg]
        if [table_arg] is empty:
            show "\e[31m[ERR]\e[0m Missing table name. Usage: ./fwww make:model <table>"
            stop "missing table"
        call cmd_make_model([table_arg])
    if [cmd] is "make:feature":
        do cli_dispatch_make_feature
    if [cmd] is "make:view":
        arg 2 or "" -> [view_arg]
        if [view_arg] is empty:
            show "\e[31m[ERR]\e[0m Missing target. Usage: ./fwww make:view <domain/name>"
            stop "missing view target"
        call cmd_make_view([view_arg])
    if [cmd] is "make:core":
        arg 2 or "" -> [core_arg]
        if [core_arg] is empty:
            show "\e[31m[ERR]\e[0m Missing module name. Usage: ./fwww make:core <name>"
            stop "missing core name"
        call cmd_make_core([core_arg])
    if [cmd] is "migrate":
        do cmd_migrate
    if [cmd] is "migrate:rollback":
        do cmd_migrate_rollback
    if [cmd] is "migrate:status":
        do cmd_migrate_status
    if [cmd] is "db:seed":
        do cmd_db_seed
    if [cmd] is "route:list":
        do cmd_route_list
    if [cmd] is "build":
        do cmd_build
    if [cmd] is "test":
        do cmd_test
    if [cmd] is "bench":
        do cmd_bench
    if [cmd] is "cleanup":
        do cmd_cleanup
    if [cmd] is "watch":
        do cmd_watch
    if [cmd] is "serve":
        do cmd_serve
    if not ([cmd] is "--version" or [cmd] is "-v" or [cmd] is "new" or [cmd] is "init" or [cmd] is "make:model" or [cmd] is "make:feature" or [cmd] is "make:view" or [cmd] is "make:core" or [cmd] is "migrate" or [cmd] is "migrate:rollback" or [cmd] is "migrate:status" or [cmd] is "db:seed" or [cmd] is "route:list" or [cmd] is "build" or [cmd] is "test" or [cmd] is "bench" or [cmd] is "cleanup" or [cmd] is "watch" or [cmd] is "serve"):
        show "\e[31m[ERR]\e[0m Unknown command `[cmd]`. Run `./fwww help` to view available commands."
        stop "unknown command"
