open Liveoak_support
open Liveoak_frontend
module T = Liveoak_sema.Typed_ast
module D = Dast

let invariantf fmt =
  Format.kasprintf
    (fun message -> failwith ("desugar invariant violated: " ^ message))
    fmt

let rec expr (e : T.Expr.t) : D.Expr.t =
  let node desc : D.Expr.t = { desc; ty = e.ty; loc = e.loc } in
  match e.desc with
  | Lit l -> node (Lit l)
  | Var b -> node (Var b)
  | This -> node This
  | Null -> node Null
  | New (target, actuals) -> node (New (target, List.map expr actuals))
  | MethodCall c -> node (MethodCall (call c))
  | Unary (Ineg, x) -> node (Unary (Ineg, expr x))
  | Unary (Not, x) -> node (Unary (Not, expr x))
  | Unary (Srev, x) -> node (Prim (String_reverse, [ expr x ]))
  | Binary (op, l, r) -> binary e op (expr l) (expr r)
  | Cond (c, yes, no) -> node (Cond (expr c, expr yes, expr no))
  (* The operand keeps the target type, which is what its context expects. *)
  | Cast (Upcast, x) -> { (expr x) with ty = e.ty }
  | Cast (Downcast, x) -> (
      match e.ty with
      | Ty.Class name -> node (Prim (Cast_check name, [ expr x ]))
      | ty -> invariantf "a downcast to %s" (Ty.to_string ty))
  | InstanceOf (x, name) -> node (Prim (Instance_of name, [ expr x ]))
  | Resume (g, sent) -> node (Resume (expr g, Option.map expr sent))
  | Is_done g -> node (Is_done (expr g))

and binary (e : T.Expr.t) op l r =
  let node desc : D.Expr.t = { desc; ty = e.ty; loc = e.loc } in
  (* The runtime orders strings as an int to compare against zero. *)
  let compare op : D.Expr.t =
    let int desc : D.Expr.t = { desc; ty = Ty.Int; loc = e.loc } in
    node
      (Binary (op, int (Prim (String_compare, [ l; r ])), int (Lit (LInt 0l))))
  in
  let bool value : D.Expr.t =
    { desc = Lit (LBool value); ty = Ty.Bool; loc = e.loc }
  in
  match op with
  | Iadd -> node (Binary (Iadd, l, r))
  | Isub -> node (Binary (Isub, l, r))
  | Imul -> node (Binary (Imul, l, r))
  | Idiv -> node (Binary (Idiv, l, r))
  | Imod -> node (Binary (Imod, l, r))
  | Ilt -> node (Binary (Ilt, l, r))
  | Igt -> node (Binary (Igt, l, r))
  | Ieq -> node (Binary (Ieq, l, r))
  | Req -> node (Binary (Req, l, r))
  | Sconcat -> node (Prim (String_concat, [ l; r ]))
  | Srepeat -> node (Prim (String_repeat, [ l; r ]))
  | Slt -> compare Ilt
  | Sgt -> compare Igt
  | Seq -> compare Ieq
  (* Short-circuiting makes these conditionals: [a & b] is [a ? b : false] and
     [a | b] is [a ? true : b]. *)
  | And -> node (Cond (l, r, bool false))
  | Or -> node (Cond (l, bool true, r))

(* A pre-bound object's class is exact and the object is never null, so a call
   on one needs neither the null check nor the vtable. *)
and call ({ receiver; target; actuals; dispatch } : T.Expr.call) : D.Expr.call =
  let dispatch : D.Expr.dispatch =
    match receiver.desc with Var (Global _) -> Direct | _ -> dispatch
  in
  {
    receiver = expr receiver;
    target;
    actuals = List.map expr actuals;
    dispatch;
  }

let rec stmt (s : T.Stmt.t) : D.Stmt.t =
  let desc : D.Stmt.kind =
    match s.desc with
    | Assign (target, e) -> Assign (target, expr e)
    | CallStmt c -> CallStmt (call c)
    | If (c, yes, no) -> If (expr c, block yes, block no)
    | While (c, body) -> While (expr c, block body)
    | Break -> Break
    | Yield e -> Yield (expr e)
    | Receive (target, e) -> Receive (target, expr e)
    | Return e -> Return (expr e)
    | Skip -> Skip
  in
  { desc; loc = s.loc }

and block b = Nonempty.map stmt b

let method_ (m : T.Method.t) : D.Method.t =
  {
    target = m.target;
    formals = m.formals;
    locals = m.locals;
    body =
      (match m.body with
      | Source b -> Source (block b)
      | Intrinsic i -> Intrinsic i);
    loc = m.loc;
  }

let constructor (c : T.Constructor.t) : D.Constructor.t =
  {
    target = c.target;
    formals = c.formals;
    locals = c.locals;
    delegate =
      Option.map
        (fun (d : T.Constructor.delegation) : D.Constructor.delegation ->
          { target = d.target; actuals = List.map expr d.actuals; loc = d.loc })
        c.delegate;
    body = List.map stmt c.body;
    loc = c.loc;
    synthesized = c.synthesized;
  }

let class_ (c : T.Class.t) : D.Class.t =
  {
    name = c.name;
    parent = c.parent;
    fields = c.fields;
    constructors = List.map constructor c.constructors;
    methods = List.map method_ c.methods;
    loc = c.loc;
  }

let program (T.Program classes) = D.Program (List.map class_ classes)

(* Like layout, the pass cannot reject a program: a crash means the
   typechecker's output broke a promise, a compiler bug. *)
let pass : (T.t, D.t) Pass.t =
  Pass.make ~name:"desugar" ~sentinel:Error_code.E_INTERNAL ~pp:D.dump
    ~pp_in:T.dump program
