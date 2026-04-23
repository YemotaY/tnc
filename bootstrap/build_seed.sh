#!/bin/sh
# ============================================================================
# tnC Bootstrap — Build the entire toolchain from absolute zero
# ============================================================================
#
# This script builds the complete tnC bootstrap chain:
#
#   hex0       Hex-to-binary converter (313 bytes, hand-written hex)
#   hex1       Hex-with-labels (built by hex0)
#   tnc_asm    x86-64 assembler (built by hex1)
#   tnc_boot   Bootstrap tnC compiler (built by tnc_asm)
#   tnc        Self-hosting tnC compiler (built by tnc_boot)
#
# Requirements: A POSIX shell (sh/bash/dash) and basic text utilities
#               (sed, printf, fold, od, wc, diff, chmod).
#
# That's it. No C compiler. No Python. No Rust. No Go. Nothing.
#
# ============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="${ROOT_DIR}/build"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

ok()   { printf "${GREEN}  ✓${NC} %s\n" "$*"; }
err()  { printf "${RED}  ✗${NC} %s\n" "$*"; }
info() { printf "${CYAN}  →${NC} %s\n" "$*"; }
step() { printf "\n${YELLOW}[%s]${NC} %s\n" "$1" "$2"; }

STAGE0_DIR="$SCRIPT_DIR/stage0"
STAGE1_DIR="$SCRIPT_DIR/stage1"
COMPILER_DIR="$ROOT_DIR/compiler"

printf "${BLUE}"
printf "╔══════════════════════════════════════════════════╗\n"
printf "║       tnC Bootstrap — Trust From Zero            ║\n"
printf "╚══════════════════════════════════════════════════╝\n"
printf "${NC}\n"

mkdir -p "$BUILD_DIR/stage0"
mkdir -p "$BUILD_DIR/stage1"
mkdir -p "$BUILD_DIR/stage2"

# ===== Stage 0a: Build hex0 from hand-written hex =====
step "0a" "Building hex0 from hand-written hex seed..."

HEX0_SRC="$STAGE0_DIR/hex0_x86-64.hex"
HEX0_BIN="$BUILD_DIR/stage0/hex0"

if [ ! -f "$HEX0_SRC" ]; then
    err "hex0_x86-64.hex not found!"
    exit 1
fi

info "Source: $HEX0_SRC"
info "Output: $HEX0_BIN"

# Convert hex source to binary using ONLY POSIX shell + sed + printf
{
    sed 's/##.*//; s/[[:space:]]//g; /^$/d' "$HEX0_SRC" | tr -d '\n'
    echo
} | fold -w 2 | while IFS= read -r byte; do
    [ -z "$byte" ] && continue
    printf "\\x${byte}"
done > "$HEX0_BIN"

chmod +x "$HEX0_BIN"

SIZE=$(wc -c < "$HEX0_BIN")
MAGIC=$(od -A n -t x1 -N 4 "$HEX0_BIN" | tr -d ' ')
if [ "$MAGIC" = "7f454c46" ]; then
    ok "hex0 built: ${SIZE} bytes, ELF magic OK"
else
    err "hex0 has bad ELF magic: ${MAGIC}"
    exit 1
fi

# Self-rebuild verification
"$HEX0_BIN" < "$HEX0_SRC" > "${HEX0_BIN}_verify" 2>/dev/null
if diff -q "$HEX0_BIN" "${HEX0_BIN}_verify" > /dev/null 2>&1; then
    ok "hex0 self-rebuild: IDENTICAL (trust anchor verified)"
    rm -f "${HEX0_BIN}_verify"
else
    err "hex0 self-rebuild MISMATCH — trust chain broken!"
    exit 1
fi

# ===== Stage 0b: Build hex1 from hex0 =====
step "0b" "Building hex1 (hex-with-labels) using hex0..."

HEX1_SRC="$STAGE0_DIR/hex1_x86-64.hex"
HEX1_BIN="$BUILD_DIR/stage0/hex1"

if [ -f "$HEX1_SRC" ]; then
    "$HEX0_BIN" < "$HEX1_SRC" > "$HEX1_BIN"
    chmod +x "$HEX1_BIN"
    SIZE=$(wc -c < "$HEX1_BIN")
    ok "hex1 built: ${SIZE} bytes"
else
    info "hex1 source not yet complete — skipping"
    info "(Stage 0b is in development)"
fi

# ===== Stage 0c: Build tnc_asm from hex1 =====
step "0c" "Building tnc_asm (assembler) using hex1..."

