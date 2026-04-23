# tnC Language Specification v0.1.0

## 1. Overview

tnC is a statically-typed, compiled systems programming language designed to be a
fully independent alternative to C. It provides low-level control with modern
language features and an auditable bootstrap chain.

## 2. Lexical Elements

### 2.1 Character Set

tnC source files are UTF-8 encoded. Identifiers may use ASCII letters, digits,
and underscores.

### 2.2 Comments

```tnc
// Single-line comment

/* Multi-line
   comment */

/// Documentation comment (attaches to next declaration)
```

### 2.3 Keywords

```
and         as          asm         break       const       continue
defer       do          else        enum        export      extern
false       fn          for         if          import      in
let         loop        match       mod         mut         not
or          pub         return      self        struct      switch
trait       true        type        union       unsafe      use
var         while       yield
```

### 2.4 Primitive Types

| Type     | Size    | Description                  |
|----------|---------|------------------------------|
| `i8`     | 1 byte  | Signed 8-bit integer         |
| `i16`    | 2 bytes | Signed 16-bit integer        |
| `i32`    | 4 bytes | Signed 32-bit integer        |
| `i64`    | 8 bytes | Signed 64-bit integer        |
| `u8`     | 1 byte  | Unsigned 8-bit integer       |
| `u16`    | 2 bytes | Unsigned 16-bit integer      |
| `u32`    | 4 bytes | Unsigned 32-bit integer      |
| `u64`    | 8 bytes | Unsigned 64-bit integer      |
| `f32`    | 4 bytes | 32-bit floating point        |
| `f64`    | 8 bytes | 64-bit floating point        |
| `bool`   | 1 byte  | Boolean (true/false)         |
| `char`   | 4 bytes | Unicode scalar value         |
| `void`   | 0 bytes | No value                     |
| `usize`  | ptr     | Pointer-sized unsigned int   |
| `isize`  | ptr     | Pointer-sized signed int     |

### 2.5 Literals

```tnc
42              // i32 integer
42_000          // underscores allowed
0xFF            // hexadecimal
0b1010_1100     // binary
0o755           // octal
3.14            // f64 floating point
3.14f32         // f32 floating point
'A'             // char
"hello"         // string (ptr to u8 + length)
true            // bool
false           // bool
null            // null pointer
```

## 3. Declarations

### 3.1 Variables

```tnc
let x: i32 = 42;           // immutable binding
var y: i32 = 42;            // mutable binding
var z = 42;                 // type inference
const MAX: i32 = 1024;      // compile-time constant
```

### 3.2 Functions

```tnc
fn add(a: i32, b: i32) -> i32 {
    return a + b;
}

// Short form (expression body)
fn double(x: i32) -> i32 = x * 2;

// No return value
fn greet(name: []u8) {
    io.println("Hello, ", name);
}

// Variadic (type-safe)
fn printf(fmt: []u8, args: ..any) { ... }

// Function pointers
let f: fn(i32, i32) -> i32 = add;
```

### 3.3 Structs

```tnc
struct Vec2 {
    x: f64,
    y: f64,
}

// Methods
impl Vec2 {
    pub fn new(x: f64, y: f64) -> Vec2 {
        return Vec2 { x: x, y: y };
    }

    pub fn length(self) -> f64 {
        return math.sqrt(self.x * self.x + self.y * self.y);
    }

    pub fn scale(mut self, factor: f64) {
        self.x = self.x * factor;
        self.y = self.y * factor;
    }
}
```

### 3.4 Enums / Tagged Unions

```tnc
enum Color {
    Red,
    Green,
    Blue,
    Custom(u8, u8, u8),
}

enum Result[T, E] {
    Ok(T),
    Err(E),
}

enum Option[T] {
    Some(T),
    None,
}
```

### 3.5 Traits

```tnc
trait Printable {
    fn to_string(self) -> String;
}

trait Comparable {
    fn compare(self, other: Self) -> i32;
}

impl Printable for Vec2 {
    fn to_string(self) -> String {
        return fmt.format("({}, {})", self.x, self.y);
    }
}
```

### 3.6 Generics

```tnc
fn max[T: Comparable](a: T, b: T) -> T {
    if a.compare(b) > 0 {
        return a;
    }
    return b;
}

struct Array[T] {
    data: *mut T,
    len: usize,
    cap: usize,
}
```

## 4. Statements & Expressions

### 4.1 Control Flow

```tnc
// If-else (is an expression)
let abs = if x >= 0 { x } else { -x };

// While loop
while condition {
    // ...
}

// For loop (iterator-based)
for item in collection {
    // ...
}

// C-style for loop
for var i: i32 = 0; i < 10; i = i + 1 {
    // ...
}

// Infinite loop
loop {
    if done { break; }
}

// Match (exhaustive pattern matching)
match color {
    Color.Red => io.println("red"),
    Color.Green => io.println("green"),
    Color.Blue => io.println("blue"),
    Color.Custom(r, g, b) => {
        io.println("custom: ", r, g, b);
    },
}
```

### 4.2 Defer

```tnc
fn read_file(path: []u8) -> Result[[]u8, Error] {
    let fd = os.open(path, os.O_RDONLY);
    if fd < 0 { return Result.Err(Error.FileNotFound); }
    defer os.close(fd);

    // fd is automatically closed when function returns
    return os.read_all(fd);
}
```

