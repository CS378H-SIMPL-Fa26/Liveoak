val lower : ?debug:bool -> Dast.t -> Layout.t -> (Loir.t, Lower_error.t) result
(** Lowers source methods, constructors, and the entry function. Preamble
    intrinsics are supplied by the backend. An error reports a broken invariant
    rather than a fault in the program being compiled; see [Lower_error]. *)

val pass : (Dast.t * Layout.t, Loir.t) Liveoak_support.Pass.t
(** [lower] as a pipeline pass. A lowering error is reported as [E_INTERNAL]. *)

val debug_pass : (Dast.t * Layout.t, Loir.t) Liveoak_support.Pass.t
