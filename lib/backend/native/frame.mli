(** A function's stack frame, below [rbp]: homes for spilled values, the return
    slot, saves of the callee-saved registers it uses, and its shadow-stack
    frame for the collector.

    A pointer that is live just before some call is a root: it has a slot in the
    shadow frame, which is also its stack home. Any other value that is ever in
    its stack home has an ordinary one. The function has a shadow frame exactly
    when it has roots, and a return slot when it also returns a value, which
    must outlive the call that pops the shadow frame. *)

type t

val rooted : Mir.func -> Mir_liveness.t -> Mir.Vreg.t list
(** The roots, in the function's register order. *)

val create : Mir.func -> Mir_liveness.t -> Allocation.t -> t

val home : t -> Mir.Vreg.t -> X86.Address.t
(** A value's stack home. Raises [Invalid_argument] for one that has none. *)

val roots : t -> (Mir.Vreg.t * X86.Address.t) list
(** Every root with its slot. *)

val return_home : t -> X86.Address.t option
val saved_registers : t -> (Register.t * X86.Address.t) list
val size : t -> int

val shadow_frame : t -> X86.Address.t option
(** The shadow frame's header, when the function has roots. *)

val root_count : t -> int
