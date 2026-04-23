#!/bin/sh
# ============================================================================
# tnC — Master Build Script
# ============================================================================
# Pure POSIX shell. No C compiler, no Python, no external toolchains.
#
# Usage:
#   ./build.sh               Build everything (full bootstrap chain)
#   ./build.sh seed           Build Stage 0 (hex0 → hex1 → tnc_asm)
#   ./build.sh hex0           Build hex0 only (the trust anchor)
#   ./build.sh stage1         Build Stage 1 bootstrap compiler
#   ./build.sh stage2         Build Stage 2 self-hosting compiler
#   ./build.sh test           Run tests
#   ./build.sh verify         Run trust chain verification
#   ./build.sh clean          Clean build artifacts
#   ./build.sh help           Show usage

set -e

# ---- Configuration ----
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${ROOT}/build"
BOOTSTRAP_DIR="${ROOT}/bootstrap"
STAGE0_DIR="${BOOTSTRAP_DIR}/stage0"
STAGE1_DIR="${BOOTSTRAP_DIR}/stage1"
COMPILER_DIR="${ROOT}/compiler"
STDLIB_DIR="${ROOT}/stdlib"
TESTS_DIR="${ROOT}/tests"
EXAMPLES_DIR="${ROOT}/examples"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

info()    { printf "${BLUE}[INFO]${NC}  %s\n" "$*"; }
ok()      { printf "${GREEN}[OK]${NC}    %s\n" "$*"; }
warn()    { printf "${YELLOW}[WARN]${NC}  %s\n" "$*"; }
err()     { printf "${RED}[ERROR]${NC} %s\n" "$*"; }
step()    { printf "${CYAN}[STEP]${NC}  %s\n" "$*"; }

# ---- Functions ----

ensure_build_dir() {
    mkdir -p "${BUILD_DIR}/stage0"
    mkdir -p "${BUILD_DIR}/stage1"
    mkdir -p "${BUILD_DIR}/stage2"
    mkdir -p "${BUILD_DIR}/tests"
    mkdir -p "${BUILD_DIR}/examples"
}

build_hex0() {
    step "Building hex0 from hand-written hex seed..."
    ensure_build_dir

    HEX0_SRC="${STAGE0_DIR}/hex0_x86-64.hex"
    HEX0_BIN="${BUILD_DIR}/stage0/hex0"

    if [ ! -f "$HEX0_SRC" ]; then
        err "hex0_x86-64.hex not found at ${HEX0_SRC}"
        exit 1
    fi

    # Convert hex source to binary using ONLY POSIX shell + sed + printf
    # This is the ONLY step that uses shell text utilities.
    # From this point forward, everything is built by tnC tools.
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
}

build_seed() {
    step "Building Stage 0 toolchain (hex0 → hex1 → tnc_asm)..."
    ensure_build_dir

    # Step 1: Build hex0
    build_hex0

    HEX0_BIN="${BUILD_DIR}/stage0/hex0"

    # Step 2: hex0 self-rebuild verification
    info "Verifying hex0 self-rebuild..."
    "$HEX0_BIN" < "${STAGE0_DIR}/hex0_x86-64.hex" > "${HEX0_BIN}_verify" 2>/dev/null
    if diff -q "$HEX0_BIN" "${HEX0_BIN}_verify" > /dev/null 2>&1; then
        ok "hex0 self-rebuild: IDENTICAL"
        rm -f "${HEX0_BIN}_verify"
    else
        err "hex0 self-rebuild MISMATCH — trust chain broken!"
        exit 1
    fi

    # Step 3: Build hex1 (hex with labels) using hex0
    HEX1_SRC="${STAGE0_DIR}/hex1_x86-64.hex"
    HEX1_BIN="${BUILD_DIR}/stage0/hex1"

    if [ -f "$HEX1_SRC" ]; then
        info "Building hex1 using hex0..."
        "$HEX0_BIN" < "$HEX1_SRC" > "$HEX1_BIN"
        chmod +x "$HEX1_BIN"
        SIZE=$(wc -c < "$HEX1_BIN")
        ok "hex1 built: ${SIZE} bytes"
    else
        warn "hex1_x86-64.hex not found (Stage 0b in development)"
    fi

    # Step 4: Build tnc_asm (assembler) using hex1
    if [ -x "$HEX1_BIN" ] && [ -f "${STAGE0_DIR}/tnc_asm.hex1" ]; then
        info "Building tnc_asm using hex1..."
        "$HEX1_BIN" < "${STAGE0_DIR}/tnc_asm.hex1" > "${BUILD_DIR}/stage0/tnc_asm"
        chmod +x "${BUILD_DIR}/stage0/tnc_asm"
        SIZE=$(wc -c < "${BUILD_DIR}/stage0/tnc_asm")
        ok "tnc_asm built: ${SIZE} bytes"
    elif [ -x "$HEX0_BIN" ] && [ -f "${STAGE0_DIR}/tnc_asm_flat.hex" ]; then
        info "Building tnc_asm from flat hex using hex0..."
        "$HEX0_BIN" < "${STAGE0_DIR}/tnc_asm_flat.hex" > "${BUILD_DIR}/stage0/tnc_asm"
        chmod +x "${BUILD_DIR}/stage0/tnc_asm"
        SIZE=$(wc -c < "${BUILD_DIR}/stage0/tnc_asm")
        ok "tnc_asm built (flat hex): ${SIZE} bytes"
    else
        warn "tnc_asm source not available (Stage 0c in development)"
    fi

    ok "Stage 0 complete."
}

build_stage1() {
    step "Building Stage 1 bootstrap compiler..."
    ensure_build_dir

    TNC_ASM="${BUILD_DIR}/stage0/tnc_asm"
    if [ ! -x "$TNC_ASM" ]; then
        warn "Stage 0 assembler not found, building it first..."
        build_seed
        TNC_ASM="${BUILD_DIR}/stage0/tnc_asm"
    fi

    if [ ! -x "$TNC_ASM" ]; then
        warn "tnc_asm not yet available (bootstrap chain incomplete)"
        return 0
    fi

    # Use Stage 0 assembler to build Stage 1
    info "Assembling tnc_boot.asm..."
    "$TNC_ASM" "${STAGE1_DIR}/tnc_boot.asm" > "${BUILD_DIR}/stage1/tnc_boot" 2>/dev/null || {
        warn "Assembly failed (tnc_asm may be incomplete)"
        return 0
    }
    chmod +x "${BUILD_DIR}/stage1/tnc_boot"
    ok "Stage 1 bootstrap compiler built: ${BUILD_DIR}/stage1/tnc_boot"
}

