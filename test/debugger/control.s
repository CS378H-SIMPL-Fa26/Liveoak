.text
.global _start
_start:
    nop
after_nop:
    mov $42, %eax
after_mov:
    cmp $42, %eax
conditional:
    jne fail
not_taken:
    je taken
skipped:
    ud2
taken:
    call callee
after_call:
    cmp $43, %eax
check_result:
    jne fail
exit_setup:
    mov $60, %eax
exit_code:
    mov $7, %edi
exit_instruction:
    syscall
callee:
    inc %eax
callee_return:
    ret
fail:
    mov $60, %eax
    mov $99, %edi
    syscall
.section .note.GNU-stack,"",@progbits
