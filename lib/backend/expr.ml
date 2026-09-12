(* Expressions leave one i32 on the operand stack. *)

module T = Liveoak_sema.Typed_ast
open Asm

(* Every runtime entry point is a safepoint, and every method may reach one. *)
let rec may_collect (e : T.Expr.t) =
  match e.desc with
  | Lit (LString _) | New _ | MethodCall _ -> true
  | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
      true
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
  | Unary ((Ineg | Not), x) -> may_collect x
  | Binary (_, l, r) -> may_collect l || may_collect r
  | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b

(* An operand-list entry: its code, its type, and whether it may collect. *)
type operand = {
  emit : unit -> string;
  ty : Liveoak_frontend.Ast.ty;
  collects : bool;
}

let binary : T.Expr.binop -> string = function
  | Iadd -> instruction "i32.add"
  | Isub -> instruction "i32.sub"
  | Imul -> instruction "i32.mul"
  | Idiv -> call "lo.idiv"
  | Imod -> call "lo.imod"
  | Ilt -> instruction "i32.lt_s"
  | Igt -> instruction "i32.gt_s"
  | Ieq | Req -> instruction "i32.eq"
  | And | Or -> invalid_arg "Expr.binary: short-circuit operator"
  | Sconcat -> call "lo_string_concat"
  | Srepeat -> call "lo_string_repeat"
  | Seq -> call "lo_string_compare" ^ instruction "i32.eqz"
  | Slt -> call "lo_string_compare" ^ const "0" ^ instruction "i32.lt_s"
  | Sgt -> call "lo_string_compare" ^ const "0" ^ instruction "i32.gt_s"

let rec emit (env : Env.t) (e : T.Expr.t) =
  match e.desc with
  | Lit (LInt n) -> const (Int32.to_string n)
  | Lit (LBool b) -> const (if b then "1" else "0")
  | Lit (LString "") -> const "LO_EMPTY_STRING"
  | Lit (LString s) -> String_pool.push env.strings s ^ call "lo_string_new"
  | Var (Local v) ->
      if Abi.is_pointer v.ty then Env.load_root env (Env.root_of env v)
      else local_get (v.slot + 1)
  | Var (Field f) -> Env.this env ^ load (Abi.field_offset f.index)
  | Var (Global g) -> const (Abi.global_symbol g)
  | This -> Env.this env
  | Null -> const "0"
  | New (target, actuals) -> construct env target actuals
  | MethodCall c -> dispatch env c
  | Unary (Ineg, x) -> const "0" ^ emit env x ^ instruction "i32.sub"
  | Unary (Not, x) -> emit env x ^ instruction "i32.eqz"
  | Unary (Srev, x) -> emit env x ^ call "lo_string_reverse"
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      emit env l ^ instruction "if i32" ^ emit env r ^ instruction "else"
      ^ const "0" ^ instruction "end_if"
  | Binary (Or, l, r) ->
      emit env l ^ instruction "if i32" ^ const "1" ^ instruction "else"
      ^ emit env r ^ instruction "end_if"
  | Binary (op, l, r) ->
      Env.with_temps env (fun () ->
          let stores, loads = stage env [ operand env l; operand env r ] in
          stores ^ loads ^ binary op)
  | Cond (c, yes, no) ->
      emit env c ^ instruction "if i32" ^ emit env yes ^ instruction "else"
      ^ emit env no ^ instruction "end_if"

and operand env (e : T.Expr.t) =
  { emit = (fun () -> emit env e); ty = e.ty; collects = may_collect e }

(* Code that evaluates [operands] left to right and code that pushes their
   values, in that order. They are one and the same unless a pointer would
   sit on the operand stack, invisible to the collector, while a later
   operand collects: then every value is parked until all are computed.
   [always] parks them regardless, for a caller that collects in between. *)
and stage ?(always = false) env operands =
  let rec exposed = function
    | [] -> false
    | o :: rest ->
        (Abi.is_pointer o.ty && List.exists (fun o -> o.collects) rest)
        || exposed rest
  in
  if not (always || exposed operands) then
    ("", String.concat "" (List.map (fun o -> o.emit ()) operands))
  else
    let held = List.map (fun o -> (Env.hold env o.ty, o)) operands in
    ( String.concat "" (List.map (fun (h, o) -> Env.park env h (o.emit ())) held),
      String.concat "" (List.map (fun (h, _) -> Env.unpark env h) held) )

(* Evaluate the actuals, allocate, default the String fields, run the
   constructor, and leave the object. *)
and construct env (target : T.Constructor_ref.t) actuals =
  Env.with_temps env (fun () ->
      let stores, loads =
        stage ~always:true env (List.map (operand env) actuals)
      in
      let obj = Env.hold env (TClass target.owner) in
      let empty_string (f : T.Field.t) =
        Env.unpark env obj ^ const "LO_EMPTY_STRING"
        ^ store (Abi.field_offset f.index)
      in
      stores
      ^ Env.park env obj
          (const (Abi.class_symbol target.owner) ^ call "lo_alloc")
      ^ String.concat ""
          (List.map empty_string
             (Classes.string_fields env.classes target.owner))
      ^ Env.unpark env obj ^ loads
      ^ call (Abi.constructor_symbol ~owner:target.owner (List.length actuals))
      ^ Env.unpark env obj)

(* Receiver first, then the actuals, then the null check, then the vtable. *)
and dispatch env ({ receiver; target; actuals } : T.Expr.call) =
  Env.with_temps env (fun () ->
      let held = Env.hold env receiver.ty in
      let self =
        {
          emit = (fun () -> Env.unpark env held);
          ty = receiver.ty;
          collects = false;
        }
      in
      let receiver = Env.park env held (emit env receiver) in
      let stores, loads = stage env (self :: List.map (operand env) actuals) in
      let params, results = Abi.signature_of target in
      receiver ^ stores ^ Env.unpark env held ^ instruction "i32.eqz"
      ^ instruction "if"
      ^ String_pool.push env.strings target.name
      ^ call "lo_abort_null_receiver"
      ^ instruction "unreachable" ^ instruction "end_if" ^ loads
      ^ Env.unpark env held ^ load 0
      ^ load Abi.descriptor_vtable_offset
      ^ load (4 * Classes.slot env.classes target)
      ^ call_indirect ~params ~results)
