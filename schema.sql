-- Default SQLite user schema for chs-fwww.
-- Apply via CLI: ./fwww migrate (or: sqlite3 app.db < schema.sql)
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    email TEXT NOT NULL UNIQUE,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- PostgreSQL notes:
-- Replace `id INTEGER PRIMARY KEY AUTOINCREMENT` with `id SERIAL PRIMARY KEY`
-- and `DEFAULT (datetime('now'))` with `DEFAULT CURRENT_TIMESTAMP`.

-- MySQL / MariaDB notes:
-- Replace `id INTEGER PRIMARY KEY AUTOINCREMENT` with `id INT AUTO_INCREMENT PRIMARY KEY`,
-- `email TEXT NOT NULL UNIQUE` with `email VARCHAR(255) NOT NULL UNIQUE`,
-- and `DEFAULT (datetime('now'))` with `DEFAULT CURRENT_TIMESTAMP`.
