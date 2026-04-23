; ============================================================================
; tnC Stage 0 Assembler — Written in x86-64 Assembly
; ============================================================================
;
; This is the reference implementation of the Stage 0 assembler.
; It reads x86-64 assembly source and produces ELF binaries.
;
; Build with:  hex1 < tnc_asm.hex1 > tnc_asm  (or: hex0 < tnc_asm_flat.hex)
;              (assembled by hex1, the hex-with-labels tool built by hex0)
;
; Usage:  ./tnc_asm input.asm > output
;
; Syscalls used: read(0), write(1), open(2), close(3), brk(12), exit(60)
; ============================================================================

.equ SYS_READ,    0
.equ SYS_WRITE,   1
.equ SYS_OPEN,    2
.equ SYS_CLOSE,   3
.equ SYS_BRK,     12
.equ SYS_EXIT,    60

.equ O_RDONLY,     0
.equ STDOUT,       1
.equ STDERR,       2

.equ INPUT_BUF,    0x00000     ; offset from heap base
.equ OUTPUT_BUF,   0x10000     ; 64KB
.equ LABEL_TAB,    0x20000     ; label table
.equ FIXUP_TAB,    0x30000     ; fixup table
.equ TEMP_BUF,     0x38000     ; temp workspace
.equ HEAP_SIZE,    0x40000     ; total 256KB

.equ MAX_LABELS,   1024
.equ MAX_FIXUPS,   1024
.equ LABEL_ENTRY,  72          ; 64 bytes name + 8 bytes address
.equ FIXUP_ENTRY,  80          ; 64 name + 8 offset + 4 section + 4 type

.equ TEXT_FILE_OFF, 0x1000
.equ TEXT_VADDR,    0x401000
.equ DATA_VADDR,    0x402000

.text
.global _start

_start:
    ; Save stack
    mov rbp, rsp

    ; Check argc >= 2
    cmp qword [rbp], 2
    jge has_argument
    ; Print usage and exit
    mov rax, SYS_WRITE
    mov rdi, STDERR
    lea rsi, [usage_msg]
    mov rdx, usage_msg_len
    syscall
    mov rax, SYS_EXIT
    mov rdi, 1
    syscall

has_argument:
    ; Open input file (argv[1])
    mov rdi, [rbp + 16]        ; argv[1]
    mov rax, SYS_OPEN
    xor rsi, rsi               ; O_RDONLY
    xor rdx, rdx
    syscall
    mov r12, rax               ; save fd

    ; Check for error
    cmp rax, 0
    jge file_opened
    mov rax, SYS_WRITE
    mov rdi, STDERR
    lea rsi, [error_open_msg]
    mov rdx, error_open_len
    syscall
    mov rax, SYS_EXIT
    mov rdi, 1
    syscall

file_opened:
    ; Allocate heap using brk
    mov rax, SYS_BRK
    xor rdi, rdi
    syscall
    mov r13, rax               ; heap_base

    lea rdi, [r13 + HEAP_SIZE]
    mov rax, SYS_BRK
    syscall

    ; Read input file into INPUT_BUF
    mov rdi, r12               ; fd
    mov rax, SYS_READ
    lea rsi, [r13 + INPUT_BUF]
    mov rdx, 0x10000           ; max 64KB
    syscall
    mov r14, rax               ; input_len

    ; Close input file
    mov rdi, r12
    mov rax, SYS_CLOSE
    syscall

    ; Initialize state
    ; r13 = heap_base
    ; r14 = input_len
    ; r15 = 0 (will be output pos, label count, etc.)

    ; Zero out label and fixup counts
    xor r15, r15               ; label_count = 0
    mov qword [r13 + FIXUP_TAB - 8], 0  ; fixup_count = 0

    ; === Pass 1: Collect labels, estimate sizes ===
    xor rbx, rbx               ; input cursor = 0
    mov qword [r13 + TEMP_BUF], 0  ; current_text_offset = 0
    mov qword [r13 + TEMP_BUF + 8], 0  ; current_data_offset = 0
    mov byte [r13 + TEMP_BUF + 16], 0   ; current_section = 0 (text)

pass1_loop:
    cmp rbx, r14
    jge pass1_done

    ; Find end of current line
    mov rcx, rbx
find_eol_p1:
    cmp rcx, r14
    jge found_eol_p1
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rcx]
    cmp rax, 10                ; '\n'
    je found_eol_p1
    inc rcx
    jmp find_eol_p1

found_eol_p1:
    ; Line is from rbx to rcx-1
    ; Skip whitespace at start
    mov rdi, rbx
