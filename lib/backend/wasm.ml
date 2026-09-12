open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Typed_ast

(* Object layout on wasm32 (runtime ABI, wasm pointer width). The header is
   class_descriptor, gc_bits, flags; fields follow it, one i32 each. *)
let header_size = 12
let field_offset index = header_size + (4 * index)

(* A ClassDescriptor is eight i32s: name, name_len, parent, instance_size,
   pointer_offsets, pointer_count, vtable_size, vtable. *)
let descriptor_size = 32
let descriptor_vtable_offset = 28

(* A StringObject is the header, the byte length, then the bytes. *)
let string_length_offset = 12
let string_data_offset = 16

(* A ShadowFrame is parent, num_roots, then the roots. Frames are carved from
   the linker's stack, which stays 16-byte aligned. *)
let root_offset index = 8 + (4 * index)
let frame_size roots = (8 + (4 * roots) + 15) land lnot 15

(* The Output singletons carry one hidden field telling stdout from stderr. *)
let stream_offset = field_offset 0

let is_pointer : Ast.ty -> bool = function
  | TString | TClass _ -> true
  | TInt | TBool | TVoid -> false

let method_symbol ~owner name = Printf.sprintf "lo.user.%s.%s" owner name
let constructor_symbol ~owner arity = Printf.sprintf "lo.ctor.%s.%d" owner arity
let class_symbol name = "lo.class." ^ name
let vtable_symbol name = "lo.vtable." ^ name
let pointers_symbol name = "lo.ptrs." ^ name
let name_symbol name = "lo.name." ^ name

let global_symbol : Binding.global -> string = function
  | In -> "lo.preamble.in"
  | Out -> "lo.preamble.out"
  | Err -> "lo.preamble.err"

let instruction text = "  " ^ text ^ "\n"
let const value = instruction ("i32.const " ^ value)
let call symbol = instruction ("call " ^ symbol)
let local_get index = instruction ("local.get " ^ Int.to_string index)
let local_set index = instruction ("local.set " ^ Int.to_string index)
let load offset = instruction ("i32.load " ^ Int.to_string offset)
let store offset = instruction ("i32.store " ^ Int.to_string offset)
let i32s count = String.concat ", " (List.init count (fun _ -> "i32"))

let functype symbol ~params ~results =
  Printf.sprintf ".functype %s (%s) -> (%s)" symbol (i32s params) (i32s results)

(* [results] is 1 for a value-returning method, else 0. *)
let signature_of (target : Method_ref.t) =
  (1 + List.length target.params, if target.ret = TVoid then 0 else 1)

module String_pool = struct
  module String_map = Map.Make (String)

  type literal = { label : string; byte_length : int }
  type t = literal String_map.t ref

  let create () = ref String_map.empty

  let add strings bytes =
    match String_map.find_opt bytes !strings with
    | Some literal -> literal
    | None ->
        let literal =
          {
            label = ".L.str." ^ Int.to_string (String_map.cardinal !strings);
            byte_length = String.length bytes;
          }
        in
        strings := String_map.add bytes literal !strings;
        literal

  (* Push the literal's address and byte length. *)
  let push strings bytes =
    let { label; byte_length } = add strings bytes in
    const label ^ const (Int.to_string byte_length)

  let literals strings = String_map.bindings !strings
end

(* The declaration pre-scan: every class is known before any body is emitted,
   so a call can find its vtable slot and a `new` its String fields. *)
module Layout = struct
  type t = Class.t list

  let find (classes : t) name =
    List.find (fun (c : Class.t) -> c.name = name) classes

  (* Vtable slots follow declaration order. *)
  let slot classes (target : Method_ref.t) =
    let rec index i = function
      | [] -> invalid_arg ("Wasm.Layout.slot: " ^ target.name)
      | (m : Method.t) :: rest ->
          if m.target.name = target.name then i else index (i + 1) rest
    in
    index 0 (find classes target.owner).methods

  let string_fields classes name =
    List.filter (fun (f : Field.t) -> f.ty = TString) (find classes name).fields

  let instance_size (c : Class.t) =
    header_size
    + (4 * List.length c.fields)
    + if c.name = "Output" then 4 else 0
end

(* One function under emission. Pointer-typed variables live only in the
   frame's root slots, where the collector can see and update them; scalars
   and the frame address live in wasm locals. Wasm local numbering: `this` and
   the formals are the parameters, then the hoisted locals, then [fp], then
   the scalar temporaries. Temporaries are claimed while an argument list is
   evaluated and released once it is pushed. *)
type env = {
  layout : Layout.t;
  strings : String_pool.t;
  roots : (int * int) list;  (** frame slot of a pointer variable -> root *)
  formals : int;
  fixed_roots : int;  (** `this` and the pointer variables *)
  fp : int;
  scalar_base : int;
  mutable temp_roots : int;
  mutable max_temp_roots : int;
  mutable temp_scalars : int;
  mutable max_temp_scalars : int;
}

let load_root env root = local_get env.fp ^ load (root_offset root)
let this env = load_root env 0

let root_of env (v : Var.t) =
  match List.assoc_opt v.slot env.roots with
  | Some root -> root
  | None -> invalid_arg ("Wasm: no root for " ^ v.name)

(* A value parked while later operands are evaluated. *)
type held = Root of int | Scalar of int

let hold env ty =
  if is_pointer ty then (
    let root = env.fixed_roots + env.temp_roots in
    env.temp_roots <- env.temp_roots + 1;
    env.max_temp_roots <- max env.max_temp_roots env.temp_roots;
    Root root)
  else
    let local = env.scalar_base + env.temp_scalars in
    env.temp_scalars <- env.temp_scalars + 1;
    env.max_temp_scalars <- max env.max_temp_scalars env.temp_scalars;
    Scalar local

let park env held value =
  match held with
  | Root root -> local_get env.fp ^ value ^ store (root_offset root)
  | Scalar local -> value ^ local_set local

let unpark env = function
  | Root root -> load_root env root
  | Scalar local -> local_get local

let with_temps env emit =
  let roots = env.temp_roots and scalars = env.temp_scalars in
  let text = emit () in
  env.temp_roots <- roots;
  env.temp_scalars <- scalars;
  text

(* Every runtime entry point is a safepoint, and every method may reach one. *)
let rec may_collect (e : Expr.t) =
  match e.desc with
  | Lit (LString _) | New _ | MethodCall _ -> true
  | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
      true
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
  | Unary ((Ineg | Not), x) -> may_collect x
  | Binary (_, l, r) -> may_collect l || may_collect r
  | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b

(* An argument-list entry: its code, its type, and whether it may collect. *)
type operand = { emit : unit -> string; ty : Ast.ty; collects : bool }

let binary : Expr.binop -> string = function
  | Iadd -> instruction "i32.add"
  | Isub -> instruction "i32.sub"
  | Imul -> instruction "i32.mul"
  | Idiv -> call "lo.idiv"
  | Imod -> call "lo.imod"
  | Ilt -> instruction "i32.lt_s"
  | Igt -> instruction "i32.gt_s"
  | Ieq | Req -> instruction "i32.eq"
  | And | Or -> invalid_arg "Wasm.binary: short-circuit operator"
  | Sconcat -> call "lo_string_concat"
  | Srepeat -> call "lo_string_repeat"
  | Seq -> call "lo_string_compare" ^ instruction "i32.eqz"
  | Slt -> call "lo_string_compare" ^ const "0" ^ instruction "i32.lt_s"
  | Sgt -> call "lo_string_compare" ^ const "0" ^ instruction "i32.gt_s"

let rec expr env (e : Expr.t) =
  match e.desc with
  | Lit (LInt n) -> const (Int32.to_string n)
  | Lit (LBool b) -> const (if b then "1" else "0")
  | Lit (LString "") -> const "LO_EMPTY_STRING"
  | Lit (LString s) -> String_pool.push env.strings s ^ call "lo_string_new"
  | Var (Local v) ->
      if is_pointer v.ty then load_root env (root_of env v)
      else local_get (v.slot + 1)
  | Var (Field f) -> this env ^ load (field_offset f.index)
  | Var (Global g) -> const (global_symbol g)
  | This -> this env
  | Null -> const "0"
  | New (target, actuals) -> construct env target actuals
  | MethodCall c -> dispatch env c
  | Unary (Ineg, x) -> const "0" ^ expr env x ^ instruction "i32.sub"
  | Unary (Not, x) -> expr env x ^ instruction "i32.eqz"
  | Unary (Srev, x) -> expr env x ^ call "lo_string_reverse"
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      expr env l ^ instruction "if i32" ^ expr env r ^ instruction "else"
      ^ const "0" ^ instruction "end_if"
  | Binary (Or, l, r) ->
      expr env l ^ instruction "if i32" ^ const "1" ^ instruction "else"
      ^ expr env r ^ instruction "end_if"
  | Binary (op, l, r) ->
      with_temps env (fun () ->
          let stores, loads = stage env [ operand env l; operand env r ] in
          stores ^ loads ^ binary op)
  | Cond (c, yes, no) ->
      expr env c ^ instruction "if i32" ^ expr env yes ^ instruction "else"
      ^ expr env no ^ instruction "end_if"

and operand env (e : Expr.t) =
  { emit = (fun () -> expr env e); ty = e.ty; collects = may_collect e }

(* Code that evaluates [operands] left to right and code that pushes their
   values, in that order. They are one and the same unless a pointer would
   sit on the operand stack, invisible to the collector, while a later
   operand collects: then every value is parked until all are computed.
   [always] parks them regardless, for a caller that collects in between. *)
and stage ?(always = false) env operands =
  let rec exposed = function
    | [] -> false
    | o :: rest ->
        (is_pointer o.ty && List.exists (fun o -> o.collects) rest)
        || exposed rest
  in
  if not (always || exposed operands) then
    ("", String.concat "" (List.map (fun o -> o.emit ()) operands))
  else
    let held = List.map (fun o -> (hold env o.ty, o)) operands in
    ( String.concat "" (List.map (fun (h, o) -> park env h (o.emit ())) held),
      String.concat "" (List.map (fun (h, _) -> unpark env h) held) )

(* Evaluate the actuals, allocate, default the String fields, run the
   constructor, and leave the object. *)
and construct env (target : Constructor_ref.t) actuals =
  with_temps env (fun () ->
      let stores, loads =
        stage ~always:true env (List.map (operand env) actuals)
      in
      let obj = hold env (TClass target.owner) in
      let empty_string (f : Field.t) =
        unpark env obj ^ const "LO_EMPTY_STRING" ^ store (field_offset f.index)
      in
      stores
      ^ park env obj (const (class_symbol target.owner) ^ call "lo_alloc")
      ^ String.concat ""
          (List.map empty_string (Layout.string_fields env.layout target.owner))
      ^ unpark env obj ^ loads
      ^ call (constructor_symbol ~owner:target.owner (List.length actuals))
      ^ unpark env obj)

(* Receiver first, then the actuals, then the null check, then the vtable. *)
and dispatch env { receiver; target; actuals } =
  with_temps env (fun () ->
      let held = hold env receiver.ty in
      let self =
        {
          emit = (fun () -> unpark env held);
          ty = receiver.ty;
          collects = false;
        }
      in
      let receiver = park env held (expr env receiver) in
      let stores, loads = stage env (self :: List.map (operand env) actuals) in
      let params, results = signature_of target in
      receiver ^ stores ^ unpark env held ^ instruction "i32.eqz"
      ^ instruction "if"
      ^ String_pool.push env.strings target.name
      ^ call "lo_abort_null_receiver"
      ^ instruction "unreachable" ^ instruction "end_if" ^ loads
      ^ unpark env held ^ load 0
      ^ load descriptor_vtable_offset
      ^ load (4 * Layout.slot env.layout target)
      ^ instruction
          (Printf.sprintf "call_indirect (%s) -> (%s)" (i32s params)
             (i32s results)))

(* Labels are counted from the function's outermost block, index 0, which a
   return branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let branch control index =
  instruction ("br " ^ Int.to_string (control.depth - 1 - index))

let rec stmt env control (s : Stmt.t) =
  match s.desc with
  | Assign (Local v, e) ->
      if is_pointer v.ty then
        local_get env.fp ^ expr env e ^ store (root_offset (root_of env v))
      else expr env e ^ local_set (v.slot + 1)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect;
         nothing collects between the two, so a wasm local holds it whatever
         its type. Pointer stores go through the write barrier the ABI
         mandates. *)
      with_temps env (fun () ->
          let value = hold env TInt in
          park env value (expr env e)
          ^ this env
          ^
          if is_pointer f.ty then
            const (Int.to_string (field_offset f.index))
            ^ unpark env value ^ call "lo_gc_write_barrier"
          else unpark env value ^ store (field_offset f.index))
  | CallStmt c -> dispatch env c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      expr env c ^ instruction "if" ^ block env inner yes ^ instruction "else"
      ^ block env inner no ^ instruction "end_if"
  | While (c, body) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      instruction "block" ^ instruction "loop" ^ expr env c
      ^ instruction "i32.eqz" ^ instruction "br_if 1" ^ block env inner body
      ^ instruction "br 0" ^ instruction "end_loop" ^ instruction "end_block"
  | Break -> (
      match control.loop_exit with
      | Some index -> branch control index
      | None -> invalid_arg "Wasm: break outside a loop")
  | Return e -> expr env e ^ branch control 0
  | Skip -> ""

and block env control body =
  String.concat "" (List.map (stmt env control) (Nonempty.to_list body))

(* A function's roots: `this`, then every pointer formal and local. *)
let function_env layout strings ~(formals : Var.t list) ~(locals : Var.t list) =
  let pointers = List.filter (fun (v : Var.t) -> is_pointer v.ty) in
  let roots =
    List.mapi
      (fun i (v : Var.t) -> (v.slot, i + 1))
      (pointers formals @ pointers locals)
  in
  let fp = 1 + List.length formals + List.length locals in
  {
    layout;
    strings;
    roots;
    formals = List.length formals;
    fixed_roots = 1 + List.length roots;
    fp;
    scalar_base = fp + 1;
    temp_roots = 0;
    max_temp_roots = 0;
    temp_scalars = 0;
    max_temp_scalars = 0;
  }

(* The frame is registered on entry and released after the body's block,
   which every return branches to. Pointer formals are copied into their
   roots and never read from their parameters again. *)
let define env ~symbol ~params ~results ~locals body =
  let roots = env.fixed_roots + env.max_temp_roots in
  let size = Int.to_string (frame_size roots) in
  let init root =
    let value =
      match List.find_opt (fun (_, r) -> r = root) env.roots with
      | Some (slot, _) when slot < env.formals -> local_get (slot + 1)
      | Some _ -> const "0"
      | None -> if root = 0 then local_get 0 else const "0"
    in
    local_get env.fp ^ value ^ store (root_offset root)
  in
  let prologue =
    instruction "global.get __stack_pointer"
    ^ const size ^ instruction "i32.sub"
    ^ instruction ("local.tee " ^ Int.to_string env.fp)
    ^ instruction "global.set __stack_pointer"
    ^ local_get env.fp
    ^ const (Int.to_string roots)
    ^ store 4
    ^ String.concat "" (List.init roots init)
    ^ local_get env.fp ^ call "lo_push_frame"
  in
  let epilogue =
    call "lo_pop_frame" ^ local_get env.fp ^ const size ^ instruction "i32.add"
    ^ instruction "global.set __stack_pointer"
  in
  let wasm_locals = locals + 1 + env.max_temp_scalars in
  String.concat "\n"
    [
      "";
      Printf.sprintf ".section .text.%s,\"\",@" symbol;
      ".globl " ^ symbol;
      ".type " ^ symbol ^ ",@function";
      symbol ^ ":";
      "  " ^ functype symbol ~params ~results;
      "";
    ]
  ^ instruction (".local " ^ i32s wasm_locals)
  ^ prologue
  ^ instruction (if results = 0 then "block" else "block i32")
  ^ body
  ^ (if results = 0 then "" else instruction "unreachable")
  ^ instruction "end_block" ^ epilogue ^ instruction "end_function"

let define_method layout strings ~owner (m : Method.t) body =
  let env = function_env layout strings ~formals:m.formals ~locals:m.locals in
  let params, results = signature_of m.target in
  let body = body env in
  define env
    ~symbol:(method_symbol ~owner m.target.name)
    ~params ~results ~locals:(List.length m.locals) body

let source_method layout strings ~owner (m : Method.t) body =
  define_method layout strings ~owner m (fun env ->
      block env { depth = 1; loop_exit = None } body)

(* The preamble bodies: Input reads through the runtime; Output prints through
   the runtime for stdout and through the host's stderr import otherwise. *)
let intrinsic_method layout strings ~owner (m : Method.t)
    (intrinsic : Method.intrinsic) =
  let to_stderr text =
    local_get 0 ^ load stream_offset ^ instruction "if" ^ text
    ^ instruction "else"
  in
  let leave = branch { depth = 1; loop_exit = None } 0 in
  define_method layout strings ~owner m (fun env ->
      match intrinsic with
      | Read_int -> call "lo_read_int" ^ leave
      | Read_bool -> call "lo_read_bool" ^ leave
      | Read_string -> call "lo_read_string" ^ leave
      | Eof -> call "lo_eof" ^ leave
      | Print_int ->
          to_stderr (local_get 1 ^ call "lo.stderr.int")
          ^ local_get 1 ^ call "lo_print_int" ^ instruction "end_if"
      | Print_bool ->
          to_stderr
            (local_get 1 ^ instruction "if"
            ^ String_pool.push env.strings "true"
            ^ call "host_write_stderr" ^ instruction "else"
            ^ String_pool.push env.strings "false"
            ^ call "host_write_stderr" ^ instruction "end_if")
          ^ local_get 1 ^ call "lo_print_bool" ^ instruction "end_if"
      | Print_string ->
          to_stderr
            (local_get 1
            ^ const (Int.to_string string_data_offset)
            ^ instruction "i32.add" ^ local_get 1 ^ load string_length_offset
            ^ call "host_write_stderr")
          ^ local_get 1 ^ call "lo_print_string" ^ instruction "end_if"
      | Println ->
          to_stderr
            (String_pool.push env.strings "\n" ^ call "host_write_stderr")
          ^ call "lo_println" ^ instruction "end_if")

let define_constructor layout strings ~owner (c : Constructor.t) =
  let env = function_env layout strings ~formals:c.formals ~locals:c.locals in
  let delegate (d : Constructor.delegation) =
    (* `this` is pushed like a receiver: parked if an actual may collect. *)
    with_temps env (fun () ->
        let this_operand =
          { emit = (fun () -> this env); ty = TClass owner; collects = false }
        in
        let stores, loads =
          stage env (this_operand :: List.map (operand env) d.actuals)
        in
        stores ^ loads
        ^ call (constructor_symbol ~owner (List.length d.actuals)))
  in
  let body =
    Option.fold ~none:"" ~some:delegate c.delegate
    ^ String.concat ""
        (List.map (stmt env { depth = 1; loop_exit = None }) c.body)
  in
  define env
    ~symbol:(constructor_symbol ~owner (List.length c.formals))
    ~params:(1 + List.length c.formals)
    ~results:0 ~locals:(List.length c.locals) body

let class_functions layout strings (c : Class.t) =
  String.concat ""
    (List.map
       (fun (m : Method.t) ->
         match m.body with
         | Source body -> source_method layout strings ~owner:c.name m body
         | Intrinsic i -> intrinsic_method layout strings ~owner:c.name m i)
       c.methods)
  ^ String.concat ""
      (List.map
         (define_constructor layout strings ~owner:c.name)
         c.constructors)

let data_block ~section symbol ~size lines =
  String.concat "\n"
    ([
       "";
       Printf.sprintf ".section .%s.%s,\"\",@" section symbol;
       ".p2align 2";
       ".type " ^ symbol ^ ",@object";
       symbol ^ ":";
     ]
    @ List.map (fun line -> "  " ^ line) lines
    @ [ Printf.sprintf ".size %s, %d" symbol size; "" ])

let int32s values = List.map (fun v -> ".int32 " ^ v) values

(* The name, pointer offsets, vtable and descriptor of one class. *)
let class_data (c : Class.t) =
  let pointer_offsets =
    List.filter_map
      (fun (f : Field.t) ->
        if is_pointer f.ty then Some (Int.to_string (field_offset f.index))
        else None)
      c.fields
  in
  let vtable =
    List.map
      (fun (m : Method.t) -> method_symbol ~owner:c.name m.target.name)
      c.methods
  in
  data_block ~section:"rodata" (name_symbol c.name)
    ~size:(String.length c.name + 1)
    [ Printf.sprintf ".ascii %S" c.name; ".int8 0" ]
  ^ data_block ~section:"rodata" (pointers_symbol c.name)
      ~size:(4 * List.length pointer_offsets)
      (int32s pointer_offsets)
  ^ data_block ~section:"rodata" (vtable_symbol c.name)
      ~size:(4 * List.length vtable)
      (int32s vtable)
  ^ data_block ~section:"rodata" (class_symbol c.name) ~size:descriptor_size
      (int32s
         [
           name_symbol c.name;
           Int.to_string (String.length c.name);
           "0";
           Int.to_string (Layout.instance_size c);
           pointers_symbol c.name;
           Int.to_string (List.length pointer_offsets);
           Int.to_string (List.length vtable);
           vtable_symbol c.name;
         ])

(* The pre-bound names are static objects outside the collected heap. *)
let preamble_data =
  data_block ~section:"data" (global_symbol In) ~size:header_size
    (int32s [ class_symbol "Input"; "0"; "0" ])
  ^ data_block ~section:"data" (global_symbol Out) ~size:(header_size + 4)
      (int32s [ class_symbol "Output"; "0"; "0"; "0" ])
  ^ data_block ~section:"data" (global_symbol Err) ~size:(header_size + 4)
      (int32s [ class_symbol "Output"; "0"; "0"; "1" ])
  ^ data_block ~section:"data" "lo.scratch" ~size:12
      (List.init 12 (fun _ -> ".int8 0"))

let literal_data (bytes, { String_pool.label; byte_length }) =
  (* Numeric bytes preserve UTF-8 and NUL without assembly escaping. *)
  data_block ~section:"rodata" label ~size:byte_length
    (List.init byte_length (fun i ->
         ".int8 " ^ Int.to_string (Char.code bytes.[i])))

let runtime_signatures =
  [
    functype "lo_runtime_init" ~params:0 ~results:0;
    functype "lo_runtime_shutdown" ~params:0 ~results:0;
    functype "lo_alloc" ~params:1 ~results:1;
    functype "lo_push_frame" ~params:1 ~results:0;
    functype "lo_pop_frame" ~params:0 ~results:0;
    functype "lo_gc_write_barrier" ~params:3 ~results:0;
    functype "lo_abort_null_receiver" ~params:2 ~results:0;
    functype "lo_string_new" ~params:2 ~results:1;
    functype "lo_string_concat" ~params:2 ~results:1;
    functype "lo_string_repeat" ~params:2 ~results:1;
    functype "lo_string_compare" ~params:2 ~results:1;
    functype "lo_string_reverse" ~params:1 ~results:1;
    functype "lo_print_int" ~params:1 ~results:0;
    functype "lo_print_bool" ~params:1 ~results:0;
    functype "lo_print_string" ~params:1 ~results:0;
    functype "lo_println" ~params:0 ~results:0;
    functype "lo_read_int" ~params:0 ~results:1;
    functype "lo_read_bool" ~params:0 ~results:1;
    functype "lo_read_string" ~params:0 ~results:1;
    functype "lo_eof" ~params:0 ~results:1;
    functype "host_write_stderr" ~params:2 ~results:0;
    ".import_module host_write_stderr, host";
    ".import_name host_write_stderr, host_write_stderr";
    ".globaltype __stack_pointer, i32";
  ]

(* LiveOak division returns -1 for a zero divisor and wraps INT_MIN / -1.
   Remainder needs only the zero-divisor override: x % 0 returns x. *)
let integer_helpers =
  {|
.section .text.lo.idiv,"",@
.type lo.idiv,@function
lo.idiv:
  .functype lo.idiv (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  i32.const -1
  else
  local.get 0
  i32.const -2147483648
  i32.eq
  local.get 1
  i32.const -1
  i32.eq
  i32.and
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.div_s
  end_if
  end_if
  end_function

.section .text.lo.imod,"",@
.type lo.imod,@function
lo.imod:
  .functype lo.imod (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.rem_s
  end_if
  end_function
|}

(* Decimal formatting for `err.print_int`: digits are written backwards into
   the scratch buffer (at most ten, plus a sign) and handed to the host. The
   magnitude is unsigned so INT_MIN needs no special case. *)
let stderr_helpers =
  {|
.section .text.lo.stderr.int,"",@
.type lo.stderr.int,@function
lo.stderr.int:
  .functype lo.stderr.int (i32) -> ()
  .local i32, i32
  i32.const lo.scratch
  i32.const 12
  i32.add
  local.set 1
  local.get 0
  local.set 2
  local.get 0
  i32.const 0
  i32.lt_s
  if
  i32.const 0
  local.get 0
  i32.sub
  local.set 2
  end_if
  loop
  local.get 1
  i32.const 1
  i32.sub
  local.tee 1
  local.get 2
  i32.const 10
  i32.rem_u
  i32.const 48
  i32.add
  i32.store8 0
  local.get 2
  i32.const 10
  i32.div_u
  local.tee 2
  br_if 0
  end_loop
  local.get 0
  i32.const 0
  i32.lt_s
  if
  local.get 1
  i32.const 1
  i32.sub
  local.tee 1
  i32.const 45
  i32.store8 0
  end_if
  local.get 1
  i32.const lo.scratch
  i32.const 12
  i32.add
  local.get 1
  i32.sub
  call host_write_stderr
  end_function
|}

(* The synthesized entry: initialize the runtime, construct `Main` with its
   zero-argument constructor, and return what `main` returns. Its frame holds
   the one root, the `Main` object. *)
let entry layout =
  let size = Int.to_string (frame_size 1) in
  let empty_string (f : Field.t) =
    local_get 0
    ^ load (root_offset 0)
    ^ const "LO_EMPTY_STRING"
    ^ store (field_offset f.index)
  in
  String.concat "\n"
    [
      "";
      ".section .text.lo_entry,\"\",@";
      ".globl lo_entry";
      ".type lo_entry,@function";
      "lo_entry:";
      "  .functype lo_entry () -> (i32)";
      "";
    ]
  ^ instruction ".local i32" ^ call "lo_runtime_init"
  ^ instruction "global.get __stack_pointer"
  ^ const size ^ instruction "i32.sub" ^ instruction "local.tee 0"
  ^ instruction "global.set __stack_pointer"
  ^ local_get 0 ^ const "1" ^ store 4 ^ local_get 0 ^ const "0"
  ^ store (root_offset 0)
  ^ local_get 0 ^ call "lo_push_frame" ^ local_get 0
  ^ const (class_symbol "Main")
  ^ call "lo_alloc"
  ^ store (root_offset 0)
  ^ String.concat ""
      (List.map empty_string (Layout.string_fields layout "Main"))
  ^ local_get 0
  ^ load (root_offset 0)
  ^ call (constructor_symbol ~owner:"Main" 0)
  ^ local_get 0
  ^ load (root_offset 0)
  ^ call (method_symbol ~owner:"Main" "main")
  ^ call "lo_pop_frame" ^ local_get 0 ^ const size ^ instruction "i32.add"
  ^ instruction "global.set __stack_pointer"
  ^ call "lo_runtime_shutdown" ^ instruction "end_function"

type t = Layout.t

let create (Program classes) = classes

let to_string (classes : t) =
  let strings = String_pool.create () in
  let user_signatures =
    List.concat_map
      (fun (c : Class.t) ->
        List.map
          (fun (m : Method.t) ->
            let params, results = signature_of m.target in
            functype
              (method_symbol ~owner:c.name m.target.name)
              ~params ~results)
          c.methods
        @ List.map
            (fun (k : Constructor.t) ->
              let arity = List.length k.formals in
              functype
                (constructor_symbol ~owner:c.name arity)
                ~params:(1 + arity) ~results:0)
            c.constructors)
      classes
  in
  (* Functions first: they fill the string pool the data section prints. *)
  let functions =
    String.concat "" (List.map (class_functions classes strings) classes)
    ^ entry classes
  in
  String.concat "\n"
    (runtime_signatures
    @ [
        functype "lo.idiv" ~params:2 ~results:1;
        functype "lo.imod" ~params:2 ~results:1;
        functype "lo.stderr.int" ~params:1 ~results:0;
        functype "lo_entry" ~params:0 ~results:1;
      ]
    @ user_signatures)
  ^ "\n" ^ integer_helpers ^ stderr_helpers ^ functions
  ^ String.concat "" (List.map class_data classes)
  ^ preamble_data
  ^ String.concat "" (List.map literal_data (String_pool.literals strings))

let write channel wasm = output_string channel (to_string wasm)
