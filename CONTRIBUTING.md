# Contributing to tnC

Thank you for your interest in contributing to tnC! This project has a unique
constraint: **nothing in the toolchain may depend on C or any C-derived compiler**.

## The Golden Rule

> If it was compiled by GCC, Clang, MSVC, or any compiler that was itself compiled
> by a C compiler — **it cannot be a build dependency of tnC.**

This includes: C, C++, Rust, Go, Python (CPython), Java (HotSpot), Zig, Nim,
and any other language whose reference implementation is written in or bootstraps
from C.

### Allowed tools for the bootstrap

The **only** external tools used are for the initial hex0 transcription:

- A POSIX shell (`sh`, `bash`, `dash`)
- `sed` (text stream editor)
- `printf` (shell builtin)
- `fold`, `wc`, `od`, `diff`, `chmod` (basic POSIX utilities)

These tools are used **once** to convert the annotated hex source file into the
hex0 binary. After that, **everything is built by tnC tools only**. The shell
utilities never interpret, compile, or make trust decisions about program code.

Once bootstrapped, the only tool needed is the tnC compiler itself.

## Development Workflow

1. **Fork & clone** the repository
2. **Bootstrap** using `./build.sh seed`
3. **Make changes** to the compiler or standard library
4. **Test** with `./build.sh test`
5. **Verify** with `./build.sh verify`
6. **Submit a PR** with a clear description

## Code Style

- 4-space indentation (no tabs)
- `snake_case` for functions and variables
- `PascalCase` for types and modules
- `UPPER_SNAKE_CASE` for constants
- Maximum line length: 100 characters
- Every public function must have a doc comment

## Commit Messages

Format: `area: short description`

Examples:
- `lexer: add support for hex literals`
- `codegen: fix register allocation for nested calls`
- `stdlib/io: implement buffered writer`
- `bootstrap: fix hex0 comment handling`

## Testing

Every new feature needs tests. Every bug fix needs a regression test.

```bash
./build.sh test              # Run all tests
./build.sh verify            # Verify trust chain
```

## Architecture Decisions

Major changes should be discussed in an issue first. We value:
- Simplicity over cleverness
- Correctness over speed (optimize later)
- Readability over brevity
- Auditability above all

## Bootstrap Work

If you're contributing to the bootstrap chain (hex0, hex1, tnc_asm, tnc_boot):

- **Document every byte.** Hex files must have annotations explaining every opcode.
- **Verify self-rebuild.** Any change to hex0 must pass the self-rebuild test.
- **Keep it minimal.** The bootstrap tools should be as small as possible.
- **Test with multiple tools.** Cross-reference with `objdump -d` or `ndisasm`.

## License

By contributing, you agree that your contributions will be licensed under the
MIT License.
