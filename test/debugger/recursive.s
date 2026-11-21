.text
.global _start
.type _start,@function
_start:
    xor %ebp, %ebp
    xor %eax, %eax
    mov $3, %edi
    call recurse
    mov %eax, %edi
    mov $60, %eax
    syscall
.size _start, .-_start
.type recurse,@function
recurse:
    push %rbp
    mov %rsp, %rbp
    test %edi, %edi
    jz base
    dec %edi
recursive_call:
    call recurse
after_recursive:
    inc %eax
base:
    leave
    ret
.size recurse, .-recurse
.section .note.GNU-stack,"",@progbits
