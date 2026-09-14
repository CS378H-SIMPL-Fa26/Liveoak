(** A method is a function taking [this] first. *)

module T := Liveoak_sema.Typed_ast
module Layout := Liveoak_ir.Layout

val emit : Layout.t -> Literals.t -> owner:string -> T.Method.t -> Wasm.Func.t
(** A source body is emitted as written. The preamble's intrinsic bodies call
    the runtime: Input reads through it, Output prints through it for stdout and
    through the host's stderr import otherwise. *)
