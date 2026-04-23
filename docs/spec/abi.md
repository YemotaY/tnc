# tnC ABI Specification — x86-64 (System V Compatible)

## Overview

tnC uses a calling convention **equivalent to the System V AMD64 ABI** used by
Linux, BSD, and macOS. This ensures that tnC binaries can interoperate at the
binary level with any code following the same convention — without ever depending
on a C compiler or C library to achieve this.

The ABI is defined from first principles based on the x86-64 architecture. The
fact that C compilers happen to use the same convention is incidental — this is
simply the natural convention for the x86-64 architecture on Unix systems.

**tnC does NOT link against libc, glibc, musl, or any C runtime.** All syscalls
are made directly via the `syscall` instruction. The ABI compatibility is at the
register/stack protocol level only.

## 1. Data Types and Alignment

### 1.1 Scalar Types

| tnC Type | Size (bytes) | Alignment | x86-64 Class |
|----------|-------------|-----------|---------------|
| `bool`   | 1           | 1         | INTEGER       |
| `i8`     | 1           | 1         | INTEGER       |
| `u8`     | 1           | 1         | INTEGER       |
| `i16`    | 2           | 2         | INTEGER       |
| `u16`    | 2           | 2         | INTEGER       |
| `i32`    | 4           | 4         | INTEGER       |
| `u32`    | 4           | 4         | INTEGER       |
| `i64`    | 8           | 8         | INTEGER       |
| `u64`    | 8           | 8         | INTEGER       |
| `f32`    | 4           | 4         | SSE           |
| `f64`    | 8           | 8         | SSE           |
| `isize`  | 8           | 8         | INTEGER       |
| `usize`  | 8           | 8         | INTEGER       |
| `char`   | 4           | 4         | INTEGER       |
| `*T`     | 8           | 8         | INTEGER       |
| `*mut T` | 8           | 8         | INTEGER       |

### 1.2 Struct Layout

Struct fields are laid out in declaration order with padding for alignment:

```
struct Example {
    a: u8,      // offset 0, size 1
    // 3 bytes padding
    b: i32,     // offset 4, size 4
    c: u8,      // offset 8, size 1
    // 7 bytes padding
    d: i64,     // offset 16, size 8
}
// Total size: 24, alignment: 8
```

Rules:
- Each field is aligned to its natural alignment
- Struct alignment = max alignment of any field
- Struct size is padded to a multiple of struct alignment
- `@[packed]` attribute removes all padding (alignment = 1)
- `@[align(N)]` overrides minimum alignment

### 1.3 Array Layout

Arrays are laid out contiguously with no padding between elements:
- `[N]T` has size = N × sizeof(T), alignment = alignof(T)

### 1.4 Enum/Tagged Union Layout

```
enum Option[T] {
    Some(T),    // tag 0
    None,       // tag 1
}
// Layout: [tag: u32] [padding] [payload: T]
// Size: align_up(4, alignof(T)) + sizeof(T), padded to max alignment
```

## 2. Register Usage

### 2.1 Integer Registers

| Register | Usage              | Saved by |
|----------|--------------------|----------|
| `rax`    | Return value / temp | Caller   |
| `rbx`    | General purpose     | Callee   |
| `rcx`    | Arg 4 / temp        | Caller   |
| `rdx`    | Arg 3 / return hi   | Caller   |
| `rsp`    | Stack pointer       | Callee   |
| `rbp`    | Frame pointer       | Callee   |
| `rsi`    | Arg 2               | Caller   |
| `rdi`    | Arg 1               | Caller   |
| `r8`     | Arg 5               | Caller   |
| `r9`     | Arg 6               | Caller   |
| `r10`    | Temp / syscall arg4 | Caller   |
| `r11`    | Temp                | Caller   |
| `r12`    | General purpose     | Callee   |
| `r13`    | General purpose     | Callee   |
| `r14`    | General purpose     | Callee   |
| `r15`    | General purpose     | Callee   |

### 2.2 Callee-Saved Registers

**The callee MUST preserve:** `rbx`, `rbp`, `rsp`, `r12`, `r13`, `r14`, `r15`

If a function uses any of these registers, it must save them in the prologue and
restore them in the epilogue.

### 2.3 Caller-Saved Registers

**The caller must assume these are destroyed by any call:**
`rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8`, `r9`, `r10`, `r11`

### 2.4 SSE Registers (floating point)

| Register    | Usage          | Saved by |
|-------------|----------------|----------|
| `xmm0`     | FP arg 1 / ret | Caller   |
| `xmm1`     | FP arg 2       | Caller   |
| `xmm2`     | FP arg 3       | Caller   |
| `xmm3`     | FP arg 4       | Caller   |
| `xmm4`     | FP arg 5       | Caller   |
| `xmm5`     | FP arg 6       | Caller   |
| `xmm6`     | FP arg 7       | Caller   |
| `xmm7`     | FP arg 8       | Caller   |
| `xmm8-15`  | Temp           | Caller   |

## 3. Function Calling Convention

### 3.1 Argument Passing

Integer/pointer arguments are passed in registers, left to right:

