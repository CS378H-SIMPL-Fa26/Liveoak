module Loir = Liveoak_ir.Loir
open Register
module I = Loir.Instr
module Runtime = Abi.Runtime_symbol

let emit_bytes = X86.bytes

let pointer_field_indices fields =
  fields
  |> List.mapi (fun i (field : Loir.Field.t) ->
      if Abi.is_ptr field.ty then Some i else None)
  |> List.filter_map Fun.id

let emit_class b (c : Loir.Class.t) =
  let ptrs = pointer_field_indices c.fields in
  X86.align b Abi.slot_size;
  X86.label b (Abi.class_name_symbol c.name);
  emit_bytes b (c.name ^ "\000");
  if ptrs <> [] then (
    X86.align b 4;
    X86.label b (Abi.class_ptrs_symbol c.name);
    List.iter (fun i -> X86.long b (Abi.field_offset i)) ptrs);
  if c.vtable <> [] then (
    X86.align b Abi.slot_size;
    X86.label b (Abi.class_vtable_symbol c.name);
    List.iter
      (fun (m : Loir.Method_ref.t) ->
        X86.quad_symbol b (Abi.method_symbol m.owner m.name))
      c.vtable);
  X86.align b Abi.slot_size;
  X86.global b (Abi.class_symbol c.name);
  X86.label b (Abi.class_symbol c.name);
  X86.quad_symbol b (Abi.class_name_symbol c.name);
  X86.long b (String.length c.name);
  X86.zero b 4;
  X86.quad_symbol b
    (match c.parent with None -> "0" | Some p -> Abi.class_symbol p);
  X86.long b (Abi.instance_size (List.length c.fields));
  X86.zero b 4;
  X86.quad_symbol b (if ptrs = [] then "0" else Abi.class_ptrs_symbol c.name);
  X86.long b (List.length ptrs);
  X86.long b (List.length c.vtable);
  X86.quad_symbol b
    (if c.vtable = [] then "0" else Abi.class_vtable_symbol c.name)

let emit_literal b i bytes =
  X86.align b Abi.slot_size;
  X86.label b (Abi.label_of_string i);
  X86.quad_symbol b Abi.string_class_symbol;
  X86.long b 0;
  X86.long b 0;
  X86.long b (String.length bytes);
  emit_bytes b bytes

let method_names (functions : Mir.func list) =
  let add acc name = if List.mem name acc then acc else acc @ [ name ] in
  List.fold_left
    (fun acc (f : Mir.func) ->
      List.fold_left
        (fun acc (block : Mir.block) ->
          List.fold_left
            (fun acc -> function
              | Mir.Nullcheck { method_name; _ } -> add acc method_name
              | _ -> acc)
            acc block.instrs)
        acc f.blocks)
    [] functions

let emit_data b (p : Loir.t) names =
  X86.section b ".rodata";
  List.iter
    (fun (name, bytes) ->
      X86.label b (Abi.support_literal_symbol name);
      emit_bytes b bytes)
    [
      ("int", "%d\000"); ("true", "true"); ("false", "false"); ("newline", "\n");
    ];
  List.iter
    (fun (name, class_name, stream) ->
      X86.align b Abi.slot_size;
      X86.label b (Abi.global_symbol name);
      X86.quad_symbol b (Abi.class_symbol class_name);
      X86.quad b 0L;
      X86.quad b (Int64.of_int stream))
    [ ("in", "Input", 0); ("out", "Output", 0); ("err", "Output", 1) ];
  List.iteri (emit_literal b) p.literals;
  List.iter (emit_class b) p.classes;
  List.iteri
    (fun i name ->
      X86.align b 1;
      X86.label b (Abi.label_of_method i);
      emit_bytes b name)
    names