skip_ws_p1:
    cmp rdi, rcx
    jge line_empty_p1
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 32
    je inc_ws_p1
    cmp rax, 9
    je inc_ws_p1
    jmp ws_done_p1
inc_ws_p1:
    inc rdi
    jmp skip_ws_p1

ws_done_p1:
    ; Check for empty line or comment
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 59               ; ';'
    je line_empty_p1
    cmp rax, 35               ; '#'
    je line_empty_p1

    ; Check for label (search for ':' in line)
    mov rsi, rdi
check_label_p1:
    cmp rsi, rcx
    jge not_label_p1
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rsi]
    cmp rax, 58               ; ':'
    je is_label_p1
    cmp rax, 32               ; space breaks label check
    je not_label_p1
    inc rsi
    jmp check_label_p1

is_label_p1:
    ; Record label: name from rdi to rsi-1, addr = current text offset
    ; Store in label table
    push rcx
    push rbx

    ; Calculate label entry address
    mov rax, r15               ; label_count
    imul rax, LABEL_ENTRY
    lea rdx, [r13 + LABEL_TAB]
    add rdx, rax               ; entry address

    ; Copy label name
    mov rcx, rsi
    sub rcx, rdi               ; name length
    cmp rcx, 63
    jle name_ok_p1
    mov rcx, 63
name_ok_p1:
    push rdi
    lea rsi, [r13 + INPUT_BUF + rdi]  ; This should be computed differently
    ; Actually need: r13 + INPUT_BUF + rdi
    pop rdi
    push rcx
    xor rax, rax
copy_name_p1:
    cmp rax, rcx
    jge name_copied_p1
    push rdx
    lea rdx, [r13 + INPUT_BUF]
    movzx rbx, byte [rdx + rdi]
    pop rdx
    mov byte [rdx + rax], bl
    inc rax
    inc rdi
    jmp copy_name_p1

name_copied_p1:
    pop rcx
    mov byte [rdx + rcx], 0   ; null terminate

    ; Store current address
    cmp byte [r13 + TEMP_BUF + 16], 0
    jne label_in_data_p1
    mov rax, [r13 + TEMP_BUF]      ; text offset
    add rax, TEXT_VADDR
    jmp store_label_addr_p1
label_in_data_p1:
    mov rax, [r13 + TEMP_BUF + 8]  ; data offset
    add rax, DATA_VADDR
store_label_addr_p1:
    mov [rdx + 64], rax        ; store address at offset 64

    inc r15                    ; label_count++

    pop rbx
    pop rcx
    jmp line_empty_p1          ; skip rest of label line for now

not_label_p1:
    ; Check for directive
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 46               ; '.'
    je handle_directive_p1

    ; Instruction — estimate size (conservatively 7 bytes)
    add qword [r13 + TEMP_BUF], 7
    jmp line_empty_p1

handle_directive_p1:
    ; Check for .text, .data, .byte, etc.
    ; For now, just increment position for data directives
    ; .text / .data switch section
    ; .byte = 1, .word = 2, .dword = 4, .qword = 8
    ; .ascii/.asciz = string length + optional null

    ; Simple handling: skip .text/.data/.global/.equ
    ; For .byte add 1, .word add 2, .dword add 4, .qword add 8
    add qword [r13 + TEMP_BUF], 4  ; conservative estimate
    jmp line_empty_p1

line_empty_p1:
    ; Move to next line
    lea rbx, [rcx + 1]
    jmp pass1_loop

pass1_done:

    ; === Pass 2: Generate code ===
    ; For this minimal assembler, we output directly

    ; Write ELF header to output buffer
    lea rdi, [r13 + OUTPUT_BUF]
    call write_elf_header

    ; Set output position to TEXT_FILE_OFF (0x1000)
    mov qword [r13 + TEMP_BUF + 24], TEXT_FILE_OFF  ; out_pos
    mov byte [r13 + TEMP_BUF + 16], 0               ; section = text

    ; Process lines again
    xor rbx, rbx              ; input cursor

pass2_loop:
    cmp rbx, r14
    jge pass2_done

    ; Find end of line
    mov rcx, rbx
find_eol_p2:
    cmp rcx, r14
    jge found_eol_p2
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rcx]
    cmp rax, 10
    je found_eol_p2
    inc rcx
    jmp find_eol_p2

found_eol_p2:
    ; Skip whitespace
    mov rdi, rbx
skip_ws_p2:
    cmp rdi, rcx
    jge next_line_p2
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 32
    je inc_ws_p2
    cmp rax, 9
    je inc_ws_p2
    jmp ws_done_p2
