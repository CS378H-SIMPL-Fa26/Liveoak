(** Where each virtual register lives for the whole function: a machine
    register, or its stack home. *)

type location = Register of Register.t | Stack
type t

val callee_saved : Register.t list
(** [rbx], [r12]–[r15]: the registers a value may keep across a call. *)

val caller_saved : Register.t list
(** [rcx], [rsi], [rdi], [r8], [r9]: free between calls. [rax], [rdx], [r10] and
    [r11] are never allocated; division, call results and the rewrite's fixups
    and reloads use them. *)

val registers : Register.t list
(** The whole pool, caller-saved first. *)

val spill_everything : Mir.func -> t
val location : t -> Mir.Vreg.t -> location

val assign : t -> Mir.Vreg.t -> Register.t -> t
(** Rejects an unknown virtual register and a register outside the pool. *)

val spill : t -> Mir.Vreg.t -> t

val used_callee_saved : t -> Register.t list
(** Distinct assigned callee-saved registers, in pool order. *)
