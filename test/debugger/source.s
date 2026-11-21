.file 1 "fixture.lo"
.text
.global _start
.type _start,@function
_start:
    xor %ebp, %ebp
    call outer
    mov $3, %ecx
repeat:
    dec %ecx
repeat_branch:
    jnz repeat
    mov %eax, %edi
    mov $60, %eax
    syscall
.size _start, .-_start

.type outer,@function
outer:
    push %rbp
    mov %rsp, %rbp
    sub $16, %rsp
.loc 1 10
outer_line:
    mov $42, %eax
.loc 1 11
call_site:
    call inner
.loc 1 12
after_inner:
    add $1, %eax
.loc 1 13
outer_end:
    leave
    ret
.size outer, .-outer

.type inner,@function
.loc 1 20
inner:
    push %rbp
    mov %rsp, %rbp
.loc 1 21
inner_body:
    add $1, %eax
.loc 1 22
inner_leave:
    leave
.loc 1 23
inner_return:
    ret
.size inner, .-inner
.data
.type sample,@object
.size sample,8
sample: .quad 123
.section .note.GNU-stack,"",@progbits
