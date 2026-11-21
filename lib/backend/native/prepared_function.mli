type t
(** A function ready for register allocation: its unreachable blocks removed,
    its instructions selected, and the liveness of that machine code. *)

type error = Cfg_errors of Liveoak_ir.Loir_cfg.error list

val create : literals:string list -> Liveoak_ir.Loir.Func.t -> (t, error) result
(** Validates the original control-flow graph before pruning it. *)

val func : t -> Mir.func
val variables : t -> (string * Mir.Vreg.t) list
val cfg : t -> Liveoak_ir.Loir_cfg.t
val liveness : t -> Mir_liveness.t
val pp_error : Format.formatter -> error -> unit
