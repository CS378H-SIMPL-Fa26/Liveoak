(** The literal bytes a program refers to: string literals, method names for the
    null-receiver abort, and the words [err] prints. Each distinct string is
    emitted once. *)

type t

val create : unit -> t

val push : t -> string -> Liveoak_wasm.Instr.t list
(** Push the literal's address and byte length. *)

val data : t -> Liveoak_wasm.Data.t list
