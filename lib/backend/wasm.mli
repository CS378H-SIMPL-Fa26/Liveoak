(** LLVM-style WebAssembly assembly generation. Assemble the output with
    [clang --target=wasm32-unknown-unknown -c] to produce a relocatable object
    for linking with the LiveOak runtime. *)

open Liveoak_frontend
open Liveoak_sema

module String_pool : sig
  type t
  type literal = { label : string; byte_length : int }

  val create : unit -> t

  val add : t -> string -> literal
  (** Register literal bytes, reusing their label if already present. *)

  val literals : t -> (string * literal) list
end

module Expr : sig
  type t

  val create : Typed_ast.expr -> t

  val to_string : String_pool.t -> t -> string
  (** Emit the expression, registering string literals in the supplied pool. *)
end

module Stmt : sig
  type t

  val create : Typed_ast.stmt -> t

  val to_string : String_pool.t -> break_depth:int option -> t -> string
  (** [break_depth] is the enclosing loop's exit-label depth, or [None] outside
      a loop. *)

  module Block : sig
    type t

    val create : Typed_ast.block -> t
    val to_string : String_pool.t -> break_depth:int option -> t -> string
  end
end

module Method_decl : sig
  type t

  val create : Typed_ast.method_decl -> t
  val to_string : String_pool.t -> t -> string
end

module Program : sig
  type t

  val create : Typed_ast.method_decl list -> t
  val to_string : t -> string
end

type t

val create : Typed_ast.t -> Symtab.t -> t
(** [create typed_ast symbol_table] prepares [typed_ast] for assembly emission.
    The symbol table remains available to later backend stages. *)

val to_string : t -> string
(** Emit LLVM-style Wasm assembly (.s), including functions and literal data. *)

val write : out_channel -> t -> unit
(** [write channel wasm] writes assembly text to [channel]. *)
