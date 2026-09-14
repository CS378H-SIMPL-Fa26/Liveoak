(** The literal bytes a program refers to, gathered before emission: its string
    literals, the method names the null-receiver abort prints, and the words
    [err] prints. Each distinct string is emitted once. *)

open Liveoak_sema

type t

val of_program : Typed_ast.t -> t

val push : t -> string -> Wasm.Body.t
(** Push the literal's address and byte length. *)

val data : t -> Wasm.Data.t list
