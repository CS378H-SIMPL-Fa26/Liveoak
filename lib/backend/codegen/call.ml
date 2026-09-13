open Wasm
module T = Liveoak_sema.Typed_ast

let emit ~expr frame ({ receiver; target; actuals; dispatch } : T.Expr.call) =
  (* LO-4: super calls bypass the vtable, which the backend does not yet
     support; routing them through it would silently pick the override. *)
  (match dispatch with
  | Virtual -> ()
  | Direct -> invalid_arg "Call.emit: LO-4 super calls are not implemented");
  Frame.with_temps frame (fun () ->
      let self = Frame.hold frame ~pointer:true in
      let receiver = Frame.park frame self (expr frame receiver) in
      let stores, loads =
        Operands.stage ~expr frame
          (Parked self :: List.map (fun e -> Operands.Value e) actuals)
      in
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
          Load (4 * Classes.slot (Frame.classes frame) target);
          Call_indirect (Abi_constants.signature_of target);
        ])