| Arg # | Register |
|-------|----------|
| 1     | `rdi`    |
| 2     | `rsi`    |
| 3     | `rdx`    |
| 4     | `rcx`    |
| 5     | `r8`     |
| 6     | `r9`     |

Arguments beyond 6 are pushed onto the stack **right to left** (so arg 7 is at
the lowest address, i.e., closest to `rsp`).

Floating-point arguments use `xmm0` through `xmm7` (up to 8 FP args in regs).

### 3.2 Return Values

- Integer/pointer return: `rax` (up to 64 bits)
- 128-bit integer return: `rax` (low), `rdx` (high)
- Floating-point return: `xmm0`
- Struct return (≤ 16 bytes, 2 eightbytes): `rax` and/or `rdx` / `xmm0`
- Struct return (> 16 bytes): caller passes hidden pointer in `rdi` (shifts all
  other args right by one), callee stores result there, returns pointer in `rax`

### 3.3 Stack Frame Layout

```
High addresses
┌──────────────────────────────┐
│  Caller's frame              │
├──────────────────────────────┤
│  Return address              │  ← pushed by `call`
├──────────────────────────────┤
│  Saved rbp                   │  ← pushed by prologue
├──────────────────────────────┤ ← rbp points here
│  Callee-saved registers      │  rbx, r12-r15 (if used)
│  (8 bytes each, in order)    │  [rbp-8]=rbx, [rbp-16]=r12, etc.
├──────────────────────────────┤
│  Parameter spill area        │  [rbp - 8*(save_count+1)] = param 1
│  (register params 1-6)       │  [rbp - 8*(save_count+2)] = param 2
│                              │  ... up to 6 register params
├──────────────────────────────┤
│  Local variables             │  [rbp - (save_count*8 + var_offset)]
│  (VarDecl in function body)  │  offsets assigned sequentially by IR gen
├──────────────────────────────┤
│  Alignment padding (0 or 8)  │  ensure 16-byte alignment
├──────────────────────────────┤ ← rsp (16-byte aligned before `call`)
│  Stack arguments for callee  │  arg7, arg8, ... (if any)
├──────────────────────────────┤
│  (Red zone: 128 bytes)       │  leaf functions may use without adjusting rsp
└──────────────────────────────┘
Low addresses
```

**CRITICAL:** Parameter spill slots and local variables share a unified offset
space. Parameters are assigned offsets first (8, 16, 24, ...), then local
variables continue from where parameters left off. The codegen translates
IR offsets to actual `[rbp - N]` addresses by adding the callee-saved area:
`actual_offset = save_count * 8 + ir_offset`.

**CRITICAL:** `LoadLocal` / `StoreLocal` IR opcodes are used for all named
variable access (both parameters and local variables). This replaces the
previous Alloca+Load/Store model and ensures correct addressing.

### 3.4 Stack Alignment

**CRITICAL:** The stack pointer (`rsp`) must be **16-byte aligned** immediately
before executing a `call` instruction. Since `call` pushes an 8-byte return
address, `rsp` will be `16n + 8` on function entry.

The standard prologue `push rbp; mov rbp, rsp` restores 16-byte alignment.
Any additional stack allocation must maintain this invariant.

### 3.5 Red Zone

