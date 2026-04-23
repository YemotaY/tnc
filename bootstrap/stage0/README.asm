; ============================================================================
; tnC Stage 0 — Hex Seed Assembler
; ============================================================================
;
; This file documents the assembler in human-readable annotated form.
; The actual binary is built by hex1 from a hex1-format source file,
; or by hex0 from a flat hex file (tnc_asm_flat.hex).
;
; This is a MINIMAL x86-64 Linux ELF assembler. It reads assembly source
; from a file (argv[1]) and writes an ELF binary to stdout.
;
; Supported instructions (sufficient to write Stage 1):
;   mov reg, reg          mov reg, imm64        mov reg, [reg+off]
;   mov [reg+off], reg    movzx reg, byte[reg]  add reg, reg
;   sub reg, reg          imul reg, reg         and reg, reg
;   or reg, reg           xor reg, reg          shl reg, imm8
;   shr reg, imm8         cmp reg, reg          cmp reg, imm32
;   test reg, reg         jmp label             je label
;   jne label             jl label              jge label
;   jle label             jg label              call label
;   ret                   push reg              pop reg
;   syscall               nop                   neg reg
;   not reg               inc reg               dec reg
;   lea reg, [reg+off]    cdq/cqo              idiv reg
;   xchg reg, reg         sete reg8             setne reg8
;   setl reg8             setg reg8             setle reg8
;   setge reg8
;
; Registers: rax rcx rdx rbx rsp rbp rsi rdi r8-r15
; Also: eax ecx edx ebx esp ebp esi edi (32-bit forms)
; Also: al cl dl bl (8-bit forms)
;
; Directives:
;   label:                define a label
;   .data                 switch to data section
;   .text                 switch to text section
;   .byte <val>           emit byte
;   .word <val>           emit 16-bit value
;   .dword <val>          emit 32-bit value
;   .qword <val>          emit 64-bit value
;   .ascii "string"       emit string bytes
;   .asciz "string"       emit null-terminated string
;   .zero <count>         emit zero bytes
;   .equ name, value      define a constant
;   .global name          mark symbol as global
;
; ============================================================================
; Memory layout at runtime:
;   0x400000  ELF header + program headers (we output these first)
;   0x401000  .text section (code)
;   0x402000  .data section (data)
;
; Internal buffers (in .bss via brk):
;   input_buf:   64KB    source file contents
;   output_buf:  64KB    output binary
;   labels:      4KB     label name/offset table
;   fixups:      4KB     forward reference fixup table
; ============================================================================

; See hex0_x86-64.hex for the hex0 trust anchor.
; See hex1_x86-64.hex for the hex1 label-aware hex tool.
; See tnc_asm.asm for the assembler reference implementation.
; See build_seed.sh for how to build the entire chain.
