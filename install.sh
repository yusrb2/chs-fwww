#!/usr/bin/env sh
# install.sh - Global user-space installer for chs-fwww (no sudo required)
set -eu

PREFIX_DIR="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX_DIR/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/chs-fwww"
SKEL_DIR="$DATA_DIR/skeleton"
REPO_URL="${CHS_FWWW_REPO:-https://github.com/yusrb2/chs-fwww.git}"

find_chant() {
    if [ -n "${CHANT_BIN:-}" ] && [ -x "${CHANT_BIN}" ]; then
        printf "%s" "$CHANT_BIN"
        return 0
    fi
    if command -v chant >/dev/null 2>&1; then
        command -v chant
        return 0
    fi
    if [ -x "$HOME/.local/bin/chant" ]; then
        printf "%s" "$HOME/.local/bin/chant"
        return 0
    fi
    return 1
}

if ! CHANT_CMD="$(find_chant)"; then
    printf "Error: 'chant' compiler not found in PATH.\n" >&2
    printf "Install chant-lang first or set CHANT_BIN=/path/to/chant.\n" >&2
    exit 1
fi

if ! command -v gcc >/dev/null 2>&1 && ! command -v cc >/dev/null 2>&1; then
    printf "Error: C compiler ('gcc' or 'cc') not found.\n" >&2
    printf "Install build tools first (e.g. sudo apt-get install -y gcc libsqlite3-dev).\n" >&2
    exit 1
fi

TMP_DIR=""
cleanup() {
    if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

if [ -f "./cli.chs" ] && [ -d "./template" ]; then
    SRC_DIR="."
else
    if ! command -v git >/dev/null 2>&1; then
        printf "Error: 'git' is required for remote installation.\n" >&2
        exit 1
    fi
    TMP_DIR="$(mktemp -d)"
    printf "Cloning chs-fwww from %s...\n" "$REPO_URL"
    git clone --depth 1 "$REPO_URL" "$TMP_DIR" >/dev/null
    SRC_DIR="$TMP_DIR"
fi

mkdir -p "$BIN_DIR" "$SKEL_DIR"

printf "Building fwww CLI with %s...\n" "$CHANT_CMD"
"$CHANT_CMD" build "$SRC_DIR/cli.chs" -o "$BIN_DIR/fwww"

printf "Installing blank project skeleton to %s...\n" "$SKEL_DIR"
rm -rf "$SKEL_DIR"
mkdir -p "$SKEL_DIR"
cp -R "$SRC_DIR/template/." "$SKEL_DIR/"

printf "[OK] Installed %s\n" "$BIN_DIR/fwww"
printf "[OK] Installed skeleton in %s\n" "$SKEL_DIR"

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        printf "\nAdd %s to your PATH (~/.bashrc, ~/.zshrc, or ~/.profile):\n" "$BIN_DIR"
        printf "  export PATH=\"%s:\$PATH\"\n" "$BIN_DIR"
        ;;
esac
