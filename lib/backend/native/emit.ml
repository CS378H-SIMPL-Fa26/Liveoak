module Loir = Liveoak_ir.Loir
open Register
module O = Loir.Operand
module I = Loir.Instr
module T = Loir.Terminator
module V = Allocation.Vreg

type context = {
  frame : Frame.t;
  allocation : Allocation.t;
  safepoints : Safepoint.t;
}

let save_roots b ctx point =
  Safepoint.save b ctx.safepoints point ctx.frame ctx.allocation

let reload_roots b ctx point =
  Safepoint.reload b ctx.safepoints point ctx.frame ctx.allocation

let assoc_index value values =
  let rec loop i = function
    | [] -> failwith "native backend: missing pooled constant"
    | x :: xs -> if x = value then i else loop (i + 1) xs
  in
  loop 0 values

let ty_of_operand ctx = function
  | O.Temp name -> Allocation.type_of_vreg ctx.allocation (V.Temp name)
  | O.Var name -> Allocation.type_of_vreg ctx.allocation (V.Var name)
  | O.Global _ | O.Str _ | O.Null -> Loir.TPtr
  | O.Int _ -> Loir.TInt
  | O.Bool _ -> Loir.TBool

let width ty = if Abi.is_wide ty then W64 else W32
let address h = X86.Address.base_disp Rbp (-Frame.offset h)
let slot_address slot = X86.Address.base_disp Rbp (-Frame.slot_offset slot)

let home ctx = function
  | V.Var name -> Frame.var_home ctx.frame name
  | V.Temp name -> Frame.temp_home ctx.frame name

let load_vreg b ctx vreg reg =
  let width = width (Allocation.type_of_vreg ctx.allocation vreg) in
  match Allocation.location ctx.allocation vreg with
  | Allocation.Stack ->
      X86.load b ~width ~dst:reg ~src:(address (home ctx vreg))
  | Allocation.Register src -> X86.mov b ~width ~dst:reg ~src

let load_operand b ctx literals operand reg =
  match operand with
  | O.Temp name -> load_vreg b ctx (V.Temp name) reg
  | O.Var name -> load_vreg b ctx (V.Var name) reg
  | O.Global symbol -> X86.lea b ~dst:reg ~src:(X86.Address.rip symbol)
  | O.Str bytes ->
      X86.lea b ~dst:reg
        ~src:
          (X86.Address.rip (Abi.label_of_string (assoc_index bytes literals)))
  | O.Int value -> X86.immediate b ~width:W32 ~dst:reg (Int64.of_int32 value)
  | O.Bool value ->
      X86.immediate b ~width:W32 ~dst:reg (if value then 1L else 0L)
  | O.Null -> X86.xor b ~width:W32 ~dst:reg ~src:reg

let store_home b h reg =
  X86.store b ~width:(width (Frame.ty h)) ~dst:(address h) ~src:reg

let store_vreg b ctx vreg reg =
  match Allocation.location ctx.allocation vreg with
  | Allocation.Stack -> store_home b (home ctx vreg) reg
  | Allocation.Register dst ->
      X86.mov b
        ~width:(width (Allocation.type_of_vreg ctx.allocation vreg))
        ~dst ~src:reg

let store_temp b ctx name reg =
  let vreg = V.Temp name in
  (* Runtime bool returns define only AL. *)
  if Allocation.type_of_vreg ctx.allocation vreg = Loir.TBool && reg = Rax then
    X86.zero_extend_byte b ~dst:Rax ~src:Rax;
  store_vreg b ctx vreg reg

let store_var b ctx name reg = store_vreg b ctx (V.Var name) reg

let emit_call_args b ctx literals args =
  let register_count = min Abi.argument_register_count (List.length args) in
  let stack_args =
    args
    |> List.mapi (fun i arg -> (i, arg))
    |> List.filter (fun (i, _) -> i >= Abi.argument_register_count)
  in
  let needs_padding = List.length stack_args mod 2 = 1 in
  if needs_padding then
    X86.sub_immediate b ~width:W64 ~dst:Rsp (Int64.of_int Abi.slot_size);
  List.rev stack_args
  |> List.iter (fun (_, arg) ->
      load_operand b ctx literals arg Rax;
      X86.push b Rax);
  for i = 0 to register_count - 1 do
    let arg = List.nth args i in
    load_operand b ctx literals arg Abi.argument_registers.(i)
  done;
  let cleanup =
    (Abi.slot_size * List.length stack_args)
    + if needs_padding then Abi.slot_size else 0
  in
  cleanup

let finish_call b cleanup =
  if cleanup <> 0 then
    X86.add_immediate b ~width:W64 ~dst:Rsp (Int64.of_int cleanup)

let emit_call b ctx point literals dest target args =
  save_roots b ctx point;
  let cleanup = emit_call_args b ctx literals args in
  X86.call b (Abi.callee_symbol target);
  finish_call b cleanup;
  reload_roots b ctx point;
  Option.iter (fun name -> store_temp b ctx name Rax) dest

