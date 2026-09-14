open Wasm
module T = Liveoak_sema.Typed_ast
module Layout = Liveoak_ir.Layout

let emit ~expr frame ({ receiver; target; actuals; dispatch } : T.Expr.call) =
  Frame.with_temps frame (fun () ->
      let self = Frame.hold frame ~pointer:true in
      let receiver = Frame.park frame self (expr frame receiver) in
      let stores, loads =
        Operands.stage ~expr frame
          (Parked self :: List.map (fun e -> Operands.Value e) actuals)
      in
      match dispatch with
      | Direct ->
          (* [super.m(...)] has [this] as receiver and a statically resolved
             ancestor target, so it bypasses both the null check and vtable. *)
          receiver @ stores @ loads
          @ [
              Instr.Call
                (Abi_constants.method_symbol ~owner:target.owner target.name);
            ]
      | Virtual ->
          let abort =
            Literals.push (Frame.literals frame) target.name
            @ [ Instr.Call "lo_abort_null_receiver"; Unreachable ]
          in
          receiver @ stores @ Frame.unpark frame self
          @ [ Instr.Eqz; If (Unit, abort, []) ]
          @ loads @ Frame.unpark frame self
          @ [
              Instr.Load 0;
              Load Abi_constants.descriptor_vtable_offset;
              Load (4 * Layout.slot (Frame.layout frame) target);
              Call_indirect (Abi_constants.signature_of target);
            ])
