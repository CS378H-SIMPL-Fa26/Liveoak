(* A constructor is a function taking the freshly allocated `this` first and
   returning nothing; a delegation runs before its own body. *)

module T = Liveoak_sema.Typed_ast

let emit classes strings ~owner (c : T.Constructor.t) =
  let env = Env.create classes strings ~formals:c.formals ~locals:c.locals in
  let delegate (d : T.Constructor.delegation) =
    (* `this` is pushed like a receiver: parked if an actual may collect. *)
    Env.with_temps env (fun () ->
        let self : Expr.operand =
          {
            emit = (fun () -> Env.this env);
            ty = TClass owner;
            collects = false;
          }
        in
        let stores, loads =
          Expr.stage env (self :: List.map (Expr.operand env) d.actuals)
        in
        stores ^ loads
        ^ Asm.call (Abi.constructor_symbol ~owner (List.length d.actuals)))
  in
  let body =
    Option.fold ~none:"" ~some:delegate c.delegate
    ^ String.concat "" (List.map (Stmt.emit env Stmt.body) c.body)
  in
  Func.define env
    ~symbol:(Abi.constructor_symbol ~owner (List.length c.formals))
    ~params:(1 + List.length c.formals)
    ~results:0 ~locals:(List.length c.locals) body
