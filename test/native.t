The native backend lowers LOIR to Intel-syntax x86-64 and assigns every value
a stack home.  A program with seven arguments exercises overflow stack
arguments in addition to the six System V argument registers.

  $ printf 'class C () { int sum(int a, int b, int c, int d, int e, int f, int g) { return ((((((a + b) + c) + d) + e) + f) + g); } } class Main () { int main() { return (new C()).sum(1, 2, 3, 4, 5, 6, 7); } }\n' | liveoakc native-asm - | grep -E '^(\.intel_syntax|  push rax|  call r11|lo.user.C.sum:|  mov eax, DWORD PTR \[rbp\+16\])'
  .intel_syntax noprefix
  lo.user.C.sum:
    mov eax, DWORD PTR [rbp+16]
  push rax
  push rax
  call r11
