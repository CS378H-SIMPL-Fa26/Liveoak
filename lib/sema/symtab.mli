(** The symbol table produced by name resolution and consumed by the type
    checker. *)

open Liveoak_support
open Liveoak_frontend

module Binding : sig
  type var_kind = Formal | Local

  type t = { kind : var_kind; slot : int; ty : Ast.ty; loc : Loc.t }
  (** [slot] indexes one frame per body: formals first, in declaration order,
      then locals in hoisted order. *)

  val create : kind:var_kind -> slot:int -> ty:Ast.ty -> loc:Loc.t -> t
end

module Method_sig : sig
  type t = { owner : string; formals : Ast.ty list; ret : Ast.ty; loc : Loc.t }

  val create :
    owner:string -> formals:Ast.ty list -> ret:Ast.ty -> loc:Loc.t -> t
end

module Field : sig
  type t = { index : int; ty : Ast.ty; loc : Loc.t }
  (** Logical object-field index, not an invocation-frame slot. *)

  val create : index:int -> ty:Ast.ty -> loc:Loc.t -> t
end

module Constructor_sig : sig
  type t = { formals : Ast.ty list; loc : Loc.t }

  val create : formals:Ast.ty list -> loc:Loc.t -> t
end

module Method_scope : sig
  type t
  (** One method or constructor body's namespace: name -> binding. *)

  val empty : t
  val add_binding : t -> var_name:string -> Binding.t -> t
  val get_binding : t -> var_name:string -> Binding.t option

  val get_all : t -> (string * Binding.t) list
  (** every binding of a method's scope, in slot order *)
end

module Class_scope : sig
  type t
  (** One class' namespace: fields, constructors, and methods *)

  val empty : t
  val add_constructor : t -> formals:Ast.ty list -> loc:Loc.t -> t

  val add_method :
    t -> name:string -> signature:Method_sig.t -> scope:Method_scope.t -> t

  val add_field : t -> field_name:string -> Field.t -> t
  val get_field : t -> field_name:string -> Field.t option

  val get_fields : t -> (string * Field.t) list
  (** Fields in declaration/index order. *)

  val get_constructor_sig : t -> arity:int -> Constructor_sig.t option
  val get_constructor_scope : t -> arity:int -> Method_scope.t option

  val set_constructor_scope : t -> arity:int -> Method_scope.t -> t
  (** Requires a previously registered constructor. *)

  val set_delegation : t -> arity:int -> target:int -> t
  (** Both arities belong to the enclosing class; requires a registered source.
  *)

  val get_delegation : t -> arity:int -> int option

  val get_constructors : t -> (int * Constructor_sig.t * Method_scope.t) list
  (** Constructors in declaration order. *)

  val get_method_sig : t -> name:string -> Method_sig.t option
  val get_method_scope : t -> name:string -> Method_scope.t option

  val get_methods : t -> (string * Method_sig.t * Method_scope.t) list
  (** Methods in declaration order. Updating a scope retains this order. *)
end

module Global : sig
  type t = In | Out | Err

  val name : t -> string
  val ty : t -> Ast.ty
  val find : string -> t option
end

module Resolved_binding : sig
  (** Field bindings carry their enclosing class name. *)

  type t = Frame of Binding.t | Field of string * Field.t | Global of Global.t
end

type t

val empty : t
(** Includes Input/Output classes, with no user-callable constructors. *)

val for_classes : unit -> t
(** The same preamble, selecting the LO-3 dump even for an empty program. *)

val add_class : t -> name:string -> loc:Loc.t -> Class_scope.t -> t
val get_class : t -> name:string -> Class_scope.t option

val get_classes : t -> (string * Loc.t * Class_scope.t) list
(** Preamble first, then user classes in source order. *)

val lookup_instance :
  t ->
  owner:string ->
  scope:Method_scope.t ->
  name:string ->
  Resolved_binding.t option
(** Frame bindings, then enclosing fields, then preamble globals. *)

(** Compatibility API for LO-2; removed with its consumers in commit 3. *)

type var_kind = Binding.var_kind = Formal | Local

type binding = Binding.t = {
  kind : var_kind;
  slot : int;
  ty : Ast.ty;
  loc : Loc.t;
}

type func_sig = { formals : Ast.ty list; ret : Ast.ty; floc : Loc.t }
type scope
type body_key

val key_of_method : Ast.method_decl -> body_key
val add_func : t -> string -> func_sig -> t
val add_body : t -> body_key -> scope -> t
val lookup_func : t -> string -> func_sig option
val scope_of : t -> body_key -> scope
val empty_scope : scope
val bind : scope -> string -> binding -> scope
val lookup_var : scope -> string -> binding option
val vars : scope -> (string * binding) list
val dump : Format.formatter -> t -> unit
