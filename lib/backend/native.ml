open Liveoak_ir.Loir

module O = Operand
module I = Instr
module T = Terminator

let align n a = ((n + a - 1) / a) * a
let sanitize s =
  String.map
    (function
      | ('a' .. 'z' | 'A' .. 'Z' | '0' .. '9') as c -> c
      | _ -> '_')
    s

let emit b fmt = Printf.ksprintf (fun s -> Buffer.add_string b (s ^ "\n")) fmt

let is_ptr = function TPtr -> true | TInt | TBool | TAddr | TVoid -> false
let is_wide = function TPtr | TAddr -> true | TInt | TBool | TVoid -> false

type home = { offset : int; ty : ty }

type frame = {
  homes : (string * home) list;
  frame_size : int;
  shadow_base : int option;
  root_count : int;
  return_home : home option;
}

let unique_bindings (f : Func.t) =
  let variables = List.map (fun (name, ty) -> ("v:" ^ name, ty)) (f.params @ f.locals) in
  let temporaries = List.map (fun (name, ty) -> ("t:" ^ name, ty)) f.temps in
  let all = variables @ temporaries in
  List.fold_left
    (fun acc ((name, _) as binding) ->
      if List.exists (fun (n, _) -> n = name) acc then acc else acc @ [ binding ])
    [] all

let make_frame (f : Func.t) =
  let bindings = unique_bindings f in
  let roots, ordinary = List.partition (fun (_, ty) -> is_ptr ty) bindings in
  let ordinary =
    if f.ret = TVoid then ordinary else ordinary @ [ ("$return", f.ret) ]
  in
  let ordinary_bytes = 8 * List.length ordinary in
  let shadow_bytes = if roots = [] then 0 else 16 + (8 * List.length roots) in
  let frame_size = align (ordinary_bytes + shadow_bytes) 16 in
  let ordinary_homes =
    List.mapi (fun i (name, ty) -> (name, { offset = 8 * (i + 1); ty })) ordinary
  in
  let shadow_base = if roots = [] then None else Some frame_size in
  let root_homes =
    List.mapi
      (fun i (name, ty) ->
        (name, { offset = frame_size - 16 - (8 * i); ty }))
      roots
  in
  {
    homes = ordinary_homes @ root_homes;
    frame_size;
    shadow_base;
    root_count = List.length roots;
    return_home = List.assoc_opt "$return" ordinary_homes;
  }

let home frame name =
  match List.assoc_opt name frame.homes with
  | Some h -> h
  | None -> failwith ("native backend: no stack home for " ^ name)

let var_home frame name = home frame ("v:" ^ name)
let temp_home frame name = home frame ("t:" ^ name)

let mem h = Printf.sprintf "[rbp-%d]" h.offset
let label_of_string i = Printf.sprintf ".Llo_string_%d" i
let label_of_method i = Printf.sprintf ".Llo_method_name_%d" i
let class_symbol name = "lo.class." ^ name
let class_name_symbol name = "lo.class.name." ^ name
let class_ptrs_symbol name = "lo.class.ptrs." ^ name
let class_vtable_symbol name = "lo.class.vtable." ^ name

let assoc_index value values =
  let rec loop i = function
    | [] -> failwith "native backend: missing pooled constant"
    | x :: xs -> if x = value then i else loop (i + 1) xs
  in
  loop 0 values

let ty_of_operand frame = function
  | O.Temp name -> (temp_home frame name).ty
  | O.Var name -> (var_home frame name).ty
  | O.Global _ | O.Str _ | O.Null -> TPtr
  | O.Int _ -> TInt
  | O.Bool _ -> TBool

let load_operand b frame literals operand reg64 reg32 =
  match operand with
  | O.Temp name ->
      let h = temp_home frame name in
      if is_wide h.ty then emit b "  mov %s, QWORD PTR %s" reg64 (mem h)
      else emit b "  mov %s, DWORD PTR %s" reg32 (mem h)
  | O.Var name ->
      let h = var_home frame name in
      if is_wide h.ty then emit b "  mov %s, QWORD PTR %s" reg64 (mem h)
      else emit b "  mov %s, DWORD PTR %s" reg32 (mem h)
  | O.Global symbol -> emit b "  lea %s, [rip+%s]" reg64 symbol
  | O.Str bytes ->
      emit b "  lea %s, [rip+%s]" reg64
        (label_of_string (assoc_index bytes literals))
  | O.Int value -> emit b "  mov %s, %ld" reg32 value
  | O.Bool value -> emit b "  mov %s, %d" reg32 (if value then 1 else 0)
  | O.Null -> emit b "  xor %s, %s" reg32 reg32

