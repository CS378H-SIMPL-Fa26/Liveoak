(** The debug build's view of variables: every variable the source names is
    live, and a GC root, at every point of its function, so a debugger can read
    it anywhere: before its first assignment, and between a last read and the
    assignment that replaces the value.

    The requirement is stated in the IR, as one [Keep_alive] of the function's
    source variables at its entry. Every later analysis honours it as it honours
    any [Keep_alive]; none of them knows about debug builds. Without this pass
    the instruction never appears, so the optimized build is unaffected. *)

val func : Loir.Func.t -> Loir.Func.t
(** A function the compiler made up is returned unchanged. *)

val pass : (Loir.t, Loir.t) Liveoak_support.Pass.t
