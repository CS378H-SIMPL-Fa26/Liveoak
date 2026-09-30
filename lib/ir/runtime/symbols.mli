(** The linkage names of code LiveOak source declares.

    These are also spelled out in the backend's [Abi_constants]; the two must
    stay in step. Runtime symbols live in [Runtime]. *)

val method_ : Liveoak_sema.Typed_ast.Method_ref.t -> Loir.symbol

val constructor : Liveoak_sema.Typed_ast.Constructor_ref.t -> Loir.symbol
(** Constructors are named by arity, since LiveOak overloads them on it. *)

val start : Loir.symbol
(** The entry function: it constructs [Main] and calls its [main]. *)