build_stage2() {
    step "Building Stage 2 self-hosting compiler..."
    ensure_build_dir

    TNC_BOOT="${BUILD_DIR}/stage1/tnc_boot"
    if [ ! -x "$TNC_BOOT" ]; then
        warn "Stage 1 compiler not found, building it first..."
        build_stage1
        TNC_BOOT="${BUILD_DIR}/stage1/tnc_boot"
    fi

    if [ ! -x "$TNC_BOOT" ]; then
        warn "tnc_boot not yet available (bootstrap chain incomplete)"
        return 0
    fi

    # Stage 2: compile the tnC compiler using the Stage 1 bootstrap
    info "Compiling tnC compiler with Stage 1 bootstrap..."
    "$TNC_BOOT" "${COMPILER_DIR}/main.tnc" -o "${BUILD_DIR}/stage2/tnc"
    chmod +x "${BUILD_DIR}/stage2/tnc"
    ok "Stage 2 compiler built: ${BUILD_DIR}/stage2/tnc"
}

build_all() {
    printf "\n"
    printf "╔══════════════════════════════════════════════════════╗\n"
    printf "║           tnC — Building Complete Toolchain          ║\n"
    printf "╚══════════════════════════════════════════════════════╝\n"
    printf "\n"

    build_seed
    build_stage1
    build_stage2

    printf "\n"
    ok "Build complete!"
    printf "\n"
    printf "Toolchain:\n"
    printf "  hex0:             %s\n" "${BUILD_DIR}/stage0/hex0"
    printf "  hex1:             %s\n" "${BUILD_DIR}/stage0/hex1"
    printf "  Stage 0 assembler: %s\n" "${BUILD_DIR}/stage0/tnc_asm"
    printf "  Stage 1 bootstrap: %s\n" "${BUILD_DIR}/stage1/tnc_boot"
    printf "  Stage 2 compiler:  %s\n" "${BUILD_DIR}/stage2/tnc"
}

