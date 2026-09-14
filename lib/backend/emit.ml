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

(* Expressions and statements thread a cursor: how many of the frame's
   temporaries the body has claimed so far. Each emitter returns its code
   and the cursor after it. *)

let rec expr env cursor (e : Typed_ast.Expr.t) : Body.t * Frame.cursor =
  match e.desc with
  | Lit (LInt n) -> ([ "i32.const " ^ Int32.to_string n ], cursor)
  | Lit (LBool b) -> ([ i32 (if b then 1 else 0) ], cursor)
  | Lit (LString "") -> ([ address Abi_constants.empty_string ], cursor)
  | Lit (LString s) -> (literal s @ [ "call lo_string_new" ], cursor)
  | Var (Local v) -> (Frame.read env.frame (Frame.place env.frame v), cursor)
  | Var (Field f) ->
      ( Frame.read env.frame (Frame.self env.frame)
        @ [ load (Abi_constants.field_offset f.index) ],
        cursor )
  | Var (Global g) -> ([ address (Abi_constants.global_symbol g) ], cursor)
  | This -> (Frame.read env.frame (Frame.self env.frame), cursor)
  | Null -> ([ i32 0 ], cursor)
  | New (target, actuals) ->
      (* The actuals, then the allocation, the constructor, and the object.
         lo_alloc zero-fills; the constructor defaults the String fields. *)
      let obj, cursor = Frame.temporary env.frame cursor e.ty in
      let (stores, loads), cursor = stage env cursor actuals in
      ( stores
        @ Frame.write env.frame obj
            [
              address (Abi_constants.class_symbol target.owner); "call lo_alloc";
            ]
        @ Frame.read env.frame obj @ loads
        @ [
            "call "
            ^ Abi_constants.constructor_symbol ~owner:target.owner
                (List.length actuals);
          ]
        @ Frame.read env.frame obj,
        cursor )
  | MethodCall c -> call env cursor c
  | Unary (Ineg, x) ->
      let x, cursor = expr env cursor x in
      ((i32 0 :: x) @ [ "i32.sub" ], cursor)
  | Unary (Not, x) ->
      let x, cursor = expr env cursor x in
      (x @ [ "i32.eqz" ], cursor)
  | Unary (Srev, x) ->
      let x, cursor = expr env cursor x in
      (x @ [ "call lo_string_reverse" ], cursor)
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      let l, cursor = expr env cursor l in
      let r, cursor = expr env cursor r in
      (l @ Body.if_ ~result:true r [ i32 0 ], cursor)
  | Binary (Or, l, r) ->
      let l, cursor = expr env cursor l in
      let r, cursor = expr env cursor r in
      (l @ Body.if_ ~result:true [ i32 1 ] r, cursor)
  | Binary (op, l, r) ->
      let (stores, loads), cursor = stage env cursor [ l; r ] in
      (stores @ loads @ binary op, cursor)
  | Cond (c, yes, no) ->
      let c, cursor = expr env cursor c in
      let yes, cursor = expr env cursor yes in
      let no, cursor = expr env cursor no in
      (c @ Body.if_ ~result:true yes no, cursor)
  | Cast (Upcast, operand) -> expr env cursor operand
  | Cast (Downcast, operand) ->
      let target =
        match e.ty with
        | TClass name -> name
        | _ -> invalid_arg "Emit.expr: cast result is not a class"
      in
      let operand, cursor = expr env cursor operand in
      ( operand
        @ [ address (Abi_constants.class_symbol target); "call lo_cast_check" ],
        cursor )
  | InstanceOf (operand, target) ->
      let operand, cursor = expr env cursor operand in
      ( operand
        @ [ address (Abi_constants.class_symbol target); "call lo_instanceof" ],
        cursor )

(* Receiver, then the actuals, then the null check, then dispatch. A direct
   call ([super.m(...)]) has [this] as receiver and a statically resolved
   target, so it needs neither the check nor the vtable. *)
and call env cursor
    ({ receiver; target; actuals; dispatch } : Typed_ast.Expr.call) =
  let self, cursor = Frame.temporary env.frame cursor receiver.ty in
  let receiver, cursor = expr env cursor receiver in
  let receiver = Frame.write env.frame self receiver in
  let (stores, loads), cursor = stage ~receiver:self env cursor actuals in
  ( (match dispatch with
    | Direct ->
        receiver @ stores @ loads
        @ [
            "call "
            ^ Abi_constants.method_symbol ~owner:target.owner target.name;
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
          ]),
    cursor )

(* Helper: code that evaluates the actuals left to right into temporaries,
   and code that pushes them (after [receiver], when given), in that order.
   A pointer never waits on the operand stack, where a collection could not
   update it; a scalar leaves the stack too, so the order is kept. *)
