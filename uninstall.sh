#!/usr/bin/env sh
# uninstall.sh - Remove globally installed fwww binary and blank project skeleton
set -eu

PREFIX_DIR="${PREFIX:-$HOME/.local}"
BIN_PATH="$PREFIX_DIR/bin/fwww"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/chs-fwww"

if [ -f "$BIN_PATH" ]; then
    rm -f "$BIN_PATH"
    printf "[OK] Removed %s\n" "$BIN_PATH"
else
    printf "[SKIP] %s not found\n" "$BIN_PATH"
fi

if [ -d "$DATA_DIR" ]; then
    rm -rf "$DATA_DIR"
    printf "[OK] Removed %s\n" "$DATA_DIR"
else
    printf "[SKIP] %s not found\n" "$DATA_DIR"
fi
