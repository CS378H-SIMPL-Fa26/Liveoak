(** The data section for the strings a program refers to: its string literals,
    the method names the null-receiver abort prints, and the words [err] prints,
    one object per distinct string, at the symbol [Abi_constants.literal_symbol]
    gives its bytes. *)

val data : Liveoak_sema.Typed_ast.t -> Wasm.Data.t list
