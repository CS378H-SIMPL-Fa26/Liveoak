module Loir = Liveoak_ir.Loir
open Register
module O = Loir.Operand
module I = Loir.Instr
module T = Loir.Terminator

let assoc_index value values =
  let rec loop i = function
    | [] -> failwith "native backend: missing pooled constant"
    | x :: xs -> if x = value then i else loop (i + 1) xs
  in
  loop 0 values

let ty_of_operand frame = function
  | O.Temp name -> Frame.ty (Frame.temp_home frame name)
  | O.Var name -> Frame.ty (Frame.var_home frame name)
  | O.Global _ | O.Str _ | O.Null -> Loir.TPtr
  | O.Int _ -> Loir.TInt
  | O.Bool _ -> Loir.TBool

let width ty = if Abi.is_wide ty then W64 else W32
let address h = X86.Address.base_disp Rbp (-Frame.offset h)

let load_operand b frame literals operand reg =
  match operand with
  | O.Temp name ->
      let h = Frame.temp_home frame name in
      X86.load b ~width:(width (Frame.ty h)) ~dst:reg ~src:(address h)
  | O.Var name ->
      let h = Frame.var_home frame name in
      X86.load b ~width:(width (Frame.ty h)) ~dst:reg ~src:(address h)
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

let store_temp b frame name reg =
  let h = Frame.temp_home frame name in
  (* System V only defines AL for a C/Rust bool return. Clear the other
     bits before storing it in LOIR's 32-bit boolean home. *)
  if Frame.ty h = Loir.TBool && reg = Rax then
    X86.zero_extend_byte b ~dst:Rax ~src:Rax;
  store_home b h reg

let store_var b frame name reg = store_home b (Frame.var_home frame name) reg

let emit_call_args b frame literals args =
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
      load_operand b frame literals arg Rax;
      X86.push b Rax);
  for i = 0 to register_count - 1 do
    let arg = List.nth args i in
    load_operand b frame literals arg Abi.argument_registers.(i)
  done;
  let cleanup =
    (Abi.slot_size * List.length stack_args)
    + if needs_padding then Abi.slot_size else 0
  in
  cleanup

let finish_call b cleanup =
  if cleanup <> 0 then
    X86.add_immediate b ~width:W64 ~dst:Rsp (Int64.of_int cleanup)

let emit_call b frame literals dest target args =
  let cleanup = emit_call_args b frame literals args in
  let target =
    match target with
    | "lo_print_int" | "lo_print_bool" | "lo_print_string" | "lo_println" ->
        "lo.native." ^ target
    | _ -> target
  in
  X86.call b target;
  finish_call b cleanup;
  Option.iter (fun name -> store_temp b frame name Rax) dest

let block_label function_id label =
  Printf.sprintf ".L%s_%s" function_id (Abi.sanitize label)

let emit_binary b frame literals function_id dest op lhs rhs =
  load_operand b frame literals lhs Rax;
  load_operand b frame literals rhs Rcx;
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
      X86.cdq b;
      X86.idiv b Rcx;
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
  store_temp b frame dest Rax

let emit_instr b frame literals method_names function_id null_id = function
  | I.Binary { dest; op; lhs; rhs } ->
      emit_binary b frame literals function_id dest op lhs rhs;
      null_id
  | I.Unary { dest; op; operand } ->
      load_operand b frame literals operand Rax;
      (match op with
      | I.Ineg -> X86.neg b ~width:W32 Rax
      | I.Not -> X86.xor_immediate b ~width:W32 ~dst:Rax 1L);
      store_temp b frame dest Rax;
      null_id
  | I.Copy { dest; src } ->
      load_operand b frame literals src Rax;
      store_var b frame dest Rax;
      null_id
  | I.Load { dest; base; offset } ->
      load_operand b frame literals base Rax;
      let target_ty = Frame.ty (Frame.temp_home frame dest) in
      X86.load b ~width:(width target_ty) ~dst:Rax
        ~src:(X86.Address.base_disp Rax (Abi.offset_bytes offset));
      store_temp b frame dest Rax;
      null_id
  | I.Store { base; offset; value } ->
      load_operand b frame literals base Rax;
      load_operand b frame literals value Rcx;
      X86.store b
        ~width:(width (ty_of_operand frame value))
        ~dst:(X86.Address.base_disp Rax (Abi.offset_bytes offset))
        ~src:Rcx;
      null_id
  | I.Gc_write_barrier { base; offset; value } ->
      let args =
        [ base; O.Int (Int32.of_int (Abi.offset_bytes offset)); value ]
      in
      emit_call b frame literals None "lo_gc_write_barrier" args;
      null_id
  | I.Call { dest; callee; args } ->
      emit_call b frame literals dest callee args;
      null_id
  | I.Call_indirect { dest; callee; args; dispatch = _ } ->
      let cleanup = emit_call_args b frame literals args in
      load_operand b frame literals callee R11;
      X86.call_register b R11;
      finish_call b cleanup;
      Option.iter (fun name -> store_temp b frame name Rax) dest;
      null_id
  | I.Nullcheck { ptr; method_name } ->
      let id = null_id in
      let ok = Printf.sprintf ".L%s_null_ok_%d" function_id id in
      let method_index = assoc_index method_name method_names in
      load_operand b frame literals ptr Rax;
      X86.test b ~width:W64 ~dst:Rax ~src:Rax;
      X86.branch b X86.Not_equal ok;
      X86.lea b ~dst:Rdi
        ~src:(X86.Address.rip (Abi.label_of_method method_index));
      X86.immediate b ~width:W32 ~dst:Rsi
        (Int64.of_int (String.length method_name));
      X86.call b "lo_abort_null_receiver";
      X86.ud2 b;
      X86.label b ok;
      id + 1

