(** A function's stack frame, below [rbp]: homes for spilled values, the return
    slot, saves of the callee-saved registers it uses, and its shadow-stack
    frame for the collector.

    A pointer that is live at some call, or spilled, is a root: it has a slot in
    the shadow frame, which is also its home when it is spilled. Any other
    spilled value has an ordinary home. *)

type t

val create : Mir.func -> Mir_liveness.t -> Allocation.t -> t

val home : t -> Mir.Vreg.t -> X86.Address.t
(** A spilled value's home. Raises [Invalid_argument] for one in a register. *)

val roots : t -> (Mir.Vreg.t * X86.Address.t) list
(** Every root with its slot. *)

val return_home : t -> X86.Address.t option
val saved_registers : t -> (Register.t * X86.Address.t) list
val size : t -> int

val shadow_frame : t -> X86.Address.t option
(** The shadow frame's header, when the function has roots. *)

val root_count : t -> int