and stage ?receiver env cursor (actuals : Typed_ast.Expr.t list) =
  let push_receiver =
    match receiver with Some self -> Frame.read env.frame self | None -> []
  in
  let stores, loads, cursor =
    List.fold_left
      (fun (stores, loads, cursor) (e : Typed_ast.Expr.t) ->
        let held, cursor = Frame.temporary env.frame cursor e.ty in
        let value, cursor = expr env cursor e in
        ( stores @ Frame.write env.frame held value,
          loads @ Frame.read env.frame held,
          cursor ))
      ([], [], cursor) actuals
  in
  ((stores, push_receiver @ loads), cursor)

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

let rec stmt env cursor control (s : Typed_ast.Stmt.t) : Body.t * Frame.cursor =
  match s.desc with
  | Assign (Local v, e) ->
      let value, cursor = expr env cursor e in
      (Frame.write env.frame (Frame.place env.frame v) value, cursor)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect.
         Pointer stores go through the write barrier the ABI mandates. *)
      let value, cursor = Frame.temporary env.frame cursor f.ty in
      let e, cursor = expr env cursor e in
      let store =
        if Abi_constants.is_pointer f.ty then
          i32 (Abi_constants.field_offset f.index)
          :: Frame.read env.frame value
          @ [ "call lo_gc_write_barrier" ]
        else
          Frame.read env.frame value
          @ [ store (Abi_constants.field_offset f.index) ]
      in
      ( Frame.write env.frame value e
        @ Frame.read env.frame (Frame.self env.frame)
        @ store,
        cursor )
  | CallStmt c -> call env cursor c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      let c, cursor = expr env cursor c in
      let yes, cursor = block env cursor inner yes in
      let no, cursor = block env cursor inner no in
      (c @ Body.if_ yes no, cursor)
  | While (c, b) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      let c, cursor = expr env cursor c in
      let b, cursor = block env cursor inner b in
      ( Body.block (Body.loop (c @ [ "i32.eqz"; "br_if 1" ] @ b @ [ "br 0" ])),
        cursor )
  | Break -> (
      match control.loop_exit with
      | Some index -> (branch control index, cursor)
      | None -> invalid_arg "Emit.stmt: break outside a loop")
  | Return e ->
      let e, cursor = expr env cursor e in
      ( Frame.write env.frame (Frame.result env.frame) e @ branch control 0,
        cursor )
  | Skip -> ([], cursor)

and block env cursor control (b : Typed_ast.Stmt.block) =
  stmts env cursor control (Liveoak_support.Nonempty.to_list b)

and stmts env cursor control (ss : Typed_ast.Stmt.t list) =
  List.fold_left
    (fun (code, cursor) s ->
      let s, cursor = stmt env cursor control s in
      (code @ s, cursor))
    ([], cursor) ss

let block env b = fst (block env Frame.start body b)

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

let method_ layout (m : Typed_ast.Method.t) =
  let env = { layout; frame = Frame.of_method m } in
  Frame.define env.frame
    (match m.body with
    | Source b -> block env b
    | Intrinsic i -> intrinsic env i)

(* ------------------------------------------------------------------------ *)
(* Constructor                                                               *)

(* [this(...)]: the same object, another constructor of the class. *)
let delegation env (d : Typed_ast.Constructor.delegation) =
  let self, cursor =
    Frame.temporary env.frame Frame.start (TClass d.target.owner)
  in
  let (stores, loads), cursor = stage ~receiver:self env cursor d.actuals in
  ( Frame.write env.frame self (Frame.read env.frame (Frame.self env.frame))
    @ stores @ loads
    @ [
        "call "
        ^ Abi_constants.constructor_symbol ~owner:d.target.owner
            (List.length d.actuals);
      ],
    cursor )

(* A constructor first defaults the String fields — lo_alloc zero-fills,
   and zero is null, but a String starts as the empty string (ABI §3.1) —
   then delegates if it does, then runs its body. *)
let constructor layout (c : Typed_ast.Constructor.t) =
  let env = { layout; frame = Frame.of_constructor c } in
  let empty_string (f : Typed_ast.Field.t) =
    Frame.read env.frame (Frame.self env.frame)
    @ [
        address Abi_constants.empty_string;
        store (Abi_constants.field_offset f.index);
      ]
  in
  let delegation, cursor =
    Option.fold ~none:([], Frame.start) ~some:(delegation env) c.delegate
  in
  let body, _ = stmts env cursor body c.body in
  Frame.define env.frame
    (List.concat_map empty_string
       (Abi_constants.string_fields layout c.target.owner)
    @ delegation @ body)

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
  ( List.map (method_ layout) c.methods
    @ List.map (constructor layout) c.constructors,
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

let program (Typed_ast.Program classes, layout) : Assembly.t =
  let functions, data = List.split (List.map (class_ layout) classes) in
  let functions = Skeleton.assembly.functions @ List.concat functions in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  {
    declarations = Skeleton.assembly.declarations @ List.map declare functions;
    functions;
    data =
      Skeleton.assembly.data @ List.concat data
      @ Literals.data (Program classes);
  }
