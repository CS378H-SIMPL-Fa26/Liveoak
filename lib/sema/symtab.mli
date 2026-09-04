(** The symbol table produced by name resolution and consumed by the type
    checker. *)

open Liveoak_support
open Liveoak_frontend

type var_kind =
  | Formal of int  (** position in the formal list *)
  | Local of int  (** slot in hoisted declaration order *)

type binding = { kind : var_kind; ty : Ast.ty; loc : Loc.t }
type func_sig = { formals : Ast.ty list; ret : Ast.ty; floc : Loc.t }

type scope
(** One body's namespace: name -> binding. *)

type body_key

val key_of_method : Ast.method_decl -> body_key

type t

val empty : t
val add_func : t -> string -> func_sig -> t
val add_body : t -> body_key -> scope -> t
val lookup_func : t -> string -> func_sig option
val scope_of : t -> body_key -> scope
val empty_scope : scope
val bind : scope -> string -> binding -> scope
val lookup_var : scope -> string -> binding option
val dump : Format.formatter -> t -> unit
