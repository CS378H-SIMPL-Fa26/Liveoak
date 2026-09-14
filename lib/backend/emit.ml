open Wasm
module Layout = Liveoak_ir.Layout
open Liveoak_sema

(* ------------------------------------------------------------------------ *)
(* Expr                                                                      *)

let i32 n = "i32.const " ^ Int.to_string n
let address symbol = "i32.const " ^ symbol
let load offset = "i32.load " ^ Int.to_string offset
let store offset = "i32.store " ^ Int.to_string offset

let binary : Typed_ast.Expr.binop -> Body.t = function
  | Iadd -> [ "i32.add" ]
  | Isub -> [ "i32.sub" ]
  | Imul -> [ "i32.mul" ]
  | Idiv -> [ "call lo.idiv" ]
  | Imod -> [ "call lo.imod" ]
  | Ilt -> [ "i32.lt_s" ]
  | Igt -> [ "i32.gt_s" ]
  | Ieq | Req -> [ "i32.eq" ]
  | And | Or -> invalid_arg "Emit.binary: short-circuit operator"
  | Sconcat -> [ "call lo_string_concat" ]
  | Srepeat -> [ "call lo_string_repeat" ]
  | Seq -> [ "call lo_string_compare"; "i32.eqz" ]
  | Slt -> [ "call lo_string_compare"; i32 0; "i32.lt_s" ]
  | Sgt -> [ "call lo_string_compare"; i32 0; "i32.gt_s" ]

