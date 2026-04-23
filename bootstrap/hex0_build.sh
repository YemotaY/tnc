#!/bin/sh
# ============================================================================
# hex0_build.sh — Convert hex0 seed to a binary executable
# ============================================================================
# This script uses ONLY POSIX shell builtins and basic text utilities.
#
# Trust analysis:
#   - 'sed' is a simple text stream editor (POSIX, ~2000 lines of code,
#     trivially auditable, available in every Unix since 1974)
#   - 'printf' is a shell builtin in every POSIX shell
#   - Neither sed nor printf interprets machine code or makes trust
#     decisions about program semantics — they just transform text/bytes
#
# NOTE ON THE C QUESTION:
#   Yes, your shell (bash/dash/sh) and sed are likely compiled from C.
#   But we are NOT trusting them to compile code. We are trusting them
#   to do two trivial operations:
#     1. Strip comment lines from a text file (sed)
#     2. Convert hex character pairs to bytes (printf)
#   These operations are simple enough that ANY tool can do them —
#   you could even do it by hand with a hex editor, or write a
#   hardware ROM programmer. The point is: the hex0 binary is the
#   trust anchor, and you verify IT, not the tools that transcribe it.
#
#   Once hex0 exists, EVERYTHING from that point forward is built by
#   tnC tools only. The C-compiled shell is never in the trust chain
#   for any compiler, assembler, or code generator.
# ============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HEX_FILE="${SCRIPT_DIR}/stage0/hex0_x86-64.hex"
OUTPUT="${1:-${SCRIPT_DIR}/../build/stage0/hex0}"

# Create output directory
mkdir -p "$(dirname "$OUTPUT")"

echo "[hex0] Converting hex seed to binary..."
echo "[hex0] Source: ${HEX_FILE}"
echo "[hex0] Output: ${OUTPUT}"

# Step 1: Strip comments (lines starting with ##) and inline comments
# Step 2: Remove all whitespace, leaving only hex chars
# Step 3: Fold into pairs of characters
# Step 4: Convert each pair to a raw byte using printf
# Extract pure hex stream and convert to bytes
# The trailing 'echo' ensures the last pair gets a newline for 'read'
{
    sed 's/##.*//; s/[[:space:]]//g; /^$/d' "$HEX_FILE" | tr -d '\n'
    echo
} | fold -w 2 | while IFS= read -r byte; do
    [ -z "$byte" ] && continue
    printf "\\x${byte}"
done > "$OUTPUT"

chmod +x "$OUTPUT"

# Verify
SIZE=$(wc -c < "$OUTPUT")
echo "[hex0] Binary size: ${SIZE} bytes"

# Quick sanity check: first 4 bytes should be ELF magic
MAGIC=$(od -A n -t x1 -N 4 "$OUTPUT" | tr -d ' ')
if [ "$MAGIC" = "7f454c46" ]; then
    echo "[hex0] ELF magic: OK"
else
    echo "[hex0] ERROR: Bad ELF magic: ${MAGIC}"
    exit 1
fi

echo "[hex0] Seed binary ready: ${OUTPUT}"
echo ""
echo "To test: echo '48656c6c6f0a' | ${OUTPUT}"
echo "Expected output: Hello"
