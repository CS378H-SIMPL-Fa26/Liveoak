(** Where each virtual register lives: a list of pieces, each a set of sub-point
    ranges (see {!Mir_liveness.range}) with one location, a machine register or
    the register's stack home. The pieces of a register are disjoint, and a
    register is nowhere outside them. *)

type location = Register of Register.t | Stack
type piece = { ranges : Mir_liveness.range list; location : location }
type t

val callee_saved : Register.t list
(** [rbx], [r12]–[r15]: the registers a value may keep across a call. *)

val caller_saved : Register.t list
(** [rcx], [rsi], [rdi], [r8], [r9], [rdx], [rax]: free between calls; [rdx]
    and [rax] also between divisions. [r10] and [r11] are never allocated; the
    rewrite's fixups and reloads, moves between pieces and indirect calls use
    them. *)

val registers : Register.t list
(** The whole pool, caller-saved first. *)

val make : (Mir.Vreg.t * piece list) list -> t
(** Rejects a register outside the pool and pieces that overlap. *)

val spill_everything : Mir.func -> t
(** Every virtual register in its stack home at every sub-point. *)

val pieces : t -> Mir.Vreg.t -> piece list
(** In order of their first sub-point. *)

val location_at : t -> Mir.Vreg.t -> int -> location option
(** The location at a sub-point, or [None] where the register is nowhere. *)

val spilled : t -> Mir.Vreg.t -> bool
(** Whether the register is in its stack home anywhere. *)

val used_callee_saved : t -> Register.t list
(** Distinct assigned callee-saved registers, in pool order. *)
