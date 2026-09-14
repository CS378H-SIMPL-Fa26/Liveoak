module T = Liveoak_sema.Typed_ast

let emit classes literals ~owner (c : T.Constructor.t) =
  let frame =
    Frame.create classes literals ~formals:c.formals ~locals:c.locals
  in
  let delegate (d : T.Constructor.delegation) =
    (* `this` is pushed like a receiver: parked if an actual may collect. *)
    Frame.with_temps frame (fun () ->
        let self = Frame.hold frame ~pointer:true in
        let stores, loads =
          Expr.stage frame
            (Parked self :: List.map (fun e -> Operands.Value e) d.actuals)
        in
        Frame.park frame self (Frame.this frame)
        @ stores @ loads
        @ [
            Wasm.Instr.Call
              (Abi_constants.constructor_symbol ~owner:d.target.owner
                 (List.length d.actuals));
          ])
  in
  let body =
    Option.fold ~none:[] ~some:delegate c.delegate @ Stmt.stmts frame c.body
  in
  Frame.define frame
    ~symbol:(Abi_constants.constructor_symbol ~owner (List.length c.formals))
    { params = 1 + List.length c.formals; results = 0 }
    body