let emit_terminator b frame literals function_id epilogue = function
  | T.Br label -> X86.jump b (block_label function_id label)
  | T.Cbr { cond; if_true; if_false } ->
      load_operand b frame literals cond Rax;
      X86.test b ~width:W32 ~dst:Rax ~src:Rax;
      X86.branch b X86.Not_equal (block_label function_id if_true);
      X86.jump b (block_label function_id if_false)
  | T.Ret value ->
      (match (value, Frame.return_home frame) with
      | Some operand, Some h ->
          load_operand b frame literals operand Rax;
          store_home b h Rax
      | None, None -> ()
      | _ -> failwith "native backend: malformed return");
      X86.jump b epilogue
  | T.Abort { callee; args } ->
      let cleanup = emit_call_args b frame literals args in
      X86.call b callee;
      finish_call b cleanup;
      X86.ud2 b

let emit_param_moves b frame params =
  List.iteri
    (fun i (name, ty) ->
      let h = Frame.var_home frame name in
      if i < Abi.argument_register_count then
        store_home b h Abi.argument_registers.(i)
      else (
        X86.load b ~width:(width ty) ~dst:Rax
          ~src:(X86.Address.base_disp Rbp (Abi.incoming_argument_offset i));
        store_home b h Rax))
    params

let emit_function b literals method_names ordinal (f : Loir.Func.t) =
  let frame = Frame.create f in
  let function_id = Printf.sprintf "f%d_%s" ordinal (Abi.sanitize f.name) in
  let epilogue = ".L" ^ function_id ^ "_epilogue" in
  X86.global b f.name;
  X86.function_type b f.name;
  X86.label b f.name;
  X86.push b Rbp;
  X86.mov b ~width:W64 ~dst:Rbp ~src:Rsp;
  if Frame.size frame <> 0 then
    X86.sub_immediate b ~width:W64 ~dst:Rsp (Int64.of_int (Frame.size frame));
  Option.iter
    (fun base ->
      X86.lea b ~dst:Rax ~src:(X86.Address.base_disp Rbp (-base));
      X86.store_immediate b ~width:W64 ~dst:(X86.Address.base Rax) 0;
      X86.store_immediate b ~width:W32
        ~dst:(X86.Address.base_disp Rax Abi.shadow_count_offset)
        (Frame.root_count frame);
      for i = 0 to Frame.root_count frame - 1 do
        X86.store_immediate b ~width:W64
          ~dst:(X86.Address.base_disp Rax (Abi.shadow_root_offset i))
          0
      done)
    (Frame.shadow_base frame);
  emit_param_moves b frame f.params;
  Option.iter
    (fun base ->
      X86.lea b ~dst:Rdi ~src:(X86.Address.base_disp Rbp (-base));
      X86.call b "lo_push_frame")
    (Frame.shadow_base frame);
  let null_id = ref 0 in
  List.iter
    (fun (block : Loir.Block.t) ->
      X86.label b (block_label function_id block.label);
      List.iter
        (fun instr ->
          null_id :=
            emit_instr b frame literals method_names function_id !null_id instr)
        block.instrs;
      emit_terminator b frame literals function_id epilogue block.terminator)
    f.blocks;
  X86.label b epilogue;
  Option.iter (fun _ -> X86.call b "lo_pop_frame") (Frame.shadow_base frame);
  Option.iter
    (fun h -> X86.load b ~width:(width (Frame.ty h)) ~dst:Rax ~src:(address h))
    (Frame.return_home frame);
  X86.leave b;
  X86.ret b;
  X86.function_size b f.name;
  X86.blank b