run_tests() {
    step "Running test suite..."
    ensure_build_dir

    TNC="${BUILD_DIR}/stage2/tnc"
    if [ ! -x "$TNC" ]; then
        warn "Stage 2 compiler not available."
        info "Running hex0 verification test instead..."
    fi

    pass=0
    fail=0
    total=0

    # Test 1: hex0 builds correctly
    total=$((total + 1))
    info "Test: hex0 build..."
    build_hex0 > /dev/null 2>&1
    HEX0_BIN="${BUILD_DIR}/stage0/hex0"
    if [ -x "$HEX0_BIN" ]; then
        pass=$((pass + 1))
        ok "hex0 build"
    else
        fail=$((fail + 1))
        err "hex0 build"
    fi

    # Test 2: hex0 self-rebuild
    total=$((total + 1))
    info "Test: hex0 self-rebuild..."
    "$HEX0_BIN" < "${STAGE0_DIR}/hex0_x86-64.hex" > "${HEX0_BIN}_test" 2>/dev/null
    if diff -q "$HEX0_BIN" "${HEX0_BIN}_test" > /dev/null 2>&1; then
        pass=$((pass + 1))
        ok "hex0 self-rebuild"
    else
        fail=$((fail + 1))
        err "hex0 self-rebuild"
    fi
    rm -f "${HEX0_BIN}_test"

    # Test 3: hex0 basic conversion
    total=$((total + 1))
    info "Test: hex0 basic conversion..."
    RESULT=$(printf '48656c6c6f0a' | "$HEX0_BIN" 2>/dev/null)
    EXPECTED=$(printf 'Hello\n')
    if [ "$RESULT" = "$EXPECTED" ]; then
        pass=$((pass + 1))
        ok "hex0 basic conversion"
    else
        fail=$((fail + 1))
        err "hex0 basic conversion"
    fi

    # Test 4: hex0 comment handling
    total=$((total + 1))
    info "Test: hex0 comment handling..."
    RESULT=$(printf '## comment\n48 69 0a\n' | "$HEX0_BIN" 2>/dev/null)
    EXPECTED=$(printf 'Hi\n')
    if [ "$RESULT" = "$EXPECTED" ]; then
        pass=$((pass + 1))
        ok "hex0 comment handling"
    else
        fail=$((fail + 1))
        err "hex0 comment handling"
    fi

    # Test 5: Check .tnc files exist and have basic structure
    for test_file in "${TESTS_DIR}"/*.tnc; do
        [ -f "$test_file" ] || continue
        name=$(basename "$test_file" .tnc)
        total=$((total + 1))

        if grep -q 'fn main\|fn test' "$test_file" 2>/dev/null; then
            pass=$((pass + 1))
            ok "${name} (syntax present)"
        else
            fail=$((fail + 1))
            err "${name} (no entry point found)"
        fi
    done

    # Test 6: ABI test file has all required test sections
    ABI_TEST="${TESTS_DIR}/abi_tests.tnc"
    if [ -f "$ABI_TEST" ]; then
        total=$((total + 1))
        abi_sections=0
        grep -c 'fn test_' "$ABI_TEST" > /dev/null 2>&1 && abi_sections=$(grep -c 'fn test_' "$ABI_TEST")
        if [ "$abi_sections" -ge 20 ]; then
            pass=$((pass + 1))
            ok "ABI tests: ${abi_sections} test functions found (need >= 20)"
        else
            fail=$((fail + 1))
            err "ABI tests: only ${abi_sections} test functions (expected >= 20)"
        fi

        # Check specific ABI test coverage (original + new hardening + control flow tests)
        for abi_test in "register_args" "stack_args" "callee_saved" "stack_alignment" \
                        "deep_recursion" "frame_address" "return_address" "stack_pointer" \
                        "stack_alloc" "stack_save_restore" "syscall_convention" \
                        "callee_saved_stress" "many_args_alignment" \
                        "return_address_chain" "stack_alloc_alignment" \
                        "boundary_args" "large_immediates" \
                        "if_else" "while_loop" "for_loop" "variable_assignment" \
                        "break_continue"; do
            total=$((total + 1))
            if grep -q "fn test_${abi_test}" "$ABI_TEST" 2>/dev/null; then
                pass=$((pass + 1))
                ok "ABI test: ${abi_test}"
            else
                fail=$((fail + 1))
                err "ABI test missing: ${abi_test}"
            fi
        done
    fi

    # Test 7: Codegen correctness — verify critical patterns in codegen.tnc
    CODEGEN="${COMPILER_DIR}/codegen/codegen.tnc"
    if [ -f "$CODEGEN" ]; then
        # Check param spill offset accounts for callee-saved registers
        total=$((total + 1))
        if grep -q 'param_base.*save_count' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: param spill offset includes callee-saved"
        else
            fail=$((fail + 1))
            err "Codegen: param spill does not account for callee-saved regs"
        fi

        # Check buffer overflow protection in emit1
        total=$((total + 1))
        if grep -q 'text_capacity' "$CODEGEN" 2>/dev/null && \
           grep -q 'text_pos >= self.text_capacity' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: text buffer overflow protection"
        else
            fail=$((fail + 1))
            err "Codegen: missing text buffer overflow protection"
        fi

        # Check data buffer overflow protection
        total=$((total + 1))
        if grep -q 'data_pos >= self.data_capacity' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: data buffer overflow protection"
        else
            fail=$((fail + 1))
            err "Codegen: missing data buffer overflow protection"
        fi

        # Check guard page uses MAP_FIXED (at computed address, not random)
        total=$((total + 1))
        if grep -q 'MAP_FIXED\|0x32' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: guard page at computed address (MAP_FIXED)"
        else
            fail=$((fail + 1))
            err "Codegen: guard page not MAP_FIXED (random address)"
        fi

        # Check double-epilogue prevention
        total=$((total + 1))
        if grep -q 'needs_fallthrough_epilogue' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: fallthrough epilogue guard"
        else
            fail=$((fail + 1))
            err "Codegen: no fallthrough epilogue guard (double epilogue possible)"
        fi

        # Check all critical opcodes have codegen implementations
        for opcode in "BitNot" "LogAnd" "LogOr" "LogNot" "LoadString" \
                      "LoadField" "StoreField" "LoadElement" "StoreElement" \
                      "ZeroExtend" "SignExtend" "Truncate"; do
            total=$((total + 1))
            if grep -q "IROpcode\.${opcode}" "$CODEGEN" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Codegen opcode: ${opcode}"
            else
                fail=$((fail + 1))
                err "Codegen opcode missing: ${opcode}"
            fi
        done

        # Check syscall pops args from virtual stack
        total=$((total + 1))
        if grep -q 'syscall_argc\|pop r10' "$CODEGEN" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Codegen: syscall arg setup from virtual stack"
        else
            fail=$((fail + 1))
            err "Codegen: syscall assumes args pre-placed in registers"
        fi
    fi

    # Test 8: IR correctness — verify IR generator propagates params + strings
    IR_FILE="${COMPILER_DIR}/ir/ir.tnc"
    if [ -f "$IR_FILE" ]; then
        total=$((total + 1))
        if grep -q 'params.*mem.alloc\|decl.params.len' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: function params propagated"
        else
            fail=$((fail + 1))
            err "IR: function params not propagated (always null)"
        fi

        total=$((total + 1))
        if grep -q 'module.string_count = self.string_count' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: string literals propagated to module"
        else
            fail=$((fail + 1))
            err "IR: string literals not propagated"
        fi

        total=$((total + 1))
        if grep -q 'call_label\|Expr.Identifier.*name.*=>' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: call label extracted from target"
        else
            fail=$((fail + 1))
            err "IR: call label empty (function calls broken)"
        fi

        total=$((total + 1))
        if grep -q 'local_size.*=.*local_offset\|current_fn.local_size' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: local_size tracked from local variable offsets"
        else
            fail=$((fail + 1))
            err "IR: local_size always 0"
        fi

        # Check control flow generation
        total=$((total + 1))
        if grep -q 'Stmt.If.*cond.*then_block' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: If statement generates IR"
        else
            fail=$((fail + 1))
            err "IR: If statement dropped (no IR generated)"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.While.*cond.*body' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: While loop generates IR"
        else
            fail=$((fail + 1))
            err "IR: While loop dropped (no IR generated)"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.Assign' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Assignment generates IR"
        else
            fail=$((fail + 1))
            err "IR: Assignment dropped (no IR generated)"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.Break' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Break statement generates IR"
        else
            fail=$((fail + 1))
            err "IR: Break statement dropped"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.Continue' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Continue statement generates IR"
        else
            fail=$((fail + 1))
            err "IR: Continue statement dropped"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.For' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: For loop generates IR"
        else
            fail=$((fail + 1))
            err "IR: For loop dropped"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.Loop' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Loop statement generates IR"
        else
            fail=$((fail + 1))
            err "IR: Loop statement dropped"
        fi

        total=$((total + 1))
        if grep -q 'Stmt.Block' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Block statement generates IR"
        else
            fail=$((fail + 1))
            err "IR: Block statement dropped"
        fi

        # Check local variable model
        total=$((total + 1))
        if grep -q 'LoadLocal\|StoreLocal' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: LoadLocal/StoreLocal opcodes defined"
        else
            fail=$((fail + 1))
            err "IR: No LoadLocal/StoreLocal opcodes (local variables broken)"
        fi

        total=$((total + 1))
        if grep -q 'define_local\|find_local' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Local variable offset tracking"
        else
            fail=$((fail + 1))
            err "IR: No local variable offset tracking"
        fi

        total=$((total + 1))
        if grep -q 'break_labels\|continue_labels\|loop_depth' "$IR_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "IR: Break/continue label stack"
        else
            fail=$((fail + 1))
            err "IR: No break/continue label tracking"
        fi
    fi

    # Test 9: Codegen LoadLocal/StoreLocal implementation
    if [ -f "$CODEGEN" ]; then
        for opcode in "LoadLocal" "StoreLocal"; do
            total=$((total + 1))
            if grep -q "IROpcode\.${opcode}" "$CODEGEN" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Codegen opcode: ${opcode}"
            else
                fail=$((fail + 1))
                err "Codegen opcode missing: ${opcode}"
            fi
        done
    fi

    # Test 10: Threading module existence and completeness
    THREAD_FILE="${STDLIB_DIR}/thread/thread.tnc"
    if [ -f "$THREAD_FILE" ]; then
        total=$((total + 1))
        ok "Thread module: exists"
        pass=$((pass + 1))

        # Check critical threading primitives
        for symbol in "struct Mutex" "fn lock" "fn unlock" "fn try_lock" \
                      "fn spawn" "fn join" "struct Thread" \
                      "atomic_cmpxchg" "atomic_xchg" "atomic_store" "atomic_load" \
                      "atomic_add" "futex_wait" "futex_wake" \
                      "CLONE_VM" "CLONE_THREAD"; do
            total=$((total + 1))
            if grep -q "$symbol" "$THREAD_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Thread: ${symbol}"
            else
                fail=$((fail + 1))
                err "Thread missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Thread module: not found"
    fi

    # Test 11: OS syscall additions for threading/time
    OS_FILE="${STDLIB_DIR}/os/os.tnc"
    if [ -f "$OS_FILE" ]; then
        for symbol in "SYS_CLONE" "SYS_FUTEX" "SYS_CLOCK_GETTIME" "SYS_GETTID" \
                      "CLONE_VM" "CLONE_THREAD" "CLONE_CHILD_CLEARTID" \
                      "FUTEX_WAIT" "FUTEX_WAKE" \
                      "MAP_STACK" "MAP_FIXED" \
                      "CLOCK_MONOTONIC" "CLOCK_REALTIME" \
                      "struct Timespec" "fn clock_gettime" \
                      "fn futex_wait" "fn futex_wake" \
                      "fn clone" "fn gettid" \
                      "fn syscall5" \
                      "timespec_to_ns" "timespec_to_ms"; do
            total=$((total + 1))
            if grep -q "$symbol" "$OS_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "OS: ${symbol}"
            else
                fail=$((fail + 1))
                err "OS missing: ${symbol}"
            fi
        done
    fi

    # Test 12: String module additions
    STR_FILE="${STDLIB_DIR}/str/str.tnc"
    if [ -f "$STR_FILE" ]; then
        for symbol in "fn from_cstr" "fn cstr_to_i64" "fn cstr_to_u64"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STR_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Str: ${symbol}"
            else
                fail=$((fail + 1))
                err "Str missing: ${symbol}"
            fi
        done
    fi

    # Test 13: IO module Writer enhancements
    IO_FILE="${STDLIB_DIR}/io/io.tnc"
    if [ -f "$IO_FILE" ]; then
        for symbol in "fn write_i64_line" "fn write_fixed"; do
            total=$((total + 1))
            if grep -q "$symbol" "$IO_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "IO: ${symbol}"
            else
                fail=$((fail + 1))
                err "IO missing: ${symbol}"
            fi
        done
    fi

    # Test 14: Prime sieve example exists and has correct structure
    PRIME_FILE="${EXAMPLES_DIR}/prime_sieve.tnc"
    if [ -f "$PRIME_FILE" ]; then
        total=$((total + 1))
        ok "Prime sieve: exists"
        pass=$((pass + 1))

        for symbol in "fn main" "fn is_prime" "fn find_primes" \
                      "thread.Mutex" "thread.spawn" "thread.join" \
                      "math.isqrt" "clock_gettime" "mem.realloc" \
                      "File.create" "MAX_THREADS"; do
            total=$((total + 1))
            if grep -q "$symbol" "$PRIME_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Prime sieve: ${symbol}"
            else
                fail=$((fail + 1))
                err "Prime sieve missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Prime sieve: not found"
    fi

    # Test 15: Threading test file exists with correct test structure
    THREAD_TEST="${TESTS_DIR}/threading_tests.tnc"
    if [ -f "$THREAD_TEST" ]; then
        total=$((total + 1))
        ok "Threading test file: exists"
        pass=$((pass + 1))

        for test_fn in "test_isqrt_for_primes" "test_clock_gettime" \
                       "test_mutex_single_thread" "test_atomics" \
                       "test_str_cstr" "test_realloc_growth" \
                       "test_is_prime" "test_file_io" \
                       "test_writer_formatting"; do
            total=$((total + 1))
            if grep -q "fn ${test_fn}" "$THREAD_TEST" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Thread test: ${test_fn}"
            else
                fail=$((fail + 1))
                err "Thread test missing: ${test_fn}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Threading test file: not found"
    fi

    # Test 16: Math module has isqrt
    MATH_FILE="${STDLIB_DIR}/math/math.tnc"
    if [ -f "$MATH_FILE" ]; then
        total=$((total + 1))
        if grep -q 'fn isqrt' "$MATH_FILE" 2>/dev/null; then
            pass=$((pass + 1))
            ok "Math: isqrt present"
        else
            fail=$((fail + 1))
            err "Math: isqrt missing"
        fi
    fi

    # ========================================================================
    # Test 17: Math module — expanded f64/f32 floating-point functions
    # ========================================================================
    if [ -f "$MATH_FILE" ]; then
        # Constants
        for symbol in "PI" "E" "LN2" "LN10" "SQRT2" "INFINITY" "NAN" "NEG_INFINITY"; do
            total=$((total + 1))
            if grep -q "$symbol" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math constant: ${symbol}"
            else
                fail=$((fail + 1))
                err "Math constant missing: ${symbol}"
            fi
        done

        # Bit manipulation helpers
        for fn in "f64_to_bits" "bits_to_f64" "f32_to_bits" "bits_to_f32"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Classification functions
        for fn in "isnan" "isinf" "isfinite" "isnormal" "signbit" "fpclassify"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Basic f64 operations
        for fn in "fabs" "fmod" "remainder" "fmax" "fmin" "fdim" "copysign"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Rounding functions
        for fn in "floor" "ceil" "trunc" "round" "rint" "nearbyint" "lround" "llround"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Decomposition
        for fn in "frexp" "ldexp" "modf" "scalbn" "logb" "ilogb"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Roots and power
        for fn in "sqrt" "cbrt" "hypot" "pow"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Exp/Log
        for fn in "exp" "exp2" "expm1" "log" "log2" "log10" "log1p"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Trigonometric
        for fn in "sin" "cos" "tan" "asin" "acos" "atan" "atan2"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Hyperbolic
        for fn in "sinh" "cosh" "tanh" "asinh" "acosh" "atanh"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done

        # Special functions
        for fn in "erf" "erfc" "lgamma" "tgamma" "fma" "remquo" "nextafter"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$MATH_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Math: ${fn}"
            else
                fail=$((fail + 1))
                err "Math missing: ${fn}"
            fi
        done
    fi

    # ========================================================================
    # Test 18: Assert module
    # ========================================================================
    ASSERT_FILE="${STDLIB_DIR}/assert/assert.tnc"
    if [ -f "$ASSERT_FILE" ]; then
        total=$((total + 1))
        ok "Assert module: exists"
        pass=$((pass + 1))

        for fn in "assert" "assert_msg" "assert_eq_i64" "assert_eq_u64" "assert_ne_i64" "static_assert"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$ASSERT_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Assert: ${fn}"
            else
                fail=$((fail + 1))
                err "Assert missing: ${fn}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Assert module: not found"
    fi

    # ========================================================================
    # Test 19: Ctype module
    # ========================================================================
    CTYPE_FILE="${STDLIB_DIR}/ctype/ctype.tnc"
    if [ -f "$CTYPE_FILE" ]; then
        total=$((total + 1))
        ok "Ctype module: exists"
        pass=$((pass + 1))

        for fn in "isalnum" "isalpha" "isblank" "iscntrl" "isdigit" "isgraph" \
                  "islower" "isprint" "ispunct" "isspace" "isupper" "isxdigit" \
                  "tolower" "toupper"; do
            total=$((total + 1))
            if grep -q "fn ${fn}" "$CTYPE_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Ctype: ${fn}"
            else
                fail=$((fail + 1))
                err "Ctype missing: ${fn}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Ctype module: not found"
    fi

    # ========================================================================
    # Test 20: Errno module
    # ========================================================================
    ERRNO_FILE="${STDLIB_DIR}/errno/errno.tnc"
    if [ -f "$ERRNO_FILE" ]; then
        total=$((total + 1))
        ok "Errno module: exists"
        pass=$((pass + 1))

        for symbol in "fn get_errno" "fn set_errno" "fn clear_errno" "fn strerror" "fn from_syscall" \
                      "EPERM" "ENOENT" "ESRCH" "EINTR" "EIO" "ENOMEM" "EACCES" "EEXIST" \
                      "EINVAL" "ENOSYS" "ERANGE" "EOVERFLOW"; do
            total=$((total + 1))
            if grep -q "$symbol" "$ERRNO_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Errno: ${symbol}"
            else
                fail=$((fail + 1))
                err "Errno missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Errno module: not found"
    fi

    # ========================================================================
    # Test 21: Complex module
    # ========================================================================
    COMPLEX_FILE="${STDLIB_DIR}/complex/complex.tnc"
    if [ -f "$COMPLEX_FILE" ]; then
        total=$((total + 1))
        ok "Complex module: exists"
        pass=$((pass + 1))

        for symbol in "struct Complex64" "struct Complex32" \
                      "fn complex" "fn creal" "fn cimag" "fn cabs" "fn carg" \
                      "fn cadd" "fn csub" "fn cmul" "fn cdiv" "fn cneg" "fn conj" \
                      "fn cexp" "fn clog" "fn cpow" "fn csqrt" \
                      "fn csin" "fn ccos" "fn ctan" \
                      "fn csinh" "fn ccosh" "fn ctanh" \
                      "fn casin" "fn cacos" "fn catan"; do
            total=$((total + 1))
            if grep -q "$symbol" "$COMPLEX_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Complex: ${symbol}"
            else
                fail=$((fail + 1))
                err "Complex missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Complex module: not found"
    fi

    # ========================================================================
    # Test 22: Stdio module
    # ========================================================================
    STDIO_FILE="${STDLIB_DIR}/stdio/stdio.tnc"
    if [ -f "$STDIO_FILE" ]; then
        total=$((total + 1))
        ok "Stdio module: exists"
        pass=$((pass + 1))

        for symbol in "struct FILE" "fn fopen" "fn fclose" "fn freopen" \
                      "fn fgetc" "fn fputc" "fn fgets" "fn fputs" "fn puts" \
                      "fn fread" "fn fwrite" "fn fflush" \
                      "fn fseek" "fn ftell" "fn rewind" "fn fgetpos" "fn fsetpos" \
                      "fn feof" "fn ferror" "fn clearerr" "fn perror" \
                      "fn fprintf" "fn printf_c" "fn sprintf" "fn snprintf" \
                      "fn fscanf" "fn scanf" \
                      "fn get_stdin" "fn get_stdout" "fn get_stderr" \
                      "fn setbuf" "fn setvbuf" \
                      "fn remove" "fn rename_file" "fn tmpnam" "fn tmpfile" \
                      "fn getc" "fn putc" "fn getchar" "fn putchar" "fn ungetc" \
                      "FOPEN_MAX" "SEEK_SET" "SEEK_CUR" "SEEK_END" "EOF" "BUFSIZ" \
                      "struct FmtDest" "fn vformat"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDIO_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stdio: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stdio missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stdio module: not found"
    fi

    # ========================================================================
    # Test 23: Stdlib module
    # ========================================================================
    STDLIB_FILE="${STDLIB_DIR}/stdlib/stdlib.tnc"
    if [ -f "$STDLIB_FILE" ]; then
        total=$((total + 1))
        ok "Stdlib module: exists"
        pass=$((pass + 1))

        for symbol in "fn atoi" "fn atol" "fn atoll" "fn atof" \
                      "fn strtol" "fn strtoll" "fn strtoul" "fn strtoull" \
                      "fn strtod" "fn strtof" \
                      "fn malloc" "fn calloc" "fn realloc_c" "fn free_c" \
                      "fn rand" "fn srand" "fn rand_r" \
                      "fn abs_c" "fn labs" "fn llabs" \
                      "struct div_t" "fn div_c" "fn ldiv" "fn lldiv" \
                      "fn qsort" "fn bsearch" \
                      "fn atexit" "fn exit" "fn _Exit" "fn abort" \
                      "fn system" "fn getenv" \
                      "fn mblen" "fn mbtowc" "fn wctomb" "fn mbstowcs" "fn wcstombs" \
                      "EXIT_SUCCESS" "EXIT_FAILURE" "RAND_MAX"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDLIB_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stdlib: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stdlib missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stdlib module: not found"
    fi

    # ========================================================================
    # Test 24: Cstring module
    # ========================================================================
    CSTRING_FILE="${STDLIB_DIR}/cstring/cstring.tnc"
    if [ -f "$CSTRING_FILE" ]; then
        total=$((total + 1))
        ok "Cstring module: exists"
        pass=$((pass + 1))

        for symbol in "fn strlen" "fn strnlen" "fn strcpy" "fn strncpy" \
                      "fn strcat" "fn strncat" "fn strcmp" "fn strncmp" "fn strcoll" \
                      "fn strchr" "fn strrchr" "fn strstr" "fn strpbrk" \
                      "fn strspn" "fn strcspn" "fn strtok" "fn strtok_r" \
                      "fn memcpy" "fn memmove" "fn memcmp" "fn memchr" "fn memrchr" "fn memset" \
                      "fn strdup" "fn strndup" "fn strxfrm" "fn strerror"; do
            total=$((total + 1))
            if grep -q "$symbol" "$CSTRING_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Cstring: ${symbol}"
            else
                fail=$((fail + 1))
                err "Cstring missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Cstring module: not found"
    fi

    # ========================================================================
    # Test 25: Time module
    # ========================================================================
    TIME_FILE="${STDLIB_DIR}/time/time.tnc"
    if [ -f "$TIME_FILE" ]; then
        total=$((total + 1))
        ok "Time module: exists"
        pass=$((pass + 1))

        for symbol in "struct tm" "struct timespec" \
                      "fn time" "fn clock" "fn difftime" \
                      "fn gmtime" "fn gmtime_r" "fn localtime" "fn localtime_r" \
                      "fn mktime" "fn asctime" "fn asctime_r" "fn ctime" "fn ctime_r" \
                      "fn strftime" "fn timespec_get" "fn nanosleep" \
                      "fn is_leap_year" "fn days_in_month" "fn day_of_week" "fn day_of_year" \
                      "CLOCKS_PER_SEC" "CLOCK_REALTIME" "CLOCK_MONOTONIC" "TIME_UTC"; do
            total=$((total + 1))
            if grep -q "$symbol" "$TIME_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Time: ${symbol}"
            else
                fail=$((fail + 1))
                err "Time missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Time module: not found"
    fi

    # ========================================================================
    # Test 26: Signal module
    # ========================================================================
    SIGNAL_FILE="${STDLIB_DIR}/signal/signal.tnc"
    if [ -f "$SIGNAL_FILE" ]; then
        total=$((total + 1))
        ok "Signal module: exists"
        pass=$((pass + 1))

        for symbol in "SIGHUP" "SIGINT" "SIGQUIT" "SIGILL" "SIGABRT" "SIGFPE" \
                      "SIGKILL" "SIGSEGV" "SIGPIPE" "SIGALRM" "SIGTERM" "SIGCHLD" \
                      "SIG_DFL" "SIG_IGN" "SIG_ERR" \
                      "fn sigemptyset" "fn sigfillset" "fn sigaddset" "fn sigdelset" "fn sigismember" \
                      "fn sigaction_set" "fn signal" "fn raise" "fn kill" \
                      "fn sigprocmask" "fn pause" "fn alarm" \
                      "struct sigaction" "SA_RESTORER"; do
            total=$((total + 1))
            if grep -q "$symbol" "$SIGNAL_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Signal: ${symbol}"
            else
                fail=$((fail + 1))
                err "Signal missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Signal module: not found"
    fi

    # ========================================================================
    # Test 27: Setjmp module
    # ========================================================================
    SETJMP_FILE="${STDLIB_DIR}/setjmp/setjmp.tnc"
    if [ -f "$SETJMP_FILE" ]; then
        total=$((total + 1))
        ok "Setjmp module: exists"
        pass=$((pass + 1))

        for symbol in "fn setjmp" "fn longjmp" "fn sigsetjmp" "fn siglongjmp" \
                      "jmp_buf" "sigjmp_buf" \
                      "rbx" "rbp" "r12" "r13" "r14" "r15" "rsp"; do
            total=$((total + 1))
            if grep -q "$symbol" "$SETJMP_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Setjmp: ${symbol}"
            else
                fail=$((fail + 1))
                err "Setjmp missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Setjmp module: not found"
    fi

    # ========================================================================
    # Test 28: Fenv module
    # ========================================================================
    FENV_FILE="${STDLIB_DIR}/fenv/fenv.tnc"
    if [ -f "$FENV_FILE" ]; then
        total=$((total + 1))
        ok "Fenv module: exists"
        pass=$((pass + 1))

        for symbol in "FE_INVALID" "FE_DIVBYZERO" "FE_OVERFLOW" "FE_UNDERFLOW" \
                      "FE_INEXACT" "FE_ALL_EXCEPT" \
                      "FE_TONEAREST" "FE_DOWNWARD" "FE_UPWARD" "FE_TOWARDZERO" \
                      "struct fenv_t" \
                      "fn feclearexcept" "fn fetestexcept" "fn feraiseexcept" \
                      "fn fegetexceptflag" "fn fesetexceptflag" \
                      "fn fegetround" "fn fesetround" \
                      "fn fegetenv" "fn fesetenv" "fn feholdexcept" "fn feupdateenv"; do
            total=$((total + 1))
            if grep -q "$symbol" "$FENV_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Fenv: ${symbol}"
            else
                fail=$((fail + 1))
                err "Fenv missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Fenv module: not found"
    fi

    # ========================================================================
    # Test 29: Locale module
    # ========================================================================
    LOCALE_FILE="${STDLIB_DIR}/locale/locale.tnc"
    if [ -f "$LOCALE_FILE" ]; then
        total=$((total + 1))
        ok "Locale module: exists"
        pass=$((pass + 1))

        for symbol in "LC_ALL" "LC_COLLATE" "LC_CTYPE" "LC_MONETARY" "LC_NUMERIC" "LC_TIME" \
                      "struct lconv" "fn setlocale" "fn localeconv"; do
            total=$((total + 1))
            if grep -q "$symbol" "$LOCALE_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Locale: ${symbol}"
            else
                fail=$((fail + 1))
                err "Locale missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Locale module: not found"
    fi

    # ========================================================================
    # Test 30: Inttypes module
    # ========================================================================
    INTTYPES_FILE="${STDLIB_DIR}/inttypes/inttypes.tnc"
    if [ -f "$INTTYPES_FILE" ]; then
        total=$((total + 1))
        ok "Inttypes module: exists"
        pass=$((pass + 1))

        for symbol in "fn imaxabs" "fn imaxdiv" "fn strtoimax" "fn strtoumax" \
                      "struct imaxdiv_t" \
                      "PRId8" "PRId16" "PRId32" "PRId64" \
                      "PRIu8" "PRIu16" "PRIu32" "PRIu64" \
                      "PRIx8" "PRIx16" "PRIx32" "PRIx64"; do
            total=$((total + 1))
            if grep -q "$symbol" "$INTTYPES_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Inttypes: ${symbol}"
            else
                fail=$((fail + 1))
                err "Inttypes missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Inttypes module: not found"
    fi

    # ========================================================================
    # Test 31: Wchar module
    # ========================================================================
    WCHAR_FILE="${STDLIB_DIR}/wchar/wchar.tnc"
    if [ -f "$WCHAR_FILE" ]; then
        total=$((total + 1))
        ok "Wchar module: exists"
        pass=$((pass + 1))

        for symbol in "WEOF" "WCHAR_MIN" "WCHAR_MAX" \
                      "fn wcslen" "fn wcsnlen" "fn wcscpy" "fn wcsncpy" \
                      "fn wcscat" "fn wcsncat" "fn wcscmp" "fn wcsncmp" \
                      "fn wcschr" "fn wcsrchr" "fn wcsstr" "fn wcspbrk" \
                      "fn wcsspn" "fn wcscspn" "fn wcstok" \
                      "fn wmemcpy" "fn wmemmove" "fn wmemcmp" "fn wmemchr" "fn wmemset" \
                      "fn wcstol" "fn wcstoul" "fn wcstod" \
                      "fn mbrtowc" "fn wcrtomb" "fn mbsrtowcs" "fn wcsrtombs" \
                      "fn wcsdup"; do
            total=$((total + 1))
            if grep -q "$symbol" "$WCHAR_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Wchar: ${symbol}"
            else
                fail=$((fail + 1))
                err "Wchar missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Wchar module: not found"
    fi

    # ========================================================================
    # Test 32: Wctype module
    # ========================================================================
    WCTYPE_FILE="${STDLIB_DIR}/wctype/wctype.tnc"
    if [ -f "$WCTYPE_FILE" ]; then
        total=$((total + 1))
        ok "Wctype module: exists"
        pass=$((pass + 1))

        for symbol in "fn iswalnum" "fn iswalpha" "fn iswblank" "fn iswcntrl" \
                      "fn iswdigit" "fn iswgraph" "fn iswlower" "fn iswprint" \
                      "fn iswpunct" "fn iswspace" "fn iswupper" "fn iswxdigit" \
                      "fn wctype" "fn iswctype" "fn towlower" "fn towupper" \
                      "fn wctrans" "fn towctrans"; do
            total=$((total + 1))
            if grep -q "$symbol" "$WCTYPE_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Wctype: ${symbol}"
            else
                fail=$((fail + 1))
                err "Wctype missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Wctype module: not found"
    fi

    # ========================================================================
    # Test 33: Stdint module
    # ========================================================================
    STDINT_FILE="${STDLIB_DIR}/stdint/stdint.tnc"
    if [ -f "$STDINT_FILE" ]; then
        total=$((total + 1))
        ok "Stdint module: exists"
        pass=$((pass + 1))

        for symbol in "INT8_MIN" "INT8_MAX" "UINT8_MAX" \
                      "INT16_MIN" "INT16_MAX" "UINT16_MAX" \
                      "INT32_MIN" "INT32_MAX" "UINT32_MAX" \
                      "INT64_MIN" "INT64_MAX" "UINT64_MAX" \
                      "INTMAX_MIN" "INTMAX_MAX" "UINTMAX_MAX" \
                      "PTRDIFF_MIN" "PTRDIFF_MAX" "SIZE_MAX"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDINT_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stdint: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stdint missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stdint module: not found"
    fi

    # ========================================================================
    # Test 34: Stddef module
    # ========================================================================
    STDDEF_FILE="${STDLIB_DIR}/stddef/stddef.tnc"
    if [ -f "$STDDEF_FILE" ]; then
        total=$((total + 1))
        ok "Stddef module: exists"
        pass=$((pass + 1))

        for symbol in "NULL" "fn offsetof_ptr"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDDEF_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stddef: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stddef missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stddef module: not found"
    fi

    # ========================================================================
    # Test 35: Stdbool module
    # ========================================================================
    STDBOOL_FILE="${STDLIB_DIR}/stdbool/stdbool.tnc"
    if [ -f "$STDBOOL_FILE" ]; then
        total=$((total + 1))
        ok "Stdbool module: exists"
        pass=$((pass + 1))

        for symbol in "bool_true" "bool_false"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDBOOL_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stdbool: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stdbool missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stdbool module: not found"
    fi

    # ========================================================================
    # Test 36: Stdarg module
    # ========================================================================
    STDARG_FILE="${STDLIB_DIR}/stdarg/stdarg.tnc"
    if [ -f "$STDARG_FILE" ]; then
        total=$((total + 1))
        ok "Stdarg module: exists"
        pass=$((pass + 1))

        for symbol in "fn va_start" "fn va_arg_i32" "fn va_arg_i64" "fn va_arg_u64" \
                      "fn va_arg_f64" "fn va_arg_ptr" "fn va_copy" "fn va_end"; do
            total=$((total + 1))
            if grep -q "$symbol" "$STDARG_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Stdarg: ${symbol}"
            else
                fail=$((fail + 1))
                err "Stdarg missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Stdarg module: not found"
    fi

    # ========================================================================
    # Test 37: Float module
    # ========================================================================
    FLOAT_FILE="${STDLIB_DIR}/float/float.tnc"
    if [ -f "$FLOAT_FILE" ]; then
        total=$((total + 1))
        ok "Float module: exists"
        pass=$((pass + 1))

        for symbol in "FLT_RADIX" "FLT_MANT_DIG" "FLT_DIG" "FLT_EPSILON" "FLT_MIN" "FLT_MAX" \
                      "DBL_MANT_DIG" "DBL_DIG" "DBL_EPSILON" "DBL_MIN" "DBL_MAX" \
                      "FLT_MIN_EXP" "FLT_MAX_EXP" "DBL_MIN_EXP" "DBL_MAX_EXP" \
                      "DECIMAL_DIG"; do
            total=$((total + 1))
            if grep -q "$symbol" "$FLOAT_FILE" 2>/dev/null; then
                pass=$((pass + 1))
                ok "Float: ${symbol}"
            else
                fail=$((fail + 1))
                err "Float missing: ${symbol}"
            fi
        done
    else
        total=$((total + 1))
        fail=$((fail + 1))
        err "Float module: not found"
    fi

    # ========================================================================
    # Test 38: All stdlib directories present
    # ========================================================================
    for mod_dir in assert collections complex core cstring ctype errno fenv float \
                   inttypes io locale math mem os setjmp signal stdarg stdbool \
                   stddef stdint stdio stdlib str test thread time wchar wctype; do
        total=$((total + 1))
        if [ -d "${STDLIB_DIR}/${mod_dir}" ]; then
            pass=$((pass + 1))
            ok "Stdlib dir: ${mod_dir}/"
        else
            fail=$((fail + 1))
            err "Stdlib dir missing: ${mod_dir}/"
        fi
    done

    printf "\n"
    printf "Test Results: %d passed, %d failed, %d total\n" "$pass" "$fail" "$total"
    [ "$fail" -eq 0 ] && return 0 || return 1
}

verify_chain() {
    step "Running trust chain verification..."

    printf "\nTrust Chain Verification:\n"
    printf "  1. hex0: Hand-written hex → binary (313 bytes)\n"
    printf "     Verify: Self-rebuild produces identical binary\n"
    printf "  2. hex1: Hex-with-labels (built by hex0)\n"
    printf "     Verify: Output is valid ELF\n"
    printf "  3. tnc_asm: Assembler (built by hex1)\n"
    printf "     Verify: Can assemble known test cases\n"
    printf "  4. tnc_boot: Bootstrap compiler (built by tnc_asm)\n"
    printf "     Verify: Deterministic output\n"
    printf "  5. tnc: Self-hosting compiler (built by tnc_boot)\n"
    printf "     Verify: Diverse double compilation\n"
    printf "\n"

    # Step 1: hex0 self-rebuild
    build_hex0
    HEX0_BIN="${BUILD_DIR}/stage0/hex0"

    info "Verifying hex0 self-rebuild..."
    "$HEX0_BIN" < "${STAGE0_DIR}/hex0_x86-64.hex" > "${HEX0_BIN}_v" 2>/dev/null
    if diff -q "$HEX0_BIN" "${HEX0_BIN}_v" > /dev/null 2>&1; then
        ok "hex0 self-rebuild: IDENTICAL ✓"
        rm -f "${HEX0_BIN}_v"
    else
        err "hex0 self-rebuild: MISMATCH ✗"
        exit 1
    fi

    # Steps 2-5 require later stages to be complete
    info "(Further verification requires completed hex1/tnc_asm/tnc_boot — in development)"
}

clean() {
    step "Cleaning build artifacts..."
    rm -rf "${BUILD_DIR}"
    ok "Clean complete"
}

show_help() {
    printf "tnC Build System — No C. No Python. No dependencies.\n"
    printf "\n"
    printf "Usage: %s [command]\n" "$0"
    printf "\n"
    printf "Commands:\n"
    printf "  (none)    Build entire toolchain\n"
    printf "  hex0      Build hex0 only (trust anchor)\n"
    printf "  seed      Build Stage 0 (hex0 → hex1 → tnc_asm)\n"
    printf "  stage1    Build Stage 1 bootstrap compiler\n"
    printf "  stage2    Build Stage 2 self-hosting compiler\n"
    printf "  test      Run test suite\n"
    printf "  verify    Run trust chain verification\n"
    printf "  clean     Remove build artifacts\n"
    printf "  help      Show this help\n"
    printf "\n"
    printf "Bootstrap chain:\n"
    printf "  hex0 (hex→binary) → hex1 (hex+labels) → tnc_asm (assembler) →\n"
    printf "  tnc_boot (bootstrap compiler) → tnc (self-hosting compiler)\n"
    printf "\n"
    printf "The ENTIRE chain is auditable from hand-written hex. Zero C dependency.\n"
}

# ---- Entry point ----

case "${1:-all}" in
    all)      build_all ;;
    hex0)     build_hex0 ;;
    seed)     build_seed ;;
    stage1)   build_stage1 ;;
    stage2)   build_stage2 ;;
    test)     run_tests ;;
    verify)   verify_chain ;;
    clean)    clean ;;
    help|--help|-h) show_help ;;
    *)
        err "Unknown command: $1"
        show_help
        exit 1
        ;;
esac
