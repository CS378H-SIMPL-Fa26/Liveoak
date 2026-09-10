(** Binary WebAssembly generation.

    The emitted bytes form a relocatable WebAssembly object file suitable for
    linking with the LiveOak runtime using [wasm-ld]. *)

open Liveoak_frontend
open Liveoak_sema

module Var_decl : sig
  type t

  val create : Typed_ast.var -> t
end

module Expr : sig
  type t

  val create : Typed_ast.expr -> t
end

module Stmt : sig
  type t

  val create : Typed_ast.stmt -> t

  module Block : sig
    type t

    val create : Typed_ast.block -> t
  end
end

module Method_decl : sig
  type t

  val create : Typed_ast.method_decl -> t
end

module Program : sig
  type t

  val create : Typed_ast.method_decl list -> t
end

type t

val create : Typed_ast.t -> Symtab.t -> t
(** [create typed_ast symbol_table] prepares [typed_ast] for binary emission.
    The symbol table remains available to later backend stages. *)

val to_bytes : t -> bytes
(** Encode an ABI-compliant relocatable WebAssembly object file. *)

val write : out_channel -> t -> unit
(** [write channel wasm] writes the encoded object file to [channel]. *)
