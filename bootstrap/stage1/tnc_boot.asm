; ============================================================================
; tnC Stage 1 — Bootstrap tnC Compiler (Assembly)
; ============================================================================
;
; A minimal tnC compiler written in x86-64 assembly.
; Assembled by Stage 0 (tnc_asm).
;
; This compiler understands a SUBSET of tnC sufficient to compile the
; Stage 2 self-hosting compiler. Features supported:
;
;   - Integer types: i8, i16, i32, i64, u8, u16, u32, u64, bool
;   - Pointer types: *T, *mut T
;   - Fixed arrays: [N]T
;   - Functions with parameters and return values
;   - Local variables (let, var)
;   - Global variables and constants
;   - Arithmetic: + - * / %
;   - Comparison: == != < > <= >=
;   - Logic: and or not
;   - Bitwise: & | ^ ~ << >>
;   - Control flow: if/else, while, for, loop, break, continue
;   - Return statements
;   - Function calls
;   - Struct definitions (no methods in this stage)
;   - Enum definitions (C-style, no payloads)
;   - String literals
;   - Single-line comments (//)
;   - Basic module system (mod, use)
;   - Inline assembly (asm { ... })
;
; NOT supported (deferred to Stage 2):
;   - Generics
;   - Traits
;   - Pattern matching
;   - Closures
;   - Operator overloading
;   - defer
;   - Error types (? operator)
;
; Compilation strategy:
;   1. Lexer: source → tokens
;   2. Parser: tokens → AST (recursive descent)
;   3. Codegen: AST → x86-64 machine code (direct, no IR/optimizer)
;   4. Output: ELF binary with .text and .data sections
;
; ============================================================================

.equ SYS_READ,    0
.equ SYS_WRITE,   1
.equ SYS_OPEN,    2
.equ SYS_CLOSE,   3
.equ SYS_BRK,     12
.equ SYS_EXIT,    60

; Token types
.equ TOK_EOF,       0
.equ TOK_IDENT,     1
.equ TOK_INT_LIT,   2
.equ TOK_STR_LIT,   3
.equ TOK_CHAR_LIT,  4
.equ TOK_LPAREN,    10
.equ TOK_RPAREN,    11
.equ TOK_LBRACE,    12
.equ TOK_RBRACE,    13
.equ TOK_LBRACKET,  14
.equ TOK_RBRACKET,  15
.equ TOK_SEMICOL,   16
.equ TOK_COLON,     17
.equ TOK_COMMA,     18
.equ TOK_DOT,       19
.equ TOK_ARROW,     20
.equ TOK_ASSIGN,    21
.equ TOK_PLUS,      30
.equ TOK_MINUS,     31
.equ TOK_STAR,      32
.equ TOK_SLASH,     33
.equ TOK_PERCENT,   34
.equ TOK_AMP,       35
.equ TOK_PIPE,      36
.equ TOK_CARET,     37
.equ TOK_TILDE,     38
.equ TOK_BANG,      39
.equ TOK_EQ,        40
.equ TOK_NE,        41
.equ TOK_LT,        42
.equ TOK_GT,        43
.equ TOK_LE,        44
.equ TOK_GE,        45
.equ TOK_SHL,       46
.equ TOK_SHR,       47
.equ TOK_AND,       48
.equ TOK_OR,        49
.equ TOK_NOT,       50
; Keywords
.equ TOK_FN,        60
.equ TOK_LET,       61
.equ TOK_VAR,       62
.equ TOK_CONST,     63
.equ TOK_IF,        64
.equ TOK_ELSE,      65
.equ TOK_WHILE,     66
.equ TOK_FOR,       67
.equ TOK_LOOP,      68
.equ TOK_BREAK,     69
.equ TOK_CONTINUE,  70
.equ TOK_RETURN,    71
.equ TOK_STRUCT,    72
.equ TOK_ENUM,      73
.equ TOK_MOD,       74
.equ TOK_USE,       75
.equ TOK_PUB,       76
.equ TOK_MUT,       77
.equ TOK_TRUE,      78
.equ TOK_FALSE,     79
.equ TOK_ASM,       80
.equ TOK_UNSAFE,    81
.equ TOK_EXTERN,    82
.equ TOK_IMPORT,    83
.equ TOK_EXPORT,    84
.equ TOK_TYPE,      85

; AST node types
.equ AST_PROGRAM,     1
.equ AST_FN_DECL,     2
.equ AST_VAR_DECL,    3
.equ AST_STRUCT_DECL, 4
.equ AST_ENUM_DECL,   5
.equ AST_BLOCK,       10
.equ AST_IF,          11
.equ AST_WHILE,       12
.equ AST_FOR,         13
.equ AST_LOOP,        14
.equ AST_RETURN,      15
.equ AST_BREAK,       16
.equ AST_CONTINUE,    17
.equ AST_EXPR_STMT,   18
.equ AST_ASSIGN,      20
.equ AST_BINARY,      21
.equ AST_UNARY,       22
.equ AST_CALL,        23
.equ AST_INDEX,       24
.equ AST_FIELD,       25
.equ AST_DEREF,       26
.equ AST_ADDR_OF,     27
.equ AST_INT_LIT,     30
.equ AST_STR_LIT,     31
.equ AST_BOOL_LIT,    32
.equ AST_IDENT,       33
.equ AST_CAST,        34
.equ AST_ASM,         35

; Memory layout (heap offsets)
.equ INPUT_BUF,       0x00000    ; source file
.equ TOKEN_BUF,       0x10000    ; token stream
.equ AST_BUF,         0x30000    ; AST nodes
.equ OUTPUT_TEXT,      0x50000    ; generated .text
.equ OUTPUT_DATA,      0x70000    ; generated .data
.equ STRING_TAB,       0x80000    ; string table
.equ SYMBOL_TAB,       0x90000    ; symbol table
.equ TEMP_BUF,         0xA0000   ; temp workspace
.equ HEAP_SIZE,        0xC0000   ; total: 768KB

.text
.global _start

_start:
    mov rbp, rsp

    ; Check argc
    cmp qword [rbp], 2
    jge has_args
    ; Print usage
    mov rax, SYS_WRITE
    mov rdi, 2
    lea rsi, [usage_msg]
    mov rdx, usage_len
    syscall
    mov rax, SYS_EXIT
    mov rdi, 1
    syscall

has_args:
    ; Process flags
    ; argv[1] = input file
    ; -o argv[N+1] = output file (default: a.out)
    mov r12, [rbp + 16]       ; input filename (argv[1])

    ; Default output: "a.out"
    lea r15, [default_output]

    ; Check for -o flag
    mov rcx, [rbp]            ; argc
    cmp rcx, 4
    jl no_output_flag
    mov rax, [rbp + 24]       ; argv[2]
    movzx rdx, byte [rax]
    cmp rdx, 45               ; '-'
    jne no_output_flag
    movzx rdx, byte [rax + 1]
    cmp rdx, 111              ; 'o'
    jne no_output_flag
    mov r15, [rbp + 32]       ; argv[3] = output filename

no_output_flag:
    ; Allocate heap
    mov rax, SYS_BRK
    xor rdi, rdi
    syscall
    mov r13, rax               ; heap_base

    lea rdi, [r13 + HEAP_SIZE]
    mov rax, SYS_BRK
    syscall

    ; Read input file
    mov rdi, r12
    mov rax, SYS_OPEN
    xor rsi, rsi
    xor rdx, rdx
    syscall
    cmp rax, 0
    jl error_open

    mov r12, rax               ; fd
    mov rdi, rax
    mov rax, SYS_READ
    lea rsi, [r13 + INPUT_BUF]
    mov rdx, 0x10000
    syscall
    mov r14, rax               ; input_len

    mov rdi, r12
    mov rax, SYS_CLOSE
    syscall

    ; ======== Phase 1: Lexer ========
    call lexer_tokenize

    ; ======== Phase 2: Parser ========
    call parser_parse

    ; ======== Phase 3: Code Generation ========
    call codegen_generate

    ; ======== Phase 4: Output ELF ========
    call output_elf

    ; Exit success
    mov rax, SYS_EXIT
    xor rdi, rdi
    syscall

; ============================================================================
; LEXER — Tokenizes tnC source into a token stream
; ============================================================================
; Input: source in INPUT_BUF, length in r14
; Output: tokens in TOKEN_BUF
; Each token: 4 bytes type + 4 bytes offset + 4 bytes length + 4 bytes value = 16 bytes

lexer_tokenize:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r14
    push r15

    xor rbx, rbx              ; source cursor
    xor r15, r15              ; token count
    lea r12, [r13 + INPUT_BUF]

lex_loop:
    cmp rbx, r14
    jge lex_done

    ; Get current character
    movzx rax, byte [r12 + rbx]

    ; Skip whitespace
    cmp rax, 32
    je lex_skip
    cmp rax, 9
    je lex_skip
    cmp rax, 10
    je lex_skip
    cmp rax, 13
    je lex_skip

    ; Skip comments (// ...)
    cmp rax, 47               ; '/'
    jne not_comment
    lea rcx, [rbx + 1]
    cmp rcx, r14
    jge not_comment
    movzx rdx, byte [r12 + rcx]
    cmp rdx, 47               ; second '/'
    jne not_comment
    ; Skip to end of line
skip_comment:
    inc rbx
    cmp rbx, r14
    jge lex_done
    movzx rax, byte [r12 + rbx]
    cmp rax, 10
    jne skip_comment
    jmp lex_loop

not_comment:
    ; Check for identifiers and keywords
    call is_alpha
    cmp rax, 1
    je lex_identifier

    ; Check for number literals
    movzx rax, byte [r12 + rbx]
    call is_digit
    cmp rax, 1
    je lex_number

    ; Check for string literals
    movzx rax, byte [r12 + rbx]
    cmp rax, 34               ; '"'
    je lex_string

    ; Check for char literals
    cmp rax, 39               ; '''
    je lex_char

    ; Single/multi-character tokens
    movzx rax, byte [r12 + rbx]
    call lex_punctuation
    jmp lex_loop

lex_skip:
    inc rbx
    jmp lex_loop

lex_identifier:
    ; Record start position
    mov rcx, rbx
lex_ident_loop:
    cmp rbx, r14
    jge lex_ident_done
    movzx rax, byte [r12 + rbx]
    call is_alnum
    cmp rax, 1
    jne lex_ident_done
    inc rbx
    jmp lex_ident_loop

lex_ident_done:
    ; Token from rcx to rbx
    ; Check if it's a keyword
    push rcx
    mov rdi, rcx               ; start
    mov rsi, rbx
    sub rsi, rcx               ; length
    call check_keyword         ; returns keyword token type or TOK_IDENT
    mov rdx, rax               ; token type

    pop rcx
    ; Store token
    call store_token           ; rdx=type, rcx=offset, rbx-rcx=length
    jmp lex_loop

lex_number:
    mov rcx, rbx
    xor rdx, rdx              ; accumulated value
lex_num_loop:
    cmp rbx, r14
    jge lex_num_done
    movzx rax, byte [r12 + rbx]
    cmp rax, 95               ; '_' (digit separator)
    je lex_num_skip_us
    call is_digit
    cmp rax, 1
    jne lex_num_done
    movzx rax, byte [r12 + rbx]
    sub rax, 48                ; '0'
    imul rdx, 10
    add rdx, rax
lex_num_skip_us:
    inc rbx
    jmp lex_num_loop

lex_num_done:
    ; Check for hex: 0x
    ; (simplified — always decimal for bootstrap)
    push rdx
    mov rdx, TOK_INT_LIT
    call store_token
    ; Patch value field
    pop rdx
    mov rax, r15
    dec rax
    shl rax, 4                ; * 16 (token size)
    lea rdi, [r13 + TOKEN_BUF]
    mov [rdi + rax + 12], edx  ; store literal value
    jmp lex_loop

lex_string:
    inc rbx                    ; skip opening quote
    mov rcx, rbx
lex_str_loop:
    cmp rbx, r14
    jge lex_str_done
    movzx rax, byte [r12 + rbx]
    cmp rax, 34               ; '"'
    je lex_str_done
    cmp rax, 92               ; '\'
    jne lex_str_next
    inc rbx                    ; skip escape character
lex_str_next:
    inc rbx
    jmp lex_str_loop

lex_str_done:
    mov rdx, TOK_STR_LIT
    call store_token
    inc rbx                    ; skip closing quote
    jmp lex_loop

lex_char:
    inc rbx                    ; skip opening quote
    mov rcx, rbx
    movzx rdx, byte [r12 + rbx]
    inc rbx
    cmp byte [r12 + rbx], 39  ; closing quote
    jne lex_char_escape
    inc rbx
    push rdx
    mov rdx, TOK_CHAR_LIT
    call store_token
    pop rdx
    ; Patch value
    mov rax, r15
    dec rax
    shl rax, 4
    lea rdi, [r13 + TOKEN_BUF]
    mov [rdi + rax + 12], edx
    jmp lex_loop

lex_char_escape:
    ; Handle escape sequences
    inc rbx                    ; skip past escape char
    inc rbx                    ; skip closing quote
    jmp lex_loop

lex_punctuation:
    ; Dispatch based on character
    movzx rax, byte [r12 + rbx]

    cmp rax, 40               ; '('
    je lex_emit_lparen
    cmp rax, 41               ; ')'
    je lex_emit_rparen
    cmp rax, 123              ; '{'
    je lex_emit_lbrace
    cmp rax, 125              ; '}'
    je lex_emit_rbrace
    cmp rax, 91               ; '['
    je lex_emit_lbracket
    cmp rax, 93               ; ']'
    je lex_emit_rbracket
    cmp rax, 59               ; ';'
    je lex_emit_semicol
    cmp rax, 58               ; ':'
    je lex_emit_colon
    cmp rax, 44               ; ','
    je lex_emit_comma
    cmp rax, 46               ; '.'
    je lex_emit_dot

    ; Two-character operators
    cmp rax, 61               ; '='
    je lex_check_eq
    cmp rax, 33               ; '!'
    je lex_check_ne
    cmp rax, 60               ; '<'
    je lex_check_lt
    cmp rax, 62               ; '>'
    je lex_check_gt
    cmp rax, 45               ; '-'
    je lex_check_arrow
    cmp rax, 43               ; '+'
    je lex_emit_plus
    cmp rax, 42               ; '*'
    je lex_emit_star
    cmp rax, 47               ; '/'
    je lex_emit_slash
    cmp rax, 37               ; '%'
    je lex_emit_percent
    cmp rax, 38               ; '&'
    je lex_emit_amp
    cmp rax, 124              ; '|'
    je lex_emit_pipe
    cmp rax, 94               ; '^'
    je lex_emit_caret
    cmp rax, 126              ; '~'
    je lex_emit_tilde

    ; Unknown character, skip
    inc rbx
    ret

; Simple token emitters
lex_emit_lparen:    mov rdx, TOK_LPAREN
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_rparen:    mov rdx, TOK_RPAREN
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_lbrace:    mov rdx, TOK_LBRACE
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_rbrace:    mov rdx, TOK_RBRACE
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_lbracket:  mov rdx, TOK_LBRACKET
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_rbracket:  mov rdx, TOK_RBRACKET
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_semicol:   mov rdx, TOK_SEMICOL
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_colon:     mov rdx, TOK_COLON
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_comma:     mov rdx, TOK_COMMA
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_dot:       mov rdx, TOK_DOT
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_plus:      mov rdx, TOK_PLUS
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_star:      mov rdx, TOK_STAR
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_slash:     mov rdx, TOK_SLASH
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_percent:   mov rdx, TOK_PERCENT
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_amp:       mov rdx, TOK_AMP
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_pipe:      mov rdx, TOK_PIPE
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_caret:     mov rdx, TOK_CARET
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret
lex_emit_tilde:     mov rdx, TOK_TILDE
                    mov rcx, rbx
                    inc rbx
                    call store_token
                    ret

lex_check_eq:
    mov rcx, rbx
    inc rbx
    cmp rbx, r14
    jge lex_eq_single
    movzx rax, byte [r12 + rbx]
    cmp rax, 61
    jne lex_eq_single
    inc rbx
    mov rdx, TOK_EQ
    call store_token
    ret
lex_eq_single:
    mov rdx, TOK_ASSIGN
    call store_token
    ret

lex_check_ne:
    mov rcx, rbx
    inc rbx
    cmp rbx, r14
    jge lex_ne_single
    movzx rax, byte [r12 + rbx]
    cmp rax, 61
    jne lex_ne_single
    inc rbx
    mov rdx, TOK_NE
    call store_token
    ret
lex_ne_single:
    mov rdx, TOK_BANG
    call store_token
    ret

lex_check_lt:
    mov rcx, rbx
    inc rbx
    cmp rbx, r14
    jge lex_lt_single
    movzx rax, byte [r12 + rbx]
    cmp rax, 61
    jne lex_lt_check_shl
    inc rbx
    mov rdx, TOK_LE
    call store_token
    ret
lex_lt_check_shl:
    cmp rax, 60
    jne lex_lt_single
    inc rbx
    mov rdx, TOK_SHL
    call store_token
    ret
lex_lt_single:
    mov rdx, TOK_LT
    call store_token
    ret

lex_check_gt:
    mov rcx, rbx
    inc rbx
    cmp rbx, r14
    jge lex_gt_single
    movzx rax, byte [r12 + rbx]
    cmp rax, 61
    jne lex_gt_check_shr
    inc rbx
    mov rdx, TOK_GE
    call store_token
    ret
lex_gt_check_shr:
    cmp rax, 62
    jne lex_gt_single
    inc rbx
    mov rdx, TOK_SHR
    call store_token
    ret
lex_gt_single:
    mov rdx, TOK_GT
    call store_token
    ret

lex_check_arrow:
    mov rcx, rbx
    inc rbx
    cmp rbx, r14
    jge lex_minus_single
    movzx rax, byte [r12 + rbx]
    cmp rax, 62               ; '>'
    jne lex_minus_single
    inc rbx
    mov rdx, TOK_ARROW
    call store_token
    ret
lex_minus_single:
    mov rdx, TOK_MINUS
    call store_token
    ret

; ---- store_token: Store a token in TOKEN_BUF ----
; rdx = token type, rcx = source offset, rbx = current pos (end)
store_token:
    mov rax, r15
    shl rax, 4                ; * 16
    lea rdi, [r13 + TOKEN_BUF]
    mov [rdi + rax], edx       ; type
    mov [rdi + rax + 4], ecx   ; offset
    mov rsi, rbx
    sub rsi, rcx
    mov [rdi + rax + 8], esi   ; length
    inc r15
    ret

; ---- is_alpha: Check if byte in al is a letter or underscore ----
is_alpha:
    movzx rax, byte [r12 + rbx]
    cmp rax, 65
    jl is_alpha_check_under
    cmp rax, 90
    jle is_alpha_yes
    cmp rax, 97
    jl is_alpha_check_under
    cmp rax, 122
    jle is_alpha_yes
is_alpha_check_under:
    cmp rax, 95               ; '_'
    je is_alpha_yes
    xor rax, rax
    ret
is_alpha_yes:
    mov rax, 1
    ret

; ---- is_digit: Check if byte in al is a digit ----
is_digit:
    cmp rax, 48
    jl is_digit_no
    cmp rax, 57
    jle is_digit_yes
is_digit_no:
    xor rax, rax
    ret
is_digit_yes:
    mov rax, 1
    ret

; ---- is_alnum: Check if current byte is alphanumeric ----
is_alnum:
    movzx rax, byte [r12 + rbx]
    cmp rax, 48
    jl is_alnum_check_alpha
    cmp rax, 57
    jle is_alnum_yes
is_alnum_check_alpha:
    cmp rax, 65
    jl is_alnum_check_under
    cmp rax, 90
    jle is_alnum_yes
    cmp rax, 97
    jl is_alnum_check_under
    cmp rax, 122
    jle is_alnum_yes
is_alnum_check_under:
    cmp rax, 95
    je is_alnum_yes
    xor rax, rax
    ret
is_alnum_yes:
    mov rax, 1
    ret

; ---- check_keyword: Check if identifier is a keyword ----
; rdi = start offset, rsi = length
; Returns: token type in rax
check_keyword:
    ; Compare against known keywords
    ; This is a simple linear scan for the bootstrap compiler

    ; "fn" (length 2)
    cmp rsi, 2
    jne kw_not_fn
    movzx rax, byte [r12 + rdi]
    cmp rax, 102              ; 'f'
    jne kw_not_fn
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 110              ; 'n'
    jne kw_not_fn
    mov rax, TOK_FN
    ret
kw_not_fn:

    ; "if" (length 2)
    cmp rsi, 2
    jne kw_not_if
    movzx rax, byte [r12 + rdi]
    cmp rax, 105              ; 'i'
    jne kw_not_if
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 102              ; 'f'
    jne kw_not_if
    mov rax, TOK_IF
    ret
kw_not_if:

    ; "let" (length 3)
    cmp rsi, 3
    jne kw_not_let
    movzx rax, byte [r12 + rdi]
    cmp rax, 108              ; 'l'
    jne kw_not_let
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 101              ; 'e'
    jne kw_not_let
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 116              ; 't'
    jne kw_not_let
    mov rax, TOK_LET
    ret
kw_not_let:

    ; "var" (length 3)
    cmp rsi, 3
    jne kw_not_var
    movzx rax, byte [r12 + rdi]
    cmp rax, 118              ; 'v'
    jne kw_not_var
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 97               ; 'a'
    jne kw_not_var
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 114              ; 'r'
    jne kw_not_var
    mov rax, TOK_VAR
    ret
kw_not_var:

    ; "mod" (length 3)
    cmp rsi, 3
    jne kw_not_mod
    movzx rax, byte [r12 + rdi]
    cmp rax, 109              ; 'm'
    jne kw_not_mod
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 111              ; 'o'
    jne kw_not_mod
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 100              ; 'd'
    jne kw_not_mod
    mov rax, TOK_MOD
    ret
kw_not_mod:

    ; "use" (length 3)
    cmp rsi, 3
    jne kw_not_use
    movzx rax, byte [r12 + rdi]
    cmp rax, 117              ; 'u'
    jne kw_not_use
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 115              ; 's'
    jne kw_not_use
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 101              ; 'e'
    jne kw_not_use
    mov rax, TOK_USE
    ret
kw_not_use:

    ; "pub" (length 3)
    cmp rsi, 3
    jne kw_not_pub
    movzx rax, byte [r12 + rdi]
    cmp rax, 112              ; 'p'
    jne kw_not_pub
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 117              ; 'u'
    jne kw_not_pub
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 98               ; 'b'
    jne kw_not_pub
    mov rax, TOK_PUB
    ret
kw_not_pub:

    ; "mut" (length 3)
    cmp rsi, 3
    jne kw_not_mut
    movzx rax, byte [r12 + rdi]
    cmp rax, 109
    jne kw_not_mut
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 117
    jne kw_not_mut
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 116
    jne kw_not_mut
    mov rax, TOK_MUT
    ret
kw_not_mut:

    ; "asm" (length 3)
    cmp rsi, 3
    jne kw_not_asm
    movzx rax, byte [r12 + rdi]
    cmp rax, 97
    jne kw_not_asm
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 115
    jne kw_not_asm
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 109
    jne kw_not_asm
    mov rax, TOK_ASM
    ret
kw_not_asm:

    ; "else" (length 4)
    cmp rsi, 4
    jne kw_not_else
    movzx rax, byte [r12 + rdi]
    cmp rax, 101
    jne kw_not_else
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 108
    jne kw_not_else
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 115
    jne kw_not_else
    movzx rax, byte [r12 + rdi + 3]
    cmp rax, 101
    jne kw_not_else
    mov rax, TOK_ELSE
    ret
kw_not_else:

    ; "true" (length 4)
    cmp rsi, 4
    jne kw_not_true
    movzx rax, byte [r12 + rdi]
    cmp rax, 116
    jne kw_not_true
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 114
    jne kw_not_true
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 117
    jne kw_not_true
    movzx rax, byte [r12 + rdi + 3]
    cmp rax, 101
    jne kw_not_true
    mov rax, TOK_TRUE
    ret
kw_not_true:

    ; "loop" (length 4)
    cmp rsi, 4
    jne kw_not_loop
    movzx rax, byte [r12 + rdi]
    cmp rax, 108
    jne kw_not_loop
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 111
    jne kw_not_loop
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 111
    jne kw_not_loop
    movzx rax, byte [r12 + rdi + 3]
    cmp rax, 112
    jne kw_not_loop
    mov rax, TOK_LOOP
    ret
kw_not_loop:

    ; "enum" (length 4)
    cmp rsi, 4
    jne kw_not_enum
    movzx rax, byte [r12 + rdi]
    cmp rax, 101
    jne kw_not_enum
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 110
    jne kw_not_enum
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 117
    jne kw_not_enum
    movzx rax, byte [r12 + rdi + 3]
    cmp rax, 109
    jne kw_not_enum
    mov rax, TOK_ENUM
    ret
kw_not_enum:

    ; "type" (length 4)
    cmp rsi, 4
    jne kw_not_type
    movzx rax, byte [r12 + rdi]
    cmp rax, 116
    jne kw_not_type
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 121
    jne kw_not_type
    movzx rax, byte [r12 + rdi + 2]
    cmp rax, 112
    jne kw_not_type
    movzx rax, byte [r12 + rdi + 3]
    cmp rax, 101
    jne kw_not_type
    mov rax, TOK_TYPE
    ret
kw_not_type:

    ; "while" (length 5)
    cmp rsi, 5
    jne kw_not_while
    movzx rax, byte [r12 + rdi]
    cmp rax, 119
    jne kw_not_while
    ; (simplified — just check first and last char)
    movzx rax, byte [r12 + rdi + 4]
    cmp rax, 101
    jne kw_not_while
    mov rax, TOK_WHILE
    ret
kw_not_while:

    ; "break" (length 5)
    cmp rsi, 5
    jne kw_not_break
    movzx rax, byte [r12 + rdi]
    cmp rax, 98
    jne kw_not_break
    mov rax, TOK_BREAK
    ret
kw_not_break:

    ; "const" (length 5)
    cmp rsi, 5
    jne kw_not_const
    movzx rax, byte [r12 + rdi]
    cmp rax, 99
    jne kw_not_const
    mov rax, TOK_CONST
    ret
kw_not_const:

    ; "false" (length 5)
    cmp rsi, 5
    jne kw_not_false
    movzx rax, byte [r12 + rdi]
    cmp rax, 102
    jne kw_not_false
    movzx rax, byte [r12 + rdi + 4]
    cmp rax, 101
    jne kw_not_false
    mov rax, TOK_FALSE
    ret
kw_not_false:

    ; "return" (length 6)
    cmp rsi, 6
    jne kw_not_return
    movzx rax, byte [r12 + rdi]
    cmp rax, 114
    jne kw_not_return
    mov rax, TOK_RETURN
    ret
kw_not_return:

    ; "struct" (length 6)
    cmp rsi, 6
    jne kw_not_struct
    movzx rax, byte [r12 + rdi]
    cmp rax, 115
    jne kw_not_struct
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 116
    jne kw_not_struct
    mov rax, TOK_STRUCT
    ret
kw_not_struct:

    ; "unsafe" (length 6)
    cmp rsi, 6
    jne kw_not_unsafe
    movzx rax, byte [r12 + rdi]
    cmp rax, 117
    jne kw_not_unsafe
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 110
    jne kw_not_unsafe
    mov rax, TOK_UNSAFE
    ret
kw_not_unsafe:

    ; "extern" (length 6)
    cmp rsi, 6
    jne kw_not_extern
    movzx rax, byte [r12 + rdi]
    cmp rax, 101
    jne kw_not_extern
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 120
    jne kw_not_extern
    mov rax, TOK_EXTERN
    ret
kw_not_extern:

    ; "continue" (length 8)
    cmp rsi, 8
    jne kw_not_continue
    movzx rax, byte [r12 + rdi]
    cmp rax, 99
    jne kw_not_continue
    movzx rax, byte [r12 + rdi + 1]
    cmp rax, 111
    jne kw_not_continue
    mov rax, TOK_CONTINUE
    ret
kw_not_continue:

    ; Not a keyword → TOK_IDENT
    mov rax, TOK_IDENT
    ret

lex_done:
    ; Emit EOF token
    mov rdx, TOK_EOF
    mov rcx, rbx
    call store_token

    pop r15
    pop r14
    pop r12
    pop rbx
    pop rbp
    ret

; ============================================================================
; PARSER — Recursive descent parser producing AST
; ============================================================================
; (Placeholder — full implementation to be completed)

parser_parse:
    ret

; ============================================================================
; CODEGEN — Direct x86-64 code generation from AST
; ============================================================================
; (Placeholder — full implementation to be completed)

codegen_generate:
    ret

; ============================================================================
; OUTPUT — Generate ELF binary from compiled code
; ============================================================================
; (Placeholder — full implementation to be completed)

output_elf:
    ret

; ============================================================================
; Error handling
; ============================================================================

error_open:
    mov rax, SYS_WRITE
    mov rdi, 2
    lea rsi, [error_open_msg]
    mov rdx, error_open_len
    syscall
    mov rax, SYS_EXIT
    mov rdi, 1
    syscall

; ============================================================================
; Data
; ============================================================================
.data

usage_msg:
    .asciz "tnC Bootstrap Compiler v0.1.0\nUsage: tnc_boot <input.tnc> [-o output]\n"
.equ usage_len, 71

default_output:
    .asciz "a.out"

error_open_msg:
    .asciz "Error: cannot open input file\n"
.equ error_open_len, 30
