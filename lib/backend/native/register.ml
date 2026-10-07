type t =
  | Rax
  | Rcx
  | Rdx
  | Rbx
  | Rsp
  | Rbp
  | Rsi
  | Rdi
  | R8
  | R9
  | R10
  | R11
  | R12
  | R13
  | R14
  | R15

type width = W8 | W16 | W32 | W64

let name width register =
  let byte, word, dword, qword =
    match register with
    | Rax -> ("al", "ax", "eax", "rax")
    | Rcx -> ("cl", "cx", "ecx", "rcx")
    | Rdx -> ("dl", "dx", "edx", "rdx")
    | Rbx -> ("bl", "bx", "ebx", "rbx")
    | Rsp -> ("spl", "sp", "esp", "rsp")
    | Rbp -> ("bpl", "bp", "ebp", "rbp")
    | Rsi -> ("sil", "si", "esi", "rsi")
    | Rdi -> ("dil", "di", "edi", "rdi")
    | R8 -> ("r8b", "r8w", "r8d", "r8")
    | R9 -> ("r9b", "r9w", "r9d", "r9")
    | R10 -> ("r10b", "r10w", "r10d", "r10")
    | R11 -> ("r11b", "r11w", "r11d", "r11")
    | R12 -> ("r12b", "r12w", "r12d", "r12")
    | R13 -> ("r13b", "r13w", "r13d", "r13")
    | R14 -> ("r14b", "r14w", "r14d", "r14")
    | R15 -> ("r15b", "r15w", "r15d", "r15")
  in
  match width with W8 -> byte | W16 -> word | W32 -> dword | W64 -> qword