let store_home b h reg64 reg32 =
  if is_wide h.ty then emit b "  mov QWORD PTR %s, %s" (mem h) reg64
  else emit b "  mov DWORD PTR %s, %s" (mem h) reg32

let store_temp b frame name reg64 reg32 =
  let h = temp_home frame name in
  (* System V only defines AL for a C/Rust bool return. Clear the other
     bits before storing it in LOIR's 32-bit boolean home. *)
  if h.ty = TBool && reg32 = "eax" then emit b "  movzx eax, al";
  store_home b h reg64 reg32

let store_var b frame name reg64 reg32 =
  store_home b (var_home frame name) reg64 reg32

let field_offset index = 16 + (8 * index)
let offset_bytes = function
  | Offset.Descriptor -> 0
  | Offset.Vtable -> 48
  | Offset.Field index -> field_offset index
  | Offset.Slot index -> 8 * index

let arg_regs64 = [| "rdi"; "rsi"; "rdx"; "rcx"; "r8"; "r9" |]
let arg_regs32 = [| "edi"; "esi"; "edx"; "ecx"; "r8d"; "r9d" |]

let emit_call_args b frame literals args =
  let register_count = min 6 (List.length args) in
  let stack_args =
    args |> List.mapi (fun i arg -> (i, arg))
    |> List.filter (fun (i, _) -> i >= 6)
  in
  let needs_padding = List.length stack_args mod 2 = 1 in
  if needs_padding then emit b "  sub rsp, 8";
  List.rev stack_args
  |> List.iter (fun (_, arg) ->
         load_operand b frame literals arg "rax" "eax";
         emit b "  push rax");
  for i = 0 to register_count - 1 do
    let arg = List.nth args i in
    load_operand b frame literals arg arg_regs64.(i) arg_regs32.(i)
  done;
  let cleanup =
    (8 * List.length stack_args) + (if needs_padding then 8 else 0)
  in
  cleanup

let finish_call b cleanup =
  if cleanup <> 0 then emit b "  add rsp, %d" cleanup

let emit_call b frame literals dest target args =
  let cleanup = emit_call_args b frame literals args in
  let target =
    match target with
    | "lo_print_int" | "lo_print_bool" | "lo_print_string" | "lo_println" ->
        "lo.native." ^ target
    | _ -> target
  in
  emit b "  call %s" target;
  finish_call b cleanup;
  Option.iter (fun name -> store_temp b frame name "rax" "eax") dest

let block_label function_id label =
  Printf.sprintf ".L%s_%s" function_id (sanitize label)

let emit_binary b frame literals function_id dest op lhs rhs =
  load_operand b frame literals lhs "rax" "eax";
  load_operand b frame literals rhs "rcx" "ecx";
  (match op with
  | I.Iadd -> emit b "  add eax, ecx"
  | I.Isub -> emit b "  sub eax, ecx"
  | I.Imul -> emit b "  imul eax, ecx"
  | I.Idiv | I.Imod ->
      let tag = function_id ^ "_" ^ sanitize dest in
      let nonzero = ".L" ^ tag ^ "_div_nonzero" in
      let divide = ".L" ^ tag ^ "_divide" in
      let done_ = ".L" ^ tag ^ "_div_done" in
      emit b "  mov r8d, eax";
      emit b "  test ecx, ecx";
      emit b "  jne %s" nonzero;
      if op = I.Idiv then emit b "  mov eax, -1" else emit b "  mov eax, r8d";
      emit b "  jmp %s" done_;
      emit b "%s:" nonzero;
      emit b "  cmp eax, -2147483648";
      emit b "  jne %s" divide;
      emit b "  cmp ecx, -1";
      emit b "  jne %s" divide;
      if op = I.Imod then emit b "  xor eax, eax";
      emit b "  jmp %s" done_;
      emit b "%s:" divide;
      emit b "  cdq";
      emit b "  idiv ecx";
      if op = I.Imod then emit b "  mov eax, edx";
      emit b "%s:" done_
  | I.Ilt | I.Igt | I.Ieq | I.Req ->
      if op = I.Req then emit b "  cmp rax, rcx" else emit b "  cmp eax, ecx";
      emit b "  %s al"
        (match op with
        | I.Ilt -> "setl"
        | I.Igt -> "setg"
        | I.Ieq | I.Req -> "sete"
        | _ -> assert false);
      emit b "  movzx eax, al");
  store_temp b frame dest "rax" "eax"

let emit_instr b frame literals method_names function_id null_id = function
  | I.Binary { dest; op; lhs; rhs } ->
      emit_binary b frame literals function_id dest op lhs rhs;
      null_id
  | I.Unary { dest; op; operand } ->
      load_operand b frame literals operand "rax" "eax";
      (match op with
      | I.Ineg -> emit b "  neg eax"
      | I.Not -> emit b "  xor eax, 1");
      store_temp b frame dest "rax" "eax";
      null_id
  | I.Copy { dest; src } ->
      load_operand b frame literals src "rax" "eax";
      store_var b frame dest "rax" "eax";
      null_id
  | I.Load { dest; base; offset } ->
      load_operand b frame literals base "rax" "eax";
      let target_ty = (temp_home frame dest).ty in
      if is_wide target_ty then
        emit b "  mov rax, QWORD PTR [rax+%d]" (offset_bytes offset)
      else emit b "  mov eax, DWORD PTR [rax+%d]" (offset_bytes offset);
      store_temp b frame dest "rax" "eax";
      null_id
  | I.Store { base; offset; value } ->
      load_operand b frame literals base "rax" "eax";
      load_operand b frame literals value "rcx" "ecx";
      if is_wide (ty_of_operand frame value) then
        emit b "  mov QWORD PTR [rax+%d], rcx" (offset_bytes offset)
      else emit b "  mov DWORD PTR [rax+%d], ecx" (offset_bytes offset);
      null_id
  | I.Gc_write_barrier { base; offset; value } ->
      let args = [ base; O.Int (Int32.of_int (offset_bytes offset)); value ] in
      emit_call b frame literals None "lo_gc_write_barrier" args;
      null_id
  | I.Call { dest; callee; args } ->
      emit_call b frame literals dest callee args;
      null_id
  | I.Call_indirect { dest; callee; args; dispatch = _ } ->
      let cleanup = emit_call_args b frame literals args in
      load_operand b frame literals callee "r11" "r11d";
      emit b "  call r11";
      finish_call b cleanup;
      Option.iter (fun name -> store_temp b frame name "rax" "eax") dest;
      null_id
  | I.Nullcheck { ptr; method_name } ->
      let id = null_id in
      let ok = Printf.sprintf ".L%s_null_ok_%d" function_id id in
      let method_index = assoc_index method_name method_names in
      load_operand b frame literals ptr "rax" "eax";
      emit b "  test rax, rax";
      emit b "  jne %s" ok;
      emit b "  lea rdi, [rip+%s]" (label_of_method method_index);
      emit b "  mov esi, %d" (String.length method_name);
      emit b "  call lo_abort_null_receiver";
      emit b "  ud2";
      emit b "%s:" ok;
      id + 1

let emit_terminator b frame literals function_id epilogue = function
  | T.Br label -> emit b "  jmp %s" (block_label function_id label)
  | T.Cbr { cond; if_true; if_false } ->
      load_operand b frame literals cond "rax" "eax";
      emit b "  test eax, eax";
      emit b "  jne %s" (block_label function_id if_true);
      emit b "  jmp %s" (block_label function_id if_false)
  | T.Ret value ->
      (match (value, frame.return_home) with
      | Some operand, Some h ->
          load_operand b frame literals operand "rax" "eax";
          if is_wide h.ty then emit b "  mov QWORD PTR %s, rax" (mem h)
          else emit b "  mov DWORD PTR %s, eax" (mem h)
      | None, None -> ()
      | _ -> failwith "native backend: malformed return");
      emit b "  jmp %s" epilogue
  | T.Abort { callee; args } ->
      let cleanup = emit_call_args b frame literals args in
      emit b "  call %s" callee;
      finish_call b cleanup;
      emit b "  ud2"

let emit_param_moves b frame params =
  List.iteri
    (fun i (name, ty) ->
      let h = var_home frame name in
      if i < 6 then
        if is_wide ty then emit b "  mov QWORD PTR %s, %s" (mem h) arg_regs64.(i)
        else emit b "  mov DWORD PTR %s, %s" (mem h) arg_regs32.(i)
      else if is_wide ty then (
        emit b "  mov rax, QWORD PTR [rbp+%d]" (16 + (8 * (i - 6)));
        emit b "  mov QWORD PTR %s, rax" (mem h))
      else (
        emit b "  mov eax, DWORD PTR [rbp+%d]" (16 + (8 * (i - 6)));
        emit b "  mov DWORD PTR %s, eax" (mem h)))
    params

let emit_function b literals method_names ordinal (f : Func.t) =
  let frame = make_frame f in
  let function_id = Printf.sprintf "f%d_%s" ordinal (sanitize f.name) in
  let epilogue = ".L" ^ function_id ^ "_epilogue" in
  emit b ".globl %s" f.name;
  emit b ".type %s, @function" f.name;
  emit b "%s:" f.name;
  emit b "  push rbp";
  emit b "  mov rbp, rsp";
  if frame.frame_size <> 0 then emit b "  sub rsp, %d" frame.frame_size;
  Option.iter
    (fun base ->
      emit b "  lea rax, [rbp-%d]" base;
      emit b "  mov QWORD PTR [rax], 0";
      emit b "  mov DWORD PTR [rax+8], %d" frame.root_count;
      for i = 0 to frame.root_count - 1 do
        emit b "  mov QWORD PTR [rax+%d], 0" (16 + (8 * i))
      done)
    frame.shadow_base;
  emit_param_moves b frame f.params;
  Option.iter
    (fun base ->
      emit b "  lea rdi, [rbp-%d]" base;
      emit b "  call lo_push_frame")
    frame.shadow_base;
  let null_id = ref 0 in
  List.iter
    (fun (block : Block.t) ->
      emit b "%s:" (block_label function_id block.label);
      List.iter
        (fun instr ->
          null_id :=
            emit_instr b frame literals method_names function_id !null_id instr)
        block.instrs;
      emit_terminator b frame literals function_id epilogue block.terminator)
    f.blocks;
  emit b "%s:" epilogue;
  Option.iter (fun _ -> emit b "  call lo_pop_frame") frame.shadow_base;
  Option.iter
    (fun h ->
      if is_wide h.ty then emit b "  mov rax, QWORD PTR %s" (mem h)
      else emit b "  mov eax, DWORD PTR %s" (mem h))
    frame.return_home;
  emit b "  leave";
  emit b "  ret";
  emit b ".size %s, .-%s" f.name f.name;
  emit b ""

let emit_bytes b bytes =
  if String.length bytes = 0 then emit b "  .byte 0"
  else
    let values =
      List.init (String.length bytes) (fun i -> string_of_int (Char.code bytes.[i]))
    in
    emit b "  .byte %s" (String.concat ", " values)

let pointer_field_indices fields =
  fields
  |> List.mapi (fun i (field : Field.t) -> if is_ptr field.ty then Some i else None)
  |> List.filter_map Fun.id

let emit_class b (c : Class.t) =
  let ptrs = pointer_field_indices c.fields in
  emit b ".balign 8";
  emit b "%s:" (class_name_symbol c.name);
  emit_bytes b (c.name ^ "\000");
  if ptrs <> [] then (
    emit b ".balign 4";
    emit b "%s:" (class_ptrs_symbol c.name);
    List.iter (fun i -> emit b "  .long %d" (field_offset i)) ptrs);
  if c.vtable <> [] then (
    emit b ".balign 8";
    emit b "%s:" (class_vtable_symbol c.name);
    List.iter
      (fun (m : Method_ref.t) -> emit b "  .quad lo.user.%s.%s" m.owner m.name)
      c.vtable);
  emit b ".balign 8";
  emit b ".globl %s" (class_symbol c.name);
  emit b "%s:" (class_symbol c.name);
  emit b "  .quad %s" (class_name_symbol c.name);
  emit b "  .long %d" (String.length c.name);
  emit b "  .zero 4";
  emit b "  .quad %s"
    (match c.parent with None -> "0" | Some p -> class_symbol p);
  emit b "  .long %d" (align (16 + (8 * List.length c.fields)) 8);
  emit b "  .zero 4";
  emit b "  .quad %s" (if ptrs = [] then "0" else class_ptrs_symbol c.name);
  emit b "  .long %d" (List.length ptrs);
  emit b "  .long %d" (List.length c.vtable);
  emit b "  .quad %s"
    (if c.vtable = [] then "0" else class_vtable_symbol c.name)

let emit_literal b i bytes =
  emit b ".balign 8";
  emit b "%s:" (label_of_string i);
  emit b "  .quad LO_STRING_CLASS";
  emit b "  .long 0";
  emit b "  .long 0";
  emit b "  .long %d" (String.length bytes);
  emit_bytes b bytes

let method_names program =
  let add acc name = if List.mem name acc then acc else acc @ [ name ] in
  List.fold_left
    (fun acc (f : Func.t) ->
      List.fold_left
        (fun acc (block : Block.t) ->
          List.fold_left
            (fun acc -> function I.Nullcheck { method_name; _ } -> add acc method_name | _ -> acc)
            acc block.instrs)
        acc f.blocks)
    [] program.functions

let program (p : Liveoak_ir.Loir.t) =
  let b = Buffer.create 16384 in
  let names = method_names p in
  emit b ".intel_syntax noprefix";
  emit b ".section .rodata";
  List.iter
    (fun (name, bytes) -> emit b ".Lnative_%s:" name; emit_bytes b bytes)
    [ ("int", "%d\000"); ("true", "true"); ("false", "false");
      ("newline", "\n") ];
  List.iter
    (fun (name, class_name, stream) ->
      emit b ".balign 8";
      emit b "lo.preamble.%s:" name;
      emit b "  .quad %s" (class_symbol class_name);
      emit b "  .quad 0";
      emit b "  .quad %d" stream)
    [ ("in", "Input", 0); ("out", "Output", 0); ("err", "Output", 1) ];
  List.iteri (emit_literal b) p.literals;
  List.iter (emit_class b) p.classes;
  List.iteri
    (fun i name ->
      emit b ".balign 1";
      emit b "%s:" (label_of_method i);
      emit_bytes b name)
    names;
  emit b ".text";
  (* Built-in methods have vtable slots but no lowered function bodies.
     Adapt their receiver-first calling convention to the runtime ABI. *)
  List.iter
    (fun (owner, name, argument) ->
      emit b "lo.user.%s.%s:" owner name;
      if owner = "Output" then (
        emit b "  mov eax, DWORD PTR [rdi+16]";
        if argument then (
          emit b "  mov rdi, rsi";
          emit b "  mov esi, eax")
        else emit b "  mov edi, eax";
        emit b "  jmp lo.native.lo_%s" name)
      else emit b "  jmp lo_%s" name)
    [
      ("Input", "read_int", false);
      ("Input", "read_bool", false);
      ("Input", "read_string", false);
      ("Input", "eof", false);
      ("Output", "print_int", true);
      ("Output", "print_bool", true);
      ("Output", "print_string", true);
      ("Output", "println", false);
    ];
  (* Direct preamble calls carry the stream as their final argument.
     Tail calls preserve stack alignment and the runtime's return ABI. *)
  List.iter
    (fun name ->
      emit b "lo.native.lo_%s:" name;
      emit b "  test %s, %s"
        (if name = "println" then "edi" else "esi")
        (if name = "println" then "edi" else "esi");
      emit b "  jz lo_%s" name;
      (match name with
      | "print_int" ->
          emit b "  mov edx, edi";
          emit b "  lea rsi, [rip+.Lnative_int]";
          emit b "  mov edi, 2";
          emit b "  xor eax, eax";
          emit b "  jmp dprintf"
      | "print_bool" ->
          emit b "  lea rsi, [rip+.Lnative_false]";
          emit b "  mov edx, 5";
          emit b "  test dil, dil";
          emit b "  jz .Lnative_bool_write";
          emit b "  lea rsi, [rip+.Lnative_true]";
          emit b "  mov edx, 4";
          emit b ".Lnative_bool_write:"
      | "print_string" ->
          emit b "  test rdi, rdi";
          emit b "  jnz .Lnative_string_write";
          emit b "  ret";
          emit b ".Lnative_string_write:";
          emit b "  mov edx, DWORD PTR [rdi+16]";
          emit b "  lea rsi, [rdi+20]"
      | _ ->
          emit b "  lea rsi, [rip+.Lnative_newline]";
          emit b "  mov edx, 1");
      if name <> "print_int" then (
        emit b "  mov edi, 2";
        emit b "  jmp write"))
    [ "print_int"; "print_bool"; "print_string"; "println" ];
  List.iteri (emit_function b p.literals names) p.functions;
  emit b ".globl main";
  emit b ".type main, @function";
  emit b "main:";
  emit b "  push rbp";
  emit b "  mov rbp, rsp";
  emit b "  sub rsp, 16";
  emit b "  call lo_runtime_init";
  emit b "  call lo.start";
  emit b "  mov DWORD PTR [rbp-4], eax";
  emit b "  call lo_runtime_shutdown";
  emit b "  mov eax, DWORD PTR [rbp-4]";
  emit b "  leave";
  emit b "  ret";
  emit b ".size main, .-main";
  emit b ".section .note.GNU-stack,\"\",@progbits";
  Buffer.contents b