let emit_text b =
  X86.text b;
  (* Built-in methods have vtable slots but no lowered function bodies.
     Adapt their receiver-first calling convention to the runtime ABI. *)
  List.iter
    (fun (name, symbol) ->
      X86.label b (Abi.method_symbol "Input" name);
      X86.jump b (Runtime.to_string symbol))
    [
      ("read_int", Runtime.Read_int);
      ("read_bool", Runtime.Read_bool);
      ("read_string", Runtime.Read_string);
      ("eof", Runtime.Eof);
    ];
  let outputs = Runtime.[ Print_int; Print_bool; Print_string; Println ] in
  List.iter
    (fun output ->
      X86.label b (Abi.method_symbol "Output" (Runtime.output_name output));
      X86.load b ~width:W32 ~dst:Rax
        ~src:(X86.Address.base_disp Rdi (Abi.field_offset 0));
      (match output with
      | Runtime.Print_int | Runtime.Print_bool | Runtime.Print_string ->
          X86.mov b ~width:W64 ~dst:Rdi ~src:Rsi;
          X86.mov b ~width:W32 ~dst:Rsi ~src:Rax
      | Runtime.Println -> X86.mov b ~width:W32 ~dst:Rdi ~src:Rax);
      X86.jump b (Abi.output_adapter_symbol output))
    outputs;
  (* Direct preamble calls carry the stream as their final argument.
     Tail calls preserve stack alignment and the runtime's return ABI. *)
  List.iter
    (fun output ->
      X86.label b (Abi.output_adapter_symbol output);
      let stream = if output = Runtime.Println then Rdi else Rsi in
      X86.test b ~width:W32 ~dst:stream ~src:stream;
      X86.branch b X86.Zero (Runtime.to_string (Runtime.Output output));
      (match output with
      | Runtime.Print_int ->
          X86.mov b ~width:W32 ~dst:Rdx ~src:Rdi;
          X86.lea b ~dst:Rsi
            ~src:(X86.Address.rip (Abi.support_literal_symbol "int"));
          X86.immediate b ~width:W32 ~dst:Rdi 2L;
          X86.xor b ~width:W32 ~dst:Rax ~src:Rax;
          X86.jump b (Abi.Libc_symbol.to_string Dprintf)
      | Runtime.Print_bool ->
          X86.lea b ~dst:Rsi
            ~src:(X86.Address.rip (Abi.support_literal_symbol "false"));
          X86.immediate b ~width:W32 ~dst:Rdx 5L;
          X86.test b ~width:W8 ~dst:Rdi ~src:Rdi;
          X86.branch b X86.Zero ".Lnative_bool_write";
          X86.lea b ~dst:Rsi
            ~src:(X86.Address.rip (Abi.support_literal_symbol "true"));
          X86.immediate b ~width:W32 ~dst:Rdx 4L;
          X86.label b ".Lnative_bool_write"
      | Runtime.Print_string ->
          X86.test b ~width:W64 ~dst:Rdi ~src:Rdi;
          X86.branch b X86.Not_zero ".Lnative_string_write";
          X86.ret b;
          X86.label b ".Lnative_string_write";
          X86.load b ~width:W32 ~dst:Rdx
            ~src:(X86.Address.base_disp Rdi Abi.string_length_offset);
          X86.lea b ~dst:Rsi
            ~src:(X86.Address.base_disp Rdi Abi.string_data_offset)
      | Runtime.Println ->
          X86.lea b ~dst:Rsi
            ~src:(X86.Address.rip (Abi.support_literal_symbol "newline"));
          X86.immediate b ~width:W32 ~dst:Rdx 1L);
      if output <> Runtime.Print_int then (
        X86.immediate b ~width:W32 ~dst:Rdi 2L;
        X86.jump b (Abi.Libc_symbol.to_string Write)))
    outputs

let emit_entry b (p : Loir.t) =
  X86.global b Abi.entry_symbol;
  X86.function_type b Abi.entry_symbol;
  X86.label b Abi.entry_symbol;
  X86.push b Rbp;
  X86.mov b ~width:W64 ~dst:Rbp ~src:Rsp;
  X86.sub_immediate b ~width:W64 ~dst:Rsp (Int64.of_int Abi.stack_alignment);
  X86.call b (Runtime.to_string Runtime_init);
  (* The verifier must know every immortal object before a root can hold it.
     Registration never collects; there are no managed roots at this point. *)
  let register symbol =
    X86.lea b ~dst:Rdi ~src:(X86.Address.rip symbol);
    X86.call b (Runtime.to_string Gc_register_static)
  in
  List.iter (fun name -> register (Abi.global_symbol name)) [ "in"; "out"; "err" ];
  List.iteri (fun i _ -> register (Abi.label_of_string i)) p.literals;
  X86.call b Abi.start_symbol;
  X86.store b ~width:W32 ~dst:(X86.Address.base_disp Rbp (-4)) ~src:Rax;
  X86.call b (Runtime.to_string Runtime_shutdown);
  X86.load b ~width:W32 ~dst:Rax ~src:(X86.Address.base_disp Rbp (-4));
  X86.leave b;
  X86.ret b;
  X86.function_size b Abi.entry_symbol
