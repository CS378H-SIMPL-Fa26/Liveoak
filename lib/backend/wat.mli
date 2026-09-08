open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Sexplib

val integer_helpers : Sexp.t list
(** Wasm helper functions implementing LiveOak's total integer rules: **)

module Var_decl : sig
  type t

  val sexp_of_t : t -> Sexp.t
end

module Expr : sig
  type t

  val sexp_of_t : t -> Sexp.t
end

module Stmt : sig
  type t
  val create : Typed_ast.stmt -> t
  val sexp_of_t : t -> Sexp.t

  module Block : sig
    type nonrec t = t Nonempty.t
    val create : Typed_ast.block -> t
    val sexp_of_t : t -> Sexp.t list
  end
end

module Method_decl : sig
  type t

  val create : Typed_ast.method_decl -> t
  val sexp_of_t : t -> Sexp.t
end

module Program : sig
  type t

  val create : Typed_ast.method_decl list -> t
  val sexp_of_t : t -> Sexp.t
end

type t

val create : Typed_ast.t -> Symtab.t -> t
val sexp_of_t : t -> Sexp.t
