; ============================================================================
; hex0 — The Trust Root of tnC
; ============================================================================
; This is the REFERENCE ASSEMBLY for the hex0 seed binary.
; The actual binary is in hex0_x86-64.hex as hand-verified hex bytes.
;
; WHAT IT DOES:
;   Reads hex characters from stdin, outputs raw bytes to stdout.
;   Two hex chars = one byte. Skips whitespace and '#' comment lines.
;   This is the ONLY binary in the trust chain that isn't produced by
;   a tnC tool. It's small enough (~180 bytes of code) to audit by hand.
;
; REGISTER CONVENTION:
;   r12 = stashed high nybble (-1 means empty)
;
; SYSCALL CONVENTION (Linux x86-64):
;   rax = syscall number
;   rdi = arg1, rsi = arg2, rdx = arg3
;   return in rax
;   Clobbers: rcx, r11
;
; SYSCALLS USED:
;   0  = sys_read(fd, buf, count)
;   1  = sys_write(fd, buf, count)
;   60 = sys_exit(code)

BITS 64
ORG 0x400078            ; Entry point (after ELF+PHDR headers)

_start:
    mov r12, -1         ; no stashed nybble

read_loop:
    ; Read 1 byte from stdin
    sub rsp, 8          ; buffer on stack
    xor eax, eax        ; sys_read = 0
    xor edi, edi        ; fd = stdin = 0
    mov rsi, rsp        ; buf
    mov edx, 1          ; count
    syscall
    test rax, rax
    jle exit_ok         ; EOF or error → done
    movzx eax, byte [rsp]
    add rsp, 8

    ; Skip '#' comment lines
    cmp al, '#'
    jne .not_comment

.skip_comment:
    sub rsp, 8
    xor eax, eax
    xor edi, edi
    mov rsi, rsp
    mov edx, 1
    syscall
    test rax, rax
    jle exit_ok
    movzx eax, byte [rsp]
    add rsp, 8
    cmp al, 0x0A        ; newline?
    jne .skip_comment
    jmp read_loop

.not_comment:
    ; Skip whitespace
    cmp al, ' '
    je read_loop
    cmp al, 0x09        ; tab
    je read_loop
    cmp al, 0x0A        ; newline
    je read_loop
    cmp al, 0x0D        ; carriage return
    je read_loop

    ; Convert hex char → nybble (0-15)
    cmp al, '9'
    jle .is_digit
    cmp al, 'F'
    jle .is_upper
    ; lowercase a-f
    sub al, 0x57        ; 'a' - 10 = 0x57
    jmp .have_nybble
.is_upper:
    sub al, 0x37        ; 'A' - 10 = 0x37
    jmp .have_nybble
.is_digit:
    sub al, '0'

.have_nybble:
    ; al = nybble value 0x0-0xF
    cmp r12, -1
    jne .combine
    ; First nybble → stash as high
    mov r12d, eax
    jmp read_loop

.combine:
    ; Second nybble → combine and write
    ; byte = (r12 << 4) | al
    mov cl, 4
    shl r12d, cl
    or r12d, eax
    ; Write 1 byte to stdout
    sub rsp, 8
    mov [rsp], r12b
    mov eax, 1          ; sys_write
    mov edi, 1          ; fd = stdout
    mov rsi, rsp        ; buf
    mov edx, 1          ; count
    syscall
    add rsp, 8
    mov r12, -1         ; reset stash
    jmp read_loop

exit_ok:
    xor edi, edi        ; exit code 0
    mov eax, 60         ; sys_exit
    syscall
