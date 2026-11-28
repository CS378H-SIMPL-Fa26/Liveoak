(** The linkage names of the code a LiveOak program becomes, whether the source
    declares it or the compiler synthesizes it.

    These are also spelled out in the backend's [Abi_constants]; the two must
    stay in step. Runtime symbols live in [Runtime]. *)

val method_ : Liveoak_sema.Typed_ast.Method_ref.t -> Loir.symbol

val constructor : Liveoak_sema.Typed_ast.Constructor_ref.t -> Loir.symbol
(** Constructors are named by arity, since LiveOak overloads them on it. *)

val start : Loir.symbol
(** The entry function: it constructs [Main] and calls its [main]. *)

val generator_class : Loir.Generator.t -> Loir.class_name
(** The class whose objects hold one generator method's suspended state. *)

val generator_resume : Loir.Generator.t -> Loir.symbol
(** The function that runs that method's body. Every generator carries its
    address, so resuming needs no vtable. *)
