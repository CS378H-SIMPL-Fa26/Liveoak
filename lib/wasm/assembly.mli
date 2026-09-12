(** One relocatable object, as LLVM's wasm32 assembler reads it. *)

type t = {
  declarations : Decl.t list;
  functions : Func.t list;
  data : Data.t list;
}

val to_string : t -> string
(** Declarations, then functions, then data, in the order given. *)