inc_ws_p2:
    inc rdi
    jmp skip_ws_p2

ws_done_p2:
    ; Skip empty/comment lines
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 59
    je next_line_p2
    cmp rax, 35
    je next_line_p2

    ; Skip labels (already recorded in pass 1)
    mov rsi, rdi
check_label_p2:
    cmp rsi, rcx
    jge not_label_p2
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rsi]
    cmp rax, 58
    je next_line_p2           ; skip label lines
    cmp rax, 32
    je not_label_p2
    inc rsi
    jmp check_label_p2

not_label_p2:
    ; Handle directive or instruction
    lea rax, [r13 + INPUT_BUF]
    movzx rax, byte [rax + rdi]
    cmp rax, 46
    je handle_directive_p2

    ; Encode instruction (minimal: mov, add, sub, cmp, syscall, ret, jmp, je, jne, push, pop, xor, call)
    ; For the bootstrap, we support a minimal set
    ; The line starts at rdi, ends at rcx
    ; Parse mnemonic and operands

    ; TODO: Full instruction encoding goes here
    ; For now, emit a NOP as placeholder
    mov rax, [r13 + TEMP_BUF + 24]  ; out_pos
    lea rdx, [r13 + OUTPUT_BUF]
    mov byte [rdx + rax], 0x90      ; NOP
    inc qword [r13 + TEMP_BUF + 24]
    jmp next_line_p2

handle_directive_p2:
    ; Handle .text, .data, .byte, etc.
    ; (simplified for bootstrap)
    jmp next_line_p2

next_line_p2:
    lea rbx, [rcx + 1]
    jmp pass2_loop

pass2_done:
    ; Patch ELF header with correct sizes
    lea rdi, [r13 + OUTPUT_BUF]
    mov rax, [r13 + TEMP_BUF + 24]  ; final output size
    ; Patch p_filesz and p_memsz in program header
    mov [rdi + 96], rax        ; p_filesz (offset 64+32)
    add rax, 0x10000
    mov [rdi + 104], rax       ; p_memsz (offset 64+40)

    ; Write output to stdout
    mov rdx, [r13 + TEMP_BUF + 24]  ; total bytes
    mov rax, SYS_WRITE
    mov rdi, STDOUT
    lea rsi, [r13 + OUTPUT_BUF]
    syscall

    ; Exit success
    mov rax, SYS_EXIT
    xor rdi, rdi
    syscall

; ============================================================================
; write_elf_header: Write a minimal ELF header + program header
; Input: rdi = output buffer pointer
; ============================================================================
write_elf_header:
    push rdi

    ; ELF magic
    mov byte [rdi + 0], 0x7f
    mov byte [rdi + 1], 0x45   ; 'E'
    mov byte [rdi + 2], 0x4c   ; 'L'
    mov byte [rdi + 3], 0x46   ; 'F'
    mov byte [rdi + 4], 2      ; 64-bit
    mov byte [rdi + 5], 1      ; little-endian
    mov byte [rdi + 6], 1      ; version

    ; e_type = ET_EXEC
    mov word [rdi + 16], 2
    ; e_machine = x86-64
    mov word [rdi + 18], 0x3e
    ; e_version
    mov dword [rdi + 20], 1
    ; e_entry (default: TEXT_VADDR)
    mov qword [rdi + 24], TEXT_VADDR
    ; e_phoff = 64
    mov qword [rdi + 32], 64
    ; e_ehsize = 64
    mov word [rdi + 52], 64
    ; e_phentsize = 56
    mov word [rdi + 54], 56
    ; e_phnum = 1
    mov word [rdi + 56], 1

    ; Program header at offset 64
    lea rsi, [rdi + 64]
    ; p_type = PT_LOAD
    mov dword [rsi + 0], 1
    ; p_flags = RWX
    mov dword [rsi + 4], 7
    ; p_offset = 0
    mov qword [rsi + 8], 0
    ; p_vaddr = 0x400000
    mov qword [rsi + 16], 0x400000
    ; p_paddr = 0x400000
    mov qword [rsi + 24], 0x400000
    ; p_filesz = (patched later)
    ; p_memsz = (patched later)
    ; p_align = 0x1000
    mov qword [rsi + 48], 0x1000

    pop rdi
    ret

; ============================================================================
; Data section
; ============================================================================
.data

usage_msg:
    .asciz "Usage: tnc_asm <input.asm>\n"
.equ usage_msg_len, 28

error_open_msg:
    .asciz "Error: cannot open file\n"
.equ error_open_len, 24
