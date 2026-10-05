(** Physical register families. Width selects a view of the same register. Byte
    views use low bytes only; high-byte registers are not exposed. *)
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

val name : width -> t -> string