The 128 bytes below `rsp` constitute the **red zone**. Leaf functions (functions
that don't call other functions) may use this space without adjusting `rsp`.
Signal handlers and interrupt handlers must not clobber the red zone.

tnC leaf functions may use the red zone for small locals. Non-leaf functions
always adjust `rsp` properly.

### 3.6 Function Prologue / Epilogue

**Standard prologue:**
```asm
push rbp                    ; save frame pointer
mov rbp, rsp                ; establish frame
push rbx                    ; save callee-saved (if used)
push r12                    ; save callee-saved (if used)
push r13                    ; save callee-saved (if used)
push r14                    ; save callee-saved (if used)
push r15                    ; save callee-saved (if used)
sub rsp, frame_size         ; allocate locals (16-byte aligned)
```

**Standard epilogue:**
```asm
add rsp, frame_size         ; deallocate locals
pop r15                     ; restore callee-saved (if saved)
pop r14
pop r13
pop r12
pop rbx
pop rbp                     ; restore frame pointer
ret
```

Or equivalently:
```asm
leave                       ; mov rsp, rbp; pop rbp
ret
```
(but this doesn't restore other callee-saved registers)

## 4. Linux Syscall Convention

Linux x86-64 syscalls use a **different** convention from function calls:

| Purpose         | Register |
|-----------------|----------|
| Syscall number  | `rax`    |
| Arg 1           | `rdi`    |
| Arg 2           | `rsi`    |
| Arg 3           | `rdx`    |
| Arg 4           | `r10`    |  ← NOT rcx (syscall clobbers rcx)
| Arg 5           | `r8`     |
| Arg 6           | `r9`     |
| Return value    | `rax`    |
| Clobbered       | `rcx`, `r11` |

Note: `r10` is used instead of `rcx` because the `syscall` instruction stores
`rip` in `rcx` and `rflags` in `r11`.

## 5. Process Startup

### 5.1 Entry Point (`_start`)

The kernel sets up the initial stack as:

```
[rsp + 0]   argc        (u64)
[rsp + 8]   argv[0]     (pointer to first arg string)
[rsp + 16]  argv[1]     ...
...
[rsp + 8*(argc+1)]  NULL
[rsp + ...]  envp[0]    (pointer to first env string)
...
NULL
auxv entries
```

The `_start` stub:
```asm
_start:
    xor rbp, rbp        ; mark outermost frame (ABI requirement)
    pop rdi              ; argc → first arg to main
    mov rsi, rsp         ; argv → second arg to main
    and rsp, -16         ; align stack to 16 bytes
    call main            ; call tnC main()
    mov rdi, rax         ; exit code = main's return value
    mov rax, 60          ; SYS_exit
    syscall
```

### 5.2 Stack Guard Page

tnC sets up a guard page near the bottom of the stack to detect stack overflow:

```asm
; In _start, before calling main:
; Compute guard page address: (rsp - 2MB) aligned to page boundary
; Map it with PROT_NONE and MAP_FIXED to ensure deterministic placement
; This causes SIGSEGV on stack overflow instead of silent corruption
mov rax, rsp
sub rax, 0x200000        ; 2MB below current stack position
and rax, -4096           ; page-align down
; mmap(addr=computed, len=4096, prot=PROT_NONE, flags=MAP_FIXED|MAP_PRIVATE|MAP_ANON, fd=-1, off=0)
```

The guard page is placed at a known address relative to the current stack,
not at a random kernel-chosen location. `MAP_FIXED` ensures the page is
mapped exactly where needed. If the mmap fails (e.g., address conflict),
execution continues without the guard page — this is a defense-in-depth
measure, not a hard requirement.

## 6. Stack Builtins

tnC provides the following built-in functions for stack introspection and control:

| Builtin                  | Description                                    |
|--------------------------|------------------------------------------------|
| `@frame_address(level)`  | Get frame pointer at given nesting level (0=current) |
| `@return_address(level)` | Get return address at given nesting level       |
| `@stack_pointer()`       | Get current stack pointer value                 |
| `@stack_alloc(size)`     | Allocate `size` bytes on the stack (like alloca) |
| `@stack_save()`          | Save current stack state (returns opaque token) |
| `@stack_restore(token)`  | Restore stack to saved state                    |

### 6.1 @frame_address

```tnc
let fp = @frame_address(0);   // current function's frame pointer (rbp)
let caller_fp = @frame_address(1);  // caller's frame pointer
```

Implementation: `mov rax, rbp` for level 0, `mov rax, [rbp]` for level 1, etc.

### 6.2 @return_address

```tnc
let ra = @return_address(0);  // address we'll return to
```

Implementation: `mov rax, [rbp + 8]` for level 0.

### 6.3 @stack_pointer

```tnc
let sp = @stack_pointer();    // current rsp value
```

### 6.4 @stack_alloc

```tnc
// Dynamic stack allocation (like C's alloca)
let buf = @stack_alloc(1024);  // allocate 1024 bytes on the stack
// buf is valid until function returns
// Stack is automatically cleaned up by epilogue (leave/ret)
```

Implementation: `sub rsp, size; mov rax, rsp` (with 16-byte alignment).

**Warning:** `@stack_alloc` inside loops can cause stack overflow. Use with care.

### 6.5 @stack_save / @stack_restore

```tnc
let saved = @stack_save();
// ... @stack_alloc calls ...
@stack_restore(saved);  // free all stack allocs since save
```

## 7. Struct Passing Convention

### 7.1 Small Structs (≤ 16 bytes)

Structs of 16 bytes or less that consist of at most 2 "eightbytes" (8-byte
chunks) are passed in registers:

```tnc
struct Point { x: i32, y: i32 }  // 8 bytes, 1 eightbyte → rdi
struct Pair { a: i64, b: i64 }   // 16 bytes, 2 eightbytes → rdi, rsi
```

### 7.2 Large Structs (> 16 bytes)

Passed by hidden pointer:
- Caller allocates space on its stack
- Passes pointer to that space in `rdi` (first arg slot)
- All other arguments shift right by one register
- Callee writes the struct through the pointer
- Callee returns the pointer in `rax`

### 7.3 Struct Return

Same rules as passing: ≤ 16 bytes returned in `rax`/`rdx`, > 16 bytes via
hidden pointer.

## 8. Varargs

tnC supports type-safe variadic functions using `..any` syntax:

```tnc
fn printf(fmt: []u8, args: ..any) { ... }
```

At the ABI level, variadic arguments follow the same register/stack convention.
The `al` register (low byte of `rax`) must contain the number of SSE registers
used for variadic floating-point arguments (0-8) before the call.

## 9. Signal Safety

tnC-generated code is signal-safe:
- Non-leaf functions never use the red zone
- Signal handlers get their own stack frame
- `@stack_pointer()` is valid in signal handlers
- Async-signal-safe syscall wrappers don't touch global state

---

*This ABI specification ensures binary-level compatibility with the System V
AMD64 ABI. tnC achieves this through first-principles implementation — no C
compiler, C library, or C header was consulted or used in the implementation.*
