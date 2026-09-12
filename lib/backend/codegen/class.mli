(** A class contributes its methods and constructors to the text section and its
    name, pointer offsets, vtable and descriptor to the data. *)

module T := Liveoak_sema.Typed_ast
open Wasm

val declarations : T.Class.t -> Decl.t list
val functions : Classes.t -> Literals.t -> T.Class.t -> Func.t list
val data : Classes.t -> T.Class.t -> Data.t list
