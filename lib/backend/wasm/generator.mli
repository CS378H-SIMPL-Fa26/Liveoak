(** Stackless generator control flow. State 0 is fresh, -1 is running,
    -2 is done; positive states resume a suspended source body. Captured
    variables use their DAST slots in a descriptor-traced heap object. *)

module D = Liveoak_ir.Dast
module Ty = Liveoak_frontend.Ty

type step =
  | Eval of D.Stmt.t * int
  | Jump of int
  | Test of D.Expr.t * int * int
  | Suspend of D.Expr.t * int
  | Accept of D.Target.t * int
  | Finish

type t = {
  method_ : D.Method.t;
  input : Ty.t;
  output : Ty.t;
  entry : int;
  states : (int * step) list;
}

val state_index : int
val resume_index : int
val receiver_index : int
val variable_index : D.Var.t -> int
val class_name : D.Method.t -> string
val resume_target : t -> D.Method_ref.t
val create : D.Method.t -> t
