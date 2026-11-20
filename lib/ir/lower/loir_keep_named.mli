(** The debug build's view of variables: every variable the source names stays
    live, and a GC root, until its function leaves, so a debugger can read it
    anywhere in the function.

    The requirement is stated in the IR, as a [Keep_alive] of the function's
    [named] variables before every [Ret] and [Abort]. Every later analysis sees
    it as an ordinary use; none of them knows about debug builds. Without this
    pass the instruction never appears, so the optimized build is unaffected. *)

val func : Loir.Func.t -> Loir.Func.t
(** A function with no named variables is returned unchanged. *)

val pass : (Loir.t, Loir.t) Liveoak_support.Pass.t
