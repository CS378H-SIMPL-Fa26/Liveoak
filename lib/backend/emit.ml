open Wasm
module Layout = Liveoak_ir.Layout

(* What a body is emitted against: the program's class layout, and the
   function's frame. *)
type env = { layout : Layout.t; frame : Frame.t }

let literal bytes =
  [
    "i32.const " ^ Abi_constants.literal_symbol bytes;
    "i32.const " ^ Int.to_string (String.length bytes);
  ]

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

let rec expr env (e : Typed_ast.Expr.t) : Body.t =
  match e.desc with
  | Lit (LInt n) -> [ "i32.const " ^ Int32.to_string n ]
  | Lit (LBool b) -> [ i32 (if b then 1 else 0) ]
  | Lit (LString "") -> [ address Abi_constants.empty_string ]
  | Lit (LString s) -> literal s @ [ "call lo_string_new" ]
  | Var (Local v) -> Frame.read env.frame (Frame.place env.frame v)
  | Var (Field f) ->
      Frame.read env.frame (Frame.self env.frame)
      @ [ load (Abi_constants.field_offset f.index) ]
  | Var (Global g) -> [ address (Abi_constants.global_symbol g) ]
  | This -> Frame.read env.frame (Frame.self env.frame)
  | Null -> [ i32 0 ]
  | New (target, actuals) ->
      (* The actuals, then the allocation, the String fields' defaults, the
         constructor, and the object. *)
      let stores, loads = stage env actuals in
      let obj = Frame.temporary env.frame e.ty in
      let empty_string (f : Typed_ast.Field.t) =
        Frame.read env.frame obj
        @ [
            address Abi_constants.empty_string;
            store (Abi_constants.field_offset f.index);
          ]
      in
      stores
      @ Frame.write env.frame obj
          [ address (Abi_constants.class_symbol target.owner); "call lo_alloc" ]
      @ List.concat_map empty_string
          (Abi_constants.string_fields env.layout target.owner)
      @ Frame.read env.frame obj @ loads
      @ [
          "call "
          ^ Abi_constants.constructor_symbol ~owner:target.owner
              (List.length actuals);
        ]
      @ Frame.read env.frame obj
  | MethodCall c -> call env c
  | Unary (Ineg, x) -> (i32 0 :: expr env x) @ [ "i32.sub" ]
  | Unary (Not, x) -> expr env x @ [ "i32.eqz" ]
  | Unary (Srev, x) -> expr env x @ [ "call lo_string_reverse" ]
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      expr env l @ Body.if_ ~result:true (expr env r) [ i32 0 ]
  | Binary (Or, l, r) ->
      expr env l @ Body.if_ ~result:true [ i32 1 ] (expr env r)
  | Binary (op, l, r) ->
      let stores, loads = stage env [ l; r ] in
      stores @ loads @ binary op
  | Cond (c, yes, no) ->
      expr env c @ Body.if_ ~result:true (expr env yes) (expr env no)
  | Cast (Upcast, operand) -> expr env operand
  | Cast (Downcast, operand) ->
      let target =
        match e.ty with
        | TClass name -> name
        | _ -> invalid_arg "Emit.expr: cast result is not a class"
      in
      expr env operand
      @ [ address (Abi_constants.class_symbol target); "call lo_cast_check" ]
  | InstanceOf (operand, target) ->
      expr env operand
      @ [ address (Abi_constants.class_symbol target); "call lo_instanceof" ]

(* Receiver, then the actuals, then the null check, then dispatch. A direct
   call ([super.m(...)]) has [this] as receiver and a statically resolved
   target, so it needs neither the check nor the vtable. *)
and call env ({ receiver; target; actuals; dispatch } : Typed_ast.Expr.call) =
  let self = Frame.temporary env.frame receiver.ty in
  let receiver = Frame.write env.frame self (expr env receiver) in
  let stores, loads = stage ~receiver:self env actuals in
  match dispatch with
  | Direct ->
      receiver @ stores @ loads
      @ [
          "call " ^ Abi_constants.method_symbol ~owner:target.owner target.name;
        ]
  | Virtual ->
      let abort =
        literal target.name @ [ "call lo_abort_null_receiver"; "unreachable" ]
      in
      receiver @ stores @ Frame.read env.frame self @ [ "i32.eqz" ]
      @ Body.if_ abort [] @ loads @ Frame.read env.frame self
      @ [
          load 0;
          load Abi_constants.descriptor_vtable_offset;
          load (4 * Layout.slot env.layout target);
          "call_indirect "
          ^ Signature.to_string (Abi_constants.signature_of target);
        ]

(* Helper: code that evaluates the actuals left to right into temporaries,
   and code that pushes them (after [receiver], when given), in that order.
   A pointer never waits on the operand stack, where a collection could not
   update it; a scalar leaves the stack too, so the order is kept. *)
and stage ?receiver env (actuals : Typed_ast.Expr.t list) =
  let push_receiver =
    match receiver with Some self -> Frame.read env.frame self | None -> []
  in
  let held =
    List.map
      (fun (e : Typed_ast.Expr.t) -> Frame.temporary env.frame e.ty)
      actuals
  in
  ( List.concat
      (List.map2 (fun h e -> Frame.write env.frame h (expr env e)) held actuals),
    push_receiver @ List.concat_map (Frame.read env.frame) held )

(* ------------------------------------------------------------------------ *)
(* Stmt                                                                      *)

(* Labels are counted from the function's outermost block, index 0, which a
   return branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let body = { depth = 1; loop_exit = None }
let branch control index = [ "br " ^ Int.to_string (control.depth - 1 - index) ]

(* Return what [value] computes, from the body's top level. *)
let return_ env value =
  Frame.write env.frame (Frame.result env.frame) value @ branch body 0

let rec stmt env control (s : Typed_ast.Stmt.t) : Body.t =
  match s.desc with
  | Assign (Local v, e) ->
      Frame.write env.frame (Frame.place env.frame v) (expr env e)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect.
         Pointer stores go through the write barrier the ABI mandates. *)
      let value = Frame.temporary env.frame f.ty in
      let store =
        if Abi_constants.is_pointer f.ty then
          i32 (Abi_constants.field_offset f.index)
          :: Frame.read env.frame value
          @ [ "call lo_gc_write_barrier" ]
        else
          Frame.read env.frame value
          @ [ store (Abi_constants.field_offset f.index) ]
      in
      Frame.write env.frame value (expr env e)
      @ Frame.read env.frame (Frame.self env.frame)
      @ store
  | CallStmt c -> call env c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      expr env c @ Body.if_ (block env inner yes) (block env inner no)
  | While (c, b) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      Body.block
        (Body.loop
           (expr env c @ [ "i32.eqz"; "br_if 1" ] @ block env inner b
          @ [ "br 0" ]))
  | Break -> (
      match control.loop_exit with
      | Some index -> branch control index
      | None -> invalid_arg "Emit.stmt: break outside a loop")
  | Return e ->
      Frame.write env.frame (Frame.result env.frame) (expr env e)
      @ branch control 0
  | Skip -> []

and block env control (b : Typed_ast.Stmt.block) =
  List.concat_map (stmt env control) (Liveoak_support.Nonempty.to_list b)

let block env b = block env body b

(* ------------------------------------------------------------------------ *)
(* Method                                                                    *)

(* Helper: the preamble's bodies. Input reads through the runtime; Output
   prints through it for stdout and through the host's stderr import
   otherwise, branching on the receiver's stream field. *)
let intrinsic env : Typed_ast.Method.intrinsic -> Body.t =
  let by_stream ~stderr ~stdout =
    [ "local.get 0"; load Abi_constants.stream_offset ] @ Body.if_ stderr stdout
  in
  let write_stderr bytes = literal bytes @ [ "call host_write_stderr" ] in
  function
  | Read_int -> return_ env [ "call lo_read_int" ]
  | Read_bool -> return_ env [ "call lo_read_bool" ]
  | Read_string -> return_ env [ "call lo_read_string" ]
  | Eof -> return_ env [ "call lo_eof" ]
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

let method_ layout ~owner (m : Typed_ast.Method.t) =
  let symbol = Abi_constants.method_symbol ~owner m.target.name in
  let env = { layout; frame = Frame.of_method m } in
  {
    Func.symbol;
    signature = Abi_constants.signature_of m.target;
    locals = Frame.locals env.frame;
    body =
      Frame.wrap env.frame
        (match m.body with
        | Source b -> block env b
        | Intrinsic i -> intrinsic env i);
  }

(* ------------------------------------------------------------------------ *)
(* Constructor                                                               *)

(* [this(...)]: the same object, another constructor of the class. *)
let delegation env (d : Typed_ast.Constructor.delegation) =
  let self = Frame.temporary env.frame (TClass d.target.owner) in
  let stores, loads = stage ~receiver:self env d.actuals in
  Frame.write env.frame self (Frame.read env.frame (Frame.self env.frame))
  @ stores @ loads
  @ [
      "call "
      ^ Abi_constants.constructor_symbol ~owner:d.target.owner
          (List.length d.actuals);
    ]

let constructor layout ~owner (c : Typed_ast.Constructor.t) =
  let symbol =
    Abi_constants.constructor_symbol ~owner (List.length c.formals)
  in
  let env = { layout; frame = Frame.of_constructor c } in
  {
    Func.symbol;
    signature = { params = 1 + List.length c.formals; results = 0 };
    locals = Frame.locals env.frame;
    body =
      Frame.wrap env.frame
        (Option.fold ~none:[] ~some:(delegation env) c.delegate
        @ List.concat_map (stmt env body) c.body);
  }

(* ------------------------------------------------------------------------ *)
(* Class                                                                     *)

let class_ layout (c : Typed_ast.Class.t) =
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
  ( List.map (method_ layout ~owner:c.name) c.methods
    @ List.map (constructor layout ~owner:c.name) c.constructors,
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
let start layout : Func.t =
  let constructor, main = Layout.entry layout in
  let env = { layout; frame = Frame.of_entry constructor } in
  let new_main : Typed_ast.Expr.t =
    {
      desc = New (constructor, []);
      ty = TClass constructor.owner;
      loc = Liveoak_support.Loc.dummy;
    }
  in
  {
    Func.symbol = "lo.start";
    signature = { params = 0; results = 1 };
    locals = Frame.locals env.frame;
    body =
      Frame.wrap env.frame
        (return_ env
           (expr env new_main
           @ [
               "call " ^ Abi_constants.method_symbol ~owner:main.owner main.name;
             ]));
  }

let entry : Func.t =
  {
    symbol = "lo_entry";
    signature = { params = 0; results = 1 };
    locals = 0;
    body = [ "call lo_runtime_init"; "call lo.start" ];
  }

let program (Typed_ast.Program classes, layout) : Assembly.t =
  let functions, data = List.split (List.map (class_ layout) classes) in
  let functions =
    Skeleton.assembly.functions @ List.concat functions
    @ [ start layout; entry ]
  in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  {
    declarations = Skeleton.assembly.declarations @ List.map declare functions;
    functions;
    data =
      Skeleton.assembly.data @ List.concat data
      @ Literals.data (Program classes);
  }