let block_label function_id label =
  Printf.sprintf ".L%s_%s" function_id (Abi.sanitize label)

let emit_binary b ctx literals function_id dest op lhs rhs =
  load_operand b ctx literals lhs Rax;
  load_operand b ctx literals rhs Rcx;
  (match op with
  | I.Iadd -> X86.add b ~width:W32 ~dst:Rax ~src:Rcx
  | I.Isub -> X86.sub b ~width:W32 ~dst:Rax ~src:Rcx
  | I.Imul -> X86.imul b ~width:W32 ~dst:Rax ~src:Rcx
  | I.Idiv | I.Imod ->
      let tag = function_id ^ "_" ^ Abi.sanitize dest in
      let nonzero = ".L" ^ tag ^ "_div_nonzero" in
      let divide = ".L" ^ tag ^ "_divide" in
      let done_ = ".L" ^ tag ^ "_div_done" in
      X86.mov b ~width:W32 ~dst:R8 ~src:Rax;
      X86.test b ~width:W32 ~dst:Rcx ~src:Rcx;
      X86.branch b X86.Not_equal nonzero;
      if op = I.Idiv then X86.immediate b ~width:W32 ~dst:Rax (-1L)
      else X86.mov b ~width:W32 ~dst:Rax ~src:R8;
      X86.jump b done_;
      X86.label b nonzero;
      X86.cmp_immediate b ~width:W32 ~dst:Rax (-2147483648L);
      X86.branch b X86.Not_equal divide;
      X86.cmp_immediate b ~width:W32 ~dst:Rcx (-1L);
      X86.branch b X86.Not_equal divide;
      if op = I.Imod then X86.xor b ~width:W32 ~dst:Rax ~src:Rax;
      X86.jump b done_;
      X86.label b divide;
      X86.cdq b ~width:W32;
      X86.idiv b ~width:W32 Rcx;
      if op = I.Imod then X86.mov b ~width:W32 ~dst:Rax ~src:Rdx;
      X86.label b done_
  | I.Ilt | I.Igt | I.Ieq | I.Req ->
      if op = I.Req then X86.cmp b ~width:W64 ~dst:Rax ~src:Rcx
      else X86.cmp b ~width:W32 ~dst:Rax ~src:Rcx;
      X86.set b
        (match op with
        | I.Ilt -> X86.Less
        | I.Igt -> X86.Greater
        | I.Ieq | I.Req -> X86.Equal
        | _ -> assert false)
        Rax;
      X86.zero_extend_byte b ~dst:Rax ~src:Rax);
  store_temp b ctx dest Rax

let emit_instr b ctx point literals method_names function_id null_id = function
  | I.Binary { dest; op; lhs; rhs } ->
      emit_binary b ctx literals function_id dest op lhs rhs;
      null_id
  | I.Unary { dest; op; operand } ->
      load_operand b ctx literals operand Rax;
      (match op with
      | I.Ineg -> X86.neg b ~width:W32 Rax
      | I.Not -> X86.xor_immediate b ~width:W32 ~dst:Rax 1L);
      store_temp b ctx dest Rax;
      null_id
  | I.Copy { dest; src } ->
      load_operand b ctx literals src Rax;
      store_var b ctx dest Rax;
      null_id
  | I.Load { dest; base; offset } ->
      load_operand b ctx literals base Rax;
      let target_ty = Allocation.type_of_vreg ctx.allocation (V.Temp dest) in
      X86.load b ~width:(width target_ty) ~dst:Rax
        ~src:(X86.Address.base_disp Rax (Abi.offset_bytes offset));
      store_temp b ctx dest Rax;
      null_id
  | I.Store { base; offset; value } ->
      load_operand b ctx literals base Rax;
      load_operand b ctx literals value Rcx;
      X86.store b
        ~width:(width (ty_of_operand ctx value))
        ~dst:(X86.Address.base_disp Rax (Abi.offset_bytes offset))
        ~src:Rcx;
      null_id
  | I.Gc_write_barrier { base; offset; value } ->
      let args =
        [ base; O.Int (Int32.of_int (Abi.offset_bytes offset)); value ]
      in
      emit_call b ctx point literals None
        (Abi.Runtime_symbol.to_string Gc_write_barrier)
        args;
      null_id
  | I.Call { dest; callee; args } ->
      emit_call b ctx point literals dest callee args;
      null_id
  | I.Call_indirect { dest; callee; args; dispatch = _ } ->
      save_roots b ctx point;
      let cleanup = emit_call_args b ctx literals args in
      load_operand b ctx literals callee R11;
      X86.call_register b R11;
      finish_call b cleanup;
      reload_roots b ctx point;
      Option.iter (fun name -> store_temp b ctx name Rax) dest;
      null_id
  | I.Nullcheck { ptr; method_name } ->
      let id = null_id in
      let ok = Printf.sprintf ".L%s_null_ok_%d" function_id id in
      let method_index = assoc_index method_name method_names in
      load_operand b ctx literals ptr Rax;
      X86.test b ~width:W64 ~dst:Rax ~src:Rax;
      X86.branch b X86.Not_equal ok;
      X86.lea b ~dst:Rdi
        ~src:(X86.Address.rip (Abi.label_of_method method_index));
      X86.immediate b ~width:W32 ~dst:Rsi
        (Int64.of_int (String.length method_name));
      X86.call b (Abi.Runtime_symbol.to_string Abort_null_receiver);
      X86.ud2 b;
      X86.label b ok;
      id + 1