### 4.3 Error Handling

```tnc
// The ? operator propagates errors
fn load_config() -> Result[Config, Error] {
    let data = io.read_file("config.tnc")?;
    let config = parse_config(data)?;
    return Result.Ok(config);
}
```

## 5. Pointers & Memory

### 5.1 Pointer Types

```tnc
*T              // immutable pointer to T
*mut T          // mutable pointer to T
[]T             // slice (pointer + length)
[]mut T         // mutable slice
[N]T            // fixed-size array of N elements
```

### 5.2 Memory Management

```tnc
// Manual allocation
let p = mem.alloc[i32](100);   // allocate 100 i32s
defer mem.free(p);

// Pointer arithmetic
let second = p + 1;            // points to second element
let val = second.*;            // dereference

// Address-of
let x: i32 = 42;
let px: *i32 = &x;
```

### 5.3 Unsafe Blocks

```tnc
// Pointer casting and raw access requires unsafe
unsafe {
    let raw = @as(*u8, some_pointer);
    raw.* = 0xFF;
}
```

## 6. Modules

### 6.1 Module Declaration

```tnc
// File: math/vec2.tnc
mod math.vec2;

pub struct Vec2 { ... }
pub fn dot(a: Vec2, b: Vec2) -> f64 { ... }
```

### 6.2 Imports

```tnc
use std.io;                     // import module
use std.math.{sin, cos, PI};   // import specific items
use std.collections.HashMap;    // import a type
```

## 7. Inline Assembly

```tnc
fn syscall3(num: u64, a1: u64, a2: u64, a3: u64) -> u64 {
    var result: u64;
    asm {
        "mov rax, {num}"
        "mov rdi, {a1}"
        "mov rsi, {a2}"
        "mov rdx, {a3}"
        "syscall"
        "mov {result}, rax"
    }
    return result;
}
```

## 8. Attributes

```tnc
@[inline]
fn fast_add(a: i32, b: i32) -> i32 = a + b;

@[packed]
struct Header {
    magic: u32,
    version: u16,
    flags: u16,
}

@[align(16)]
struct SimdVec {
    data: [4]f32,
}

@[export("main")]
pub fn entry() -> i32 { ... }

@[extern("write")]
fn sys_write(fd: i32, buf: *u8, len: usize) -> isize;
```

## 9. Compile-Time Evaluation

```tnc
const fn fibonacci(n: i32) -> i32 {
    if n <= 1 { return n; }
    return fibonacci(n - 1) + fibonacci(n - 2);
}

const FIB_10: i32 = fibonacci(10);  // evaluated at compile time

// Compile-time conditionals
const IS_64BIT: bool = @sizeof(usize) == 8;
```

## 10. Operator Overloading

```tnc
impl Add for Vec2 {
    type Output = Vec2;
    fn add(self, other: Vec2) -> Vec2 {
        return Vec2 { x: self.x + other.x, y: self.y + other.y };
    }
}

let v3 = v1 + v2;  // calls Vec2.add
```

## 11. Built-in Functions

### 11.1 Type Builtins

```
@sizeof(T)          // size of type in bytes
@alignof(T)         // alignment of type
@as(T, expr)        // type cast
@bitcast(T, expr)   // reinterpret bits as type
@truncate(T, expr)  // truncate to smaller type
@extend(T, expr)    // zero/sign extend to larger type
@unreachable()      // mark unreachable code
@assert(cond, msg)  // compile-time assertion
```

### 11.2 Stack Builtins

These builtins provide direct access to the stack frame, equivalent to what
the System V AMD64 ABI exposes. They are useful for debugging, unwinding,
and advanced control flow. See `docs/spec/abi.md` for full ABI details.

```
@frame_address(level)   // get frame pointer (rbp) at nesting level
                        //   level 0 = current function's rbp
                        //   level 1 = caller's rbp, etc.
                        // Returns: usize

@return_address(level)  // get return address at nesting level
                        //   level 0 = where current function returns to
                        // Returns: usize

@stack_pointer()        // get current stack pointer (rsp) value
                        // Returns: usize

@stack_alloc(size)      // allocate `size` bytes on the stack (like alloca)
                        //   Allocated memory is valid until function returns.
                        //   Size is automatically aligned to 16 bytes.
                        //   WARNING: do not use in loops (stack overflow risk)
                        // Returns: *mut u8

@stack_save()           // save current stack state as an opaque token
                        // Returns: usize

@stack_restore(token)   // restore stack to a previously saved state
                        //   Frees all @stack_alloc'd memory since the save
                        // Returns: void
```

**Example:**
```tnc
fn example() {
    let fp = @frame_address(0);     // our frame pointer
    let ra = @return_address(0);    // where we'll return to
    let sp = @stack_pointer();      // current stack top

    // Dynamic stack allocation
    let saved = @stack_save();
    let buf = @stack_alloc(1024);   // 1024 bytes on stack
    // ... use buf ...
    @stack_restore(saved);          // free the 1024 bytes
}
```

---

*This specification is a living document and will evolve as the language develops.*
