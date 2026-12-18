-- Down migration 001: Revert initial users table creation.
DROP TABLE IF EXISTS users;
