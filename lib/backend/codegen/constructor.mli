(** A constructor is a function taking the freshly allocated [this] first and
    returning nothing; a delegation runs before its own body. *)

module T := Liveoak_sema.Typed_ast
module Layout := Liveoak_ir.Layout

val emit :
  Layout.t -> Literals.t -> owner:string -> T.Constructor.t -> Wasm.Func.t
