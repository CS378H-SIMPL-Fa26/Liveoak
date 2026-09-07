open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Sexplib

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
  val sexp_of_t : t -> Sexp.t
end

module Method_decl : sig
  type t
  val sexp_of_t : t -> Sexp.t
end

module Program : sig
  type t
  val sexp_of_t : t -> Sexp.t
end

type t

val create : Symtab.t -> t
