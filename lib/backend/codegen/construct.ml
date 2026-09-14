open Wasm
module T = Liveoak_sema.Typed_ast
module Layout = Liveoak_ir.Layout

let emit ~expr frame (target : T.Constructor_ref.t) actuals =
  Frame.with_temps frame (fun () ->
      (* The allocation is a safepoint after the actuals, so they are parked. *)
      let stores, loads =
        Operands.stage ~always:true ~expr frame
          (List.map (fun e -> Operands.Value e) actuals)
      in
      let obj = Frame.hold frame ~pointer:true in
      let empty_string (f : T.Field.t) =
        Frame.unpark frame obj
        @ [
            Instr.Address Abi_constants.empty_string;
            Store (Abi_constants.field_offset f.index);
          ]
      in
      stores
      @ Frame.park frame obj
          [
            Instr.Address (Abi_constants.class_symbol target.owner);
            Call "lo_alloc";
          ]
      @ List.concat_map empty_string
          (List.filter
             (fun (f : T.Field.t) -> f.ty = TString)
             (Layout.fields (Frame.layout frame) target.owner))
      @ Frame.unpark frame obj @ loads
      @ [
          Instr.Call
            (Abi_constants.constructor_symbol ~owner:target.owner
               (List.length actuals));
        ]
      @ Frame.unpark frame obj)