let rec expr mem frame (e : Typed_ast.Expr.t) : Body.t =
  match e.desc with
  | Lit (LInt n) -> [ "i32.const " ^ Int32.to_string n ]
  | Lit (LBool b) -> [ i32 (if b then 1 else 0) ]
  | Lit (LString "") -> [ address Abi_constants.empty_string ]
  | Lit (LString s) -> Memory.literal mem s @ [ "call lo_string_new" ]
  | Var (Local v) -> Frame.read frame (Frame.place frame v)
  | Var (Field f) ->
      Frame.read frame (Frame.self frame)
      @ [ load (Abi_constants.field_offset f.index) ]
  | Var (Global g) -> [ address (Abi_constants.global_symbol g) ]
  | This -> Frame.read frame (Frame.self frame)
  | Null -> [ i32 0 ]
  | New (target, actuals) ->
      (* The actuals, then the allocation (a safepoint, so they are parked),
         the String fields' defaults, the constructor, and the object. *)
      let stores, loads = stage ~always:true mem frame actuals in
      let obj = Frame.temporary frame ~pointer:true in
      let empty_string (f : Typed_ast.Field.t) =
        Frame.read frame obj
        @ [
            address Abi_constants.empty_string;
            store (Abi_constants.field_offset f.index);
          ]
      in
      stores
      @ Frame.write frame obj
          [ address (Abi_constants.class_symbol target.owner); "call lo_alloc" ]
      @ List.concat_map empty_string
          (Abi_constants.string_fields (Memory.layout mem) target.owner)
      @ Frame.read frame obj @ loads
      @ [
          "call "
          ^ Abi_constants.constructor_symbol ~owner:target.owner
              (List.length actuals);
        ]
      @ Frame.read frame obj
  | MethodCall c -> call mem frame c
  | Unary (Ineg, x) -> (i32 0 :: expr mem frame x) @ [ "i32.sub" ]
  | Unary (Not, x) -> expr mem frame x @ [ "i32.eqz" ]
  | Unary (Srev, x) -> expr mem frame x @ [ "call lo_string_reverse" ]
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      expr mem frame l @ Body.if_ ~result:true (expr mem frame r) [ i32 0 ]
  | Binary (Or, l, r) ->
      expr mem frame l @ Body.if_ ~result:true [ i32 1 ] (expr mem frame r)
  | Binary (op, l, r) ->
      let stores, loads = stage mem frame [ l; r ] in
      stores @ loads @ binary op
  | Cond (c, yes, no) ->
      expr mem frame c
      @ Body.if_ ~result:true (expr mem frame yes) (expr mem frame no)
  | Cast (Upcast, operand) -> expr mem frame operand
  | Cast (Downcast, operand) ->
      let target =
        match e.ty with
        | TClass name -> name
        | _ -> invalid_arg "Emit.expr: cast result is not a class"
      in
      expr mem frame operand
      @ [ address (Abi_constants.class_symbol target); "call lo_cast_check" ]
  | InstanceOf (operand, target) ->
      expr mem frame operand
      @ [ address (Abi_constants.class_symbol target); "call lo_instanceof" ]

(* Receiver, then the actuals, then the null check, then dispatch. A direct
   call ([super.m(...)]) has [this] as receiver and a statically resolved
   target, so it needs neither the check nor the vtable. *)
and call mem frame
    ({ receiver; target; actuals; dispatch } : Typed_ast.Expr.call) =
  let self = Frame.temporary frame ~pointer:true in
  let receiver = Frame.write frame self (expr mem frame receiver) in
  let stores, loads = stage ~receiver:self mem frame actuals in
  match dispatch with
  | Direct ->
      receiver @ stores @ loads
      @ [
          "call " ^ Abi_constants.method_symbol ~owner:target.owner target.name;
        ]
  | Virtual ->
      let abort =
        Memory.literal mem target.name
        @ [ "call lo_abort_null_receiver"; "unreachable" ]
      in
      receiver @ stores @ Frame.read frame self @ [ "i32.eqz" ]
      @ Body.if_ abort [] @ loads @ Frame.read frame self
      @ [
          load 0;
          load Abi_constants.descriptor_vtable_offset;
          load (4 * Layout.slot (Memory.layout mem) target);
          "call_indirect "
          ^ Signature.to_string (Abi_constants.signature_of target);
        ]

(* Helper: code that evaluates the actuals left to right, and code that
   pushes them (after [receiver], when given), in that order. They are one
   and the same unless a pointer would sit on the operand stack, invisible
   to the collector, while a later actual collects: then every value is
   parked until all are computed. [always] parks them regardless, for a
   caller that collects in between. Temporaries claimed belong to the
   caller's [Frame.with_temps]. *)
and stage ?(always = false) ?receiver mem frame
    (actuals : Typed_ast.Expr.t list) =
  let push_receiver =
    match receiver with Some self -> Frame.read frame self | None -> []
  in
  if not (always || Frame.staged ~receiver:(Option.is_some receiver) actuals)
  then ([], push_receiver @ List.concat_map (expr mem frame) actuals)
  else
    let held =
      List.map
        (fun (e : Typed_ast.Expr.t) ->
          Frame.temporary frame ~pointer:(Abi_constants.is_pointer e.ty))
        actuals
    in
    ( List.concat
        (List.map2
           (fun h e -> Frame.write frame h (expr mem frame e))
           held actuals),
      push_receiver @ List.concat_map (Frame.read frame) held )

(* ------------------------------------------------------------------------ *)
(* Stmt                                                                      *)

(* Labels are counted from the function's outermost block, index 0, which a
   return branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let body = { depth = 1; loop_exit = None }
let branch control index = [ "br " ^ Int.to_string (control.depth - 1 - index) ]

(* Return what [value] computes, from the body's top level. *)
let return_ frame value =
  Frame.write frame (Frame.result frame) value @ branch body 0

let rec stmt mem frame control (s : Typed_ast.Stmt.t) : Body.t =
  match s.desc with
  | Assign (Local v, e) ->
      Frame.write frame (Frame.place frame v) (expr mem frame e)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect;
         nothing collects between the two, so a wasm local holds it whatever
         its type. Pointer stores go through the write barrier the ABI
         mandates. *)
      let value = Frame.temporary frame ~pointer:false in
      let store =
        if Abi_constants.is_pointer f.ty then
          (i32 (Abi_constants.field_offset f.index) :: Frame.read frame value)
          @ [ "call lo_gc_write_barrier" ]
        else
          Frame.read frame value
          @ [ store (Abi_constants.field_offset f.index) ]
      in
      Frame.write frame value (expr mem frame e)
      @ Frame.read frame (Frame.self frame)
      @ store
  | CallStmt c -> call mem frame c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      expr mem frame c
      @ Body.if_ (block mem frame inner yes) (block mem frame inner no)
  | While (c, b) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      Body.block
        (Body.loop
           (expr mem frame c @ [ "i32.eqz"; "br_if 1" ]
          @ block mem frame inner b @ [ "br 0" ]))
  | Break -> (
      match control.loop_exit with
      | Some index -> branch control index
      | None -> invalid_arg "Emit.stmt: break outside a loop")
  | Return e ->
      Frame.write frame (Frame.result frame) (expr mem frame e)
      @ branch control 0
  | Skip -> []

and block mem frame control (b : Typed_ast.Stmt.block) =
  List.concat_map (stmt mem frame control) (Liveoak_support.Nonempty.to_list b)

let block mem frame b = block mem frame body b

(* ------------------------------------------------------------------------ *)
(* Method                                                                    *)

(* Helper: the preamble's bodies. Input reads through the runtime; Output
   prints through it for stdout and through the host's stderr import
   otherwise, branching on the receiver's stream field. *)
let intrinsic mem frame : Typed_ast.Method.intrinsic -> Body.t =
  let by_stream ~stderr ~stdout =
    [ "local.get 0"; load Abi_constants.stream_offset ] @ Body.if_ stderr stdout
  in
  let write_stderr bytes =
    Memory.literal mem bytes @ [ "call host_write_stderr" ]
  in
  function
  | Read_int -> return_ frame [ "call lo_read_int" ]
  | Read_bool -> return_ frame [ "call lo_read_bool" ]
  | Read_string -> return_ frame [ "call lo_read_string" ]
  | Eof -> return_ frame [ "call lo_eof" ]
  | Print_int ->
      by_stream
        ~stderr:[ "local.get 1"; "call lo.stderr.int" ]
        ~stdout:[ "local.get 1"; "call lo_print_int" ]
  | Print_bool ->
      by_stream
        ~stderr:
          ("local.get 1"
          :: Body.if_ (write_stderr "true") (write_stderr "false"))
        ~stdout:[ "local.get 1"; "call lo_print_bool" ]
  | Print_string ->
      by_stream
        ~stderr:
          [
            "local.get 1";
            i32 Abi_constants.string_data_offset;
            "i32.add";
            "local.get 1";
            load Abi_constants.string_length_offset;
            "call host_write_stderr";
          ]
        ~stdout:[ "local.get 1"; "call lo_print_string" ]
  | Println ->
      by_stream ~stderr:(write_stderr "\n") ~stdout:[ "call lo_println" ]

let method_ mem ~owner (m : Typed_ast.Method.t) =
  let symbol = Abi_constants.method_symbol ~owner m.target.name in
  let frame = Memory.frame mem symbol in
  Frame.define frame ~symbol
    (Abi_constants.signature_of m.target)
    (match m.body with
    | Source b -> block mem frame b
    | Intrinsic i -> intrinsic mem frame i)

(* ------------------------------------------------------------------------ *)
(* Constructor                                                               *)

(* [this(...)]: the same object, another constructor of the class. *)
let delegation mem frame (d : Typed_ast.Constructor.delegation) =
  let self = Frame.temporary frame ~pointer:true in
  let stores, loads = stage ~receiver:self mem frame d.actuals in
  Frame.write frame self (Frame.read frame (Frame.self frame))
  @ stores @ loads
  @ [
      "call "
      ^ Abi_constants.constructor_symbol ~owner:d.target.owner
          (List.length d.actuals);
    ]

let constructor mem ~owner (c : Typed_ast.Constructor.t) =
  let symbol =
    Abi_constants.constructor_symbol ~owner (List.length c.formals)
  in
  let frame = Memory.frame mem symbol in
  Frame.define frame ~symbol
    { params = 1 + List.length c.formals; results = 0 }
    (Option.fold ~none:[] ~some:(delegation mem frame) c.delegate
    @ List.concat_map (stmt mem frame body) c.body)

(* ------------------------------------------------------------------------ *)
(* Class                                                                     *)

let class_ mem (c : Typed_ast.Class.t) =
  let layout = Memory.layout mem in
  let vtable =
    List.map
      (fun (target : Typed_ast.Method_ref.t) ->
        Abi_constants.method_symbol ~owner:target.owner target.name)
      (Layout.vtable layout c.name)
  in
  let pointer_offsets = Abi_constants.pointer_offsets layout c.name in
  let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
  let parent =
    match c.parent with
    | Some parent -> Data.Address (Abi_constants.class_symbol parent)
    | None -> Int32 0
  in
  ( List.map (method_ mem ~owner:c.name) c.methods
    @ List.map (constructor mem ~owner:c.name) c.constructors,
    [
      rodata (Abi_constants.name_symbol c.name) [ Ascii c.name; Byte 0 ];
      rodata
        (Abi_constants.pointers_symbol c.name)
        (List.map (fun o -> Data.Int32 o) pointer_offsets);
      rodata
        (Abi_constants.vtable_symbol c.name)
        (List.map (fun m -> Data.Address m) vtable);
      rodata
        (Abi_constants.class_symbol c.name)
        [
          Address (Abi_constants.name_symbol c.name);
          Int32 (String.length c.name);
          parent;
          Int32 (Abi_constants.instance_size layout c.name);
          Address (Abi_constants.pointers_symbol c.name);
          Int32 (List.length pointer_offsets);
          Int32 (List.length vtable);
          Address (Abi_constants.vtable_symbol c.name);
        ];
    ] )

(* ------------------------------------------------------------------------ *)
(* Program                                                                   *)

(* Helper: the synthesized entry, in two parts. lo_entry initializes the
   runtime before anything else (ABI §3.6) and hands over to lo.start, an
   ordinary framed function without a receiver whose one root holds the
   Main object across its constructor: new Main(), main(), return. *)
let start mem : Func.t =
  let frame = Memory.frame mem "lo.start" in
  let constructor, main = Layout.entry (Memory.layout mem) in
  let new_main : Typed_ast.Expr.t =
    {
      desc = New (constructor, []);
      ty = TClass constructor.owner;
      loc = Liveoak_support.Loc.dummy;
    }
  in
  Frame.define frame ~symbol:"lo.start"
    { params = 0; results = 1 }
    (return_ frame
       (expr mem frame new_main
       @ [ "call " ^ Abi_constants.method_symbol ~owner:main.owner main.name ]))

let entry : Func.t =
  {
    symbol = "lo_entry";
    signature = { params = 0; results = 1 };
    locals = 0;
    body = [ "call lo_runtime_init"; "call lo.start" ];
  }

let program (Typed_ast.Program classes, layout) : Assembly.t =
  let mem = Memory.of_program (Program classes, layout) in
  let functions, data = List.split (List.map (class_ mem) classes) in
  let functions =
    Skeleton.assembly.functions @ List.concat functions @ [ start mem; entry ]
  in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  {
    declarations = Skeleton.assembly.declarations @ List.map declare functions;
    functions;
    data = Skeleton.assembly.data @ List.concat data @ Memory.literals mem;
  }
