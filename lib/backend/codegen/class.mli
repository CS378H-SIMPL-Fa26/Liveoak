(** A class contributes its methods and constructors to the text section and its
    name, pointer offsets, vtable and descriptor to the data. *)

module T := Liveoak_sema.Typed_ast
module Layout := Liveoak_ir.Layout
open Wasm

val functions : Layout.t -> Literals.t -> T.Class.t -> Func.t list
val data : Layout.t -> T.Class.t -> Data.t list
