(** The symbol table produced by name resolution and consumed by the type
    checker. *)

open Liveoak_support
open Liveoak_frontend

type var_kind = Formal | Local

type binding = { kind : var_kind; slot : int; ty : Ast.ty; loc : Loc.t }
(** [slot] indexes one frame per body: formals first, in declaration order, then
    locals in hoisted order. *)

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

val vars : scope -> (string * binding) list
(** Every binding of a body, in slot order. *)

val dump : Format.formatter -> t -> unit