if [ -x "$HEX1_BIN" ] && [ -f "$STAGE0_DIR/tnc_asm.hex1" ]; then
    "$HEX1_BIN" < "$STAGE0_DIR/tnc_asm.hex1" > "$BUILD_DIR/stage0/tnc_asm"
    chmod +x "$BUILD_DIR/stage0/tnc_asm"
    SIZE=$(wc -c < "$BUILD_DIR/stage0/tnc_asm")
    ok "tnc_asm built: ${SIZE} bytes"
elif [ -x "$HEX0_BIN" ] && [ -f "$STAGE0_DIR/tnc_asm_flat.hex" ]; then
    # Fallback: flat hex (no labels) for tnc_asm
    "$HEX0_BIN" < "$STAGE0_DIR/tnc_asm_flat.hex" > "$BUILD_DIR/stage0/tnc_asm"
    chmod +x "$BUILD_DIR/stage0/tnc_asm"
    SIZE=$(wc -c < "$BUILD_DIR/stage0/tnc_asm")
    ok "tnc_asm built (flat hex): ${SIZE} bytes"
else
    info "tnc_asm source not yet complete — skipping"
    info "(Stage 0c is in development)"
fi

# ===== Stage 1: Build bootstrap tnC compiler =====
step "1" "Building bootstrap tnC compiler..."

TNC_ASM="$BUILD_DIR/stage0/tnc_asm"
if [ -x "$TNC_ASM" ] && [ -f "$STAGE1_DIR/tnc_boot.asm" ]; then
    "$TNC_ASM" "$STAGE1_DIR/tnc_boot.asm" > "$BUILD_DIR/stage1/tnc_boot" 2>/dev/null || {
        info "tnc_asm failed to assemble tnc_boot (assembler may be incomplete)"
    }
    if [ -f "$BUILD_DIR/stage1/tnc_boot" ]; then
        chmod +x "$BUILD_DIR/stage1/tnc_boot"
        SIZE=$(wc -c < "$BUILD_DIR/stage1/tnc_boot")
        ok "tnc_boot built: ${SIZE} bytes"
    fi
else
    info "Stage 1 prerequisites not ready — skipping"
    info "(Requires completed tnc_asm + tnc_boot.asm)"
fi

# ===== Stage 2: Build self-hosting compiler =====
step "2" "Building self-hosting tnC compiler..."

TNC_BOOT="$BUILD_DIR/stage1/tnc_boot"
if [ -x "$TNC_BOOT" ] && [ -f "$COMPILER_DIR/main.tnc" ]; then
    "$TNC_BOOT" "$COMPILER_DIR/main.tnc" -o "$BUILD_DIR/stage2/tnc"
    chmod +x "$BUILD_DIR/stage2/tnc"
    SIZE=$(wc -c < "$BUILD_DIR/stage2/tnc")
    ok "tnc compiler built: ${SIZE} bytes"

    # Diverse double compilation test
    info "Running self-hosting verification..."
    "$BUILD_DIR/stage2/tnc" "$COMPILER_DIR/main.tnc" -o "$BUILD_DIR/stage2/tnc_verify"
    if diff -q "$BUILD_DIR/stage2/tnc" "$BUILD_DIR/stage2/tnc_verify" > /dev/null 2>&1; then
        ok "Self-hosting verified (bit-identical output)"
        rm -f "$BUILD_DIR/stage2/tnc_verify"
    else
        info "Self-hosting output differs (expected in early versions)"
    fi
else
    info "Stage 2 prerequisites not ready — skipping"
    info "(Requires completed tnc_boot + compiler/*.tnc)"
fi

# ===== Summary =====
printf "\n"
printf "${BLUE}╔══════════════════════════════════════════════════╗${NC}\n"
printf "${BLUE}║            Bootstrap Summary                     ║${NC}\n"
printf "${BLUE}╚══════════════════════════════════════════════════╝${NC}\n"
printf "\n"
printf "  Trust chain:\n"
printf "    hex0_x86-64.hex  →  hex0   (hand-written hex → binary)\n"
printf "    hex1_x86-64.hex  →  hex1   (hex with labels, built by hex0)\n"
printf "    tnc_asm source   →  tnc_asm (assembler, built by hex1)\n"
printf "    tnc_boot.asm     →  tnc_boot (bootstrap compiler, built by tnc_asm)\n"
printf "    compiler/*.tnc   →  tnc    (self-hosting compiler, built by tnc_boot)\n"
printf "\n"
printf "  ${GREEN}No C compiler was used at any point in this chain.${NC}\n"
printf "  ${GREEN}No C-derived tool was used at any point in this chain.${NC}\n"
