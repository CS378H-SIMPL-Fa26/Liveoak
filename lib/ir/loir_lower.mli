val lower : Liveoak_sema.Typed_ast.t -> Layout.t -> Loir.t
(** Lowers source methods, constructors, and the entry function. Preamble
    intrinsics are supplied by the backend. *)