let emit_terminator b ctx point literals function_id epilogue = function
  | T.Br label -> X86.jump b (block_label function_id label)
  | T.Cbr { cond; if_true; if_false } ->
      load_operand b ctx literals cond Rax;
      X86.test b ~width:W32 ~dst:Rax ~src:Rax;
      X86.branch b X86.Not_equal (block_label function_id if_true);
      X86.jump b (block_label function_id if_false)
  | T.Ret value ->
      (match (value, Frame.return_home ctx.frame) with
      | Some operand, Some h ->
          load_operand b ctx literals operand Rax;
          store_home b h Rax
      | None, None -> ()
      | _ -> failwith "native backend: malformed return");
      X86.jump b epilogue
  | T.Abort { callee; args } ->
      save_roots b ctx point;
      let cleanup = emit_call_args b ctx literals args in
      X86.call b callee;
      finish_call b cleanup;
      X86.ud2 b

let emit_param_moves b ctx params =
  List.iteri
    (fun i (name, ty) ->
      if i < Abi.argument_register_count then
        store_var b ctx name Abi.argument_registers.(i)
      else (
        X86.load b ~width:(width ty) ~dst:Rax
          ~src:(X86.Address.base_disp Rbp (Abi.incoming_argument_offset i));
        store_var b ctx name Rax))
    params

let emit_function b literals method_names ordinal prepared ~allocation =
  let f = Prepared_function.func prepared in
  let ctx =
    {
      frame = Frame.create f ~allocation;
      allocation;
      safepoints = Safepoint.create prepared;
    }
  in
  let function_id = Printf.sprintf "f%d_%s" ordinal (Abi.sanitize f.name) in
  let epilogue = ".L" ^ function_id ^ "_epilogue" in
  X86.global b f.name;
  X86.function_type b f.name;
  X86.label b f.name;
  X86.push b Rbp;
  X86.mov b ~width:W64 ~dst:Rbp ~src:Rsp;
  if Frame.size ctx.frame <> 0 then
    X86.sub_immediate b ~width:W64 ~dst:Rsp
      (Int64.of_int (Frame.size ctx.frame));
  List.iter
    (fun (reg, slot) ->
      X86.store b ~width:W64 ~dst:(slot_address slot) ~src:reg)
    (Frame.saved_registers ctx.frame);
  Option.iter
    (fun base ->
      X86.lea b ~dst:Rax ~src:(X86.Address.base_disp Rbp (-base));
      X86.store_immediate b ~width:W64 ~dst:(X86.Address.base Rax) 0;
      X86.store_immediate b ~width:W32
        ~dst:(X86.Address.base_disp Rax Abi.shadow_count_offset)
        (Frame.root_count ctx.frame);
      for i = 0 to Frame.root_count ctx.frame - 1 do
        X86.store_immediate b ~width:W64
          ~dst:(X86.Address.base_disp Rax (Abi.shadow_root_offset i))
          0
      done)
    (Frame.shadow_base ctx.frame);
  emit_param_moves b ctx f.params;
  Option.iter
    (fun base ->
      X86.lea b ~dst:Rdi ~src:(X86.Address.base_disp Rbp (-base));
      X86.call b (Abi.Runtime_symbol.to_string Push_frame))
    (Frame.shadow_base ctx.frame);
  let null_id = ref 0 in
  List.iter
    (fun (block : Loir.Block.t) ->
      X86.label b (block_label function_id block.label);
      List.iteri
        (fun instruction_index instr ->
          let point =
            Liveoak_ir.Loir_liveness.{ block = block.label; instruction_index }
          in
          null_id :=
            emit_instr b ctx point literals method_names function_id !null_id
              instr)
        block.instrs;
      let point =
        Liveoak_ir.Loir_liveness.
          { block = block.label; instruction_index = List.length block.instrs }
      in
      emit_terminator b ctx point literals function_id epilogue block.terminator)
    f.blocks;
  X86.label b epilogue;
  Option.iter
    (fun _ -> X86.call b (Abi.Runtime_symbol.to_string Pop_frame))
    (Frame.shadow_base ctx.frame);
  Option.iter
    (fun h -> X86.load b ~width:(width (Frame.ty h)) ~dst:Rax ~src:(address h))
    (Frame.return_home ctx.frame);
  List.iter
    (fun (reg, slot) -> X86.load b ~width:W64 ~dst:reg ~src:(slot_address slot))
    (Frame.saved_registers ctx.frame);
  X86.leave b;
  X86.ret b;
  X86.function_size b f.name;
  X86.blank b
