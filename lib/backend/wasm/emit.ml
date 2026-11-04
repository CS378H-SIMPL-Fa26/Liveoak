module Dast = Liveoak_ir.Dast
open Assembly
module Layout = Liveoak_ir.Layout
module Ty = Liveoak_frontend.Ty

type env = {
  layout : Layout.t;
  frame : Frame.t;
  claimed : Frame.claimed;
  generator : bool;
}

let temporary env ty =
  let place, claimed = Frame.temporary env.frame env.claimed ty in
  (place, { env with claimed })

let literal bytes =
  [
    "i32.const " ^ Abi_constants.literal_symbol bytes;
    "i32.const " ^ Int.to_string (String.length bytes);
  ]

(* ------------------------------------------------------------------------ *)
(* Expr                                                                      *)

let i32 n = "i32.const " ^ Int.to_string n
let address symbol = "i32.const " ^ symbol
let load offset = "i32.load " ^ Int.to_string offset
let store offset = "i32.store " ^ Int.to_string offset
let generator_field index = Abi_constants.field_offset index

let generator_read env index =
  Frame.read env.frame (Frame.self env.frame) @ [ load (generator_field index) ]

let receiver env =
  if env.generator then generator_read env Generator.receiver_index
  else Frame.read env.frame (Frame.self env.frame)

let variable env v =
  if env.generator then generator_read env (Generator.variable_index v)
  else Frame.read env.frame (Frame.place env.frame v)

(* [value] must already be evaluated and rooted. Neither the store nor the
   current write barrier allocates, so these freshly read addresses stay valid. *)
let field_store base index ty value =
  if Abi_constants.is_pointer ty then
    base
    @ [ i32 (Abi_constants.field_offset index) ]
    @ value
    @ [ "call lo_gc_write_barrier" ]
  else base @ value @ [ store (Abi_constants.field_offset index) ]

let default = function
  | Ty.String -> [ address Abi_constants.empty_string ]
  | Ty.Int | Ty.Bool | Ty.Class _ | Ty.Null | Ty.Gen _ -> [ i32 0 ]
  | Ty.Void -> invalid_arg "Emit.default: void"

let binary : Dast.Expr.binop -> Body.t = function
  | Iadd -> [ "i32.add" ]
  | Isub -> [ "i32.sub" ]
  | Imul -> [ "i32.mul" ]
  | Idiv -> [ "call lo.idiv" ]
  | Imod -> [ "call lo.imod" ]
  | Ilt -> [ "i32.lt_s" ]
  | Igt -> [ "i32.gt_s" ]
  | Ieq | Req -> [ "i32.eq" ]

let prim : Dast.Expr.prim -> Body.t = function
  | String_concat -> [ "call lo_string_concat" ]
  | String_repeat -> [ "call lo_string_repeat" ]
  | String_compare -> [ "call lo_string_compare" ]
  | String_reverse -> [ "call lo_string_reverse" ]
  | Cast_check target ->
      [ address (Abi_constants.class_symbol target); "call lo_cast_check" ]
  | Instance_of target ->
      [ address (Abi_constants.class_symbol target); "call lo_instanceof" ]

(* Runs nothing, and no collection can move it. *)
let constant (e : Dast.Expr.t) =
  match e.desc with Lit (LInt _ | LBool _) | Null -> true | _ -> false

let rec expr env (e : Dast.Expr.t) : Body.t * env =
  match e.desc with
  | Lit (LInt n) -> ([ "i32.const " ^ Int32.to_string n ], env)
  | Lit (LBool b) -> ([ i32 (if b then 1 else 0) ], env)
  | Lit (LString "") -> ([ address Abi_constants.empty_string ], env)
  | Lit (LString s) -> (literal s @ [ "call lo_string_new" ], env)
  | Var (Local v) -> (variable env v, env)
  | Var (Field f) ->
      (receiver env @ [ load (Abi_constants.field_offset f.index) ], env)
  | Var (Global g) -> ([ address (Abi_constants.global_symbol g) ], env)
  | This -> (receiver env, env)
  | Null -> ([ i32 0 ], env)
  | New (target, actuals) ->
      let obj, env = temporary env e.ty in
      let (stores, loads), env = stage env actuals in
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
        env )
  | MethodCall c -> call env c
  | Unary (Ineg, x) ->
      let x, env = expr env x in
      ((i32 0 :: x) @ [ "i32.sub" ], env)
  | Unary (Not, x) ->
      let x, env = expr env x in
      (x @ [ "i32.eqz" ], env)
  | Binary (op, l, r) ->
      let code, env = operands env [ l; r ] in
      (code @ binary op, env)
  | Cond (c, yes, no) ->
      let c, env = expr env c in
      let yes, env = expr env yes in
      let no, env = expr env no in
      (c @ Body.if_ ~result:true yes no, env)
  | Prim (p, es) ->
      let code, env = operands env es in
      (code @ prim p, env)

(* Receiver, actuals, null check, dispatch. A direct call (super.m) needs
   neither the check nor the vtable. *)
and call env ({ receiver; target; actuals; dispatch } : Dast.Expr.call) =
  let receiver_ty = receiver.ty in
  let self, env = temporary env receiver.ty in
  let receiver, env = expr env receiver in
  let receiver = Frame.write env.frame self receiver in
  let (stores, loads), env = stage ~receiver:self env actuals in
  ( (match receiver_ty with
    | Ty.Gen { input; _ } ->
        let read = Frame.read env.frame self in
        let state = read @ [ load (generator_field Generator.state_index) ] in
        let abort symbol = [ "call " ^ symbol; "unreachable" ] in
        let nullcheck =
          read @ [ "i32.eqz" ]
          @ Body.if_ (literal target.name @ abort "lo_abort_null_receiver") []
        in
        let check n symbol =
          state @ [ i32 n; "i32.eq" ] @ Body.if_ (abort symbol) []
        in
        receiver @ stores @ nullcheck
        @
        if target.name = "done" then state @ [ i32 (-2); "i32.eq" ]
        else
          check (-2) "lo_abort_generator_exhausted"
          @ check (-1) "lo_abort_generator_running"
          @ (if target.name = "send" then
               check 0 "lo_abort_generator_fresh_send"
             else [])
          @ loads
          @ (if target.name = "next" then
               default (Option.value input ~default:Ty.Int)
             else [])
          @ read
          @ [
              load (generator_field Generator.resume_index);
              "call_indirect (i32, i32) -> (i32)";
            ]
    | _ -> (
        match dispatch with
        | Direct ->
            receiver @ stores @ loads
            @ [
                "call "
                ^ Abi_constants.method_symbol ~owner:target.owner target.name;
              ]
        | Virtual ->
            let abort =
              literal target.name
              @ [ "call lo_abort_null_receiver"; "unreachable" ]
            in
            receiver @ stores @ Frame.read env.frame self @ [ "i32.eqz" ]
            @ Body.if_ abort [] @ loads @ Frame.read env.frame self
            @ [
                load 0;
                load Abi_constants.descriptor_vtable_offset;
                load (4 * Layout.slot env.layout target);
                "call_indirect "
                ^ Signature.to_string (Abi_constants.signature_of target);
              ])),
    env )

(* The operands of an operator or a runtime primitive, which consumes them
   at once. When at most one runs code, nothing a collection could move waits
   on the stack while it does, so they are pushed in order. *)
and operands env (es : Dast.Expr.t list) =
  if List.length (List.filter (fun e -> not (constant e)) es) <= 1 then
    let codes, env =
      List.fold_left
        (fun (codes, env) e ->
          let code, env = expr env e in
          (code :: codes, env))
        ([], env) es
    in
    (List.concat (List.rev codes), env)
  else
    let (stores, loads), env = stage env es in
    (stores @ loads, env)

(* Evaluate the actuals into temporaries, then push them (after the
   receiver, if any): a pointer never waits on the operand stack across a
   collection. A constant needs no temporary, so it is pushed in its place. *)
and stage ?receiver env (actuals : Dast.Expr.t list) =
  let push_receiver =
    match receiver with Some self -> Frame.read env.frame self | None -> []
  in
  let stores, loads, env =
    List.fold_left
      (fun (stores, loads, env) (e : Dast.Expr.t) ->
        if constant e then
          let value, env = expr env e in
          (stores, value :: loads, env)
        else
          let held, env = temporary env e.ty in
          let value, env = expr env e in
          ( Frame.write env.frame held value :: stores,
            Frame.read env.frame held :: loads,
            env ))
      ([], [], env) actuals
  in
  ( (List.concat (List.rev stores), push_receiver @ List.concat (List.rev loads)),
    env )

(* ------------------------------------------------------------------------ *)
(* Stmt                                                                      *)

(* Labels are counted from the body's block, index 0, which a return
   branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let body = { depth = 1; loop_exit = None }
let branch control index = [ "br " ^ Int.to_string (control.depth - 1 - index) ]

let return_ env value =
  Frame.write env.frame (Frame.result env.frame) value @ branch body 0

let rec stmt env control (s : Dast.Stmt.t) : Body.t * env =
  match s.desc with
  | Assign (target, e) ->
      let value, env = expr env e in
      assign env target value
  | CallStmt c -> call env c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      let c, env = expr env c in
      let yes, env = block env inner yes in
      let no, env = block env inner no in
      (c @ Body.if_ yes no, env)
  | While (c, b) ->
      (* the block is the loop's exit: inside, br 0 repeats, br 1 leaves *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      let c, env = expr env c in
      let b, env = block env inner b in
      ( Body.block (Body.loop (c @ [ "i32.eqz"; "br_if 1" ] @ b @ [ "br 0" ])),
        env )
  | Break -> (
      match control.loop_exit with
      | Some index -> (branch control index, env)
      | None -> invalid_arg "Emit.stmt: break outside a loop")
  | Return e ->
      let e, env = expr env e in
      (Frame.write env.frame (Frame.result env.frame) e @ branch control 0, env)
  | Yield _ | Receive _ -> Dast.unsupported_generator ~loc:s.loc
  | Skip -> ([], env)

and assign env target code =
  match target with
  | Dast.Target.Local v when not env.generator ->
      (Frame.write env.frame (Frame.place env.frame v) code, env)
  | target ->
      let base, index, ty =
        match target with
        | Dast.Target.Local v ->
            ( Frame.read env.frame (Frame.self env.frame),
              Generator.variable_index v,
              v.ty )
        | Field f -> (receiver env, f.index, f.ty)
      in
      let held, env = temporary env ty in
      ( Frame.write env.frame held code
        @ field_store base index ty (Frame.read env.frame held),
        env )

and block env control (b : Dast.Stmt.block) =
  stmts env control (Liveoak_support.Nonempty.to_list b)

and stmts env control (ss : Dast.Stmt.t list) =
  let chunks, env =
    List.fold_left
      (fun (chunks, env) s ->
        let code, env = stmt env control s in
        (code :: chunks, env))
      ([], env) ss
  in
  (List.concat (List.rev chunks), env)

let block env b = block env body b

(* ------------------------------------------------------------------------ *)
(* Method                                                                    *)

(* The preamble's bodies: Input reads through the runtime. Output passes the
   receiver's stream selector to the runtime, so dynamically held [Output]
   values preserve whether they denote [out] or [err]. *)
let intrinsic env : Dast.Method.intrinsic -> Body.t =
  let stream = [ "local.get 0"; load Abi_constants.stream_offset ] in
  let print argument callee = argument @ stream @ [ "call " ^ callee ] in
  function
  | Read_int -> return_ env [ "call lo_read_int" ]
  | Read_bool -> return_ env [ "call lo_read_bool" ]
  | Read_string -> return_ env [ "call lo_read_string" ]
  | Eof -> return_ env [ "call lo_eof" ]
  | Print_int -> print [ "local.get 1" ] "lo_print_int"
  | Print_bool -> print [ "local.get 1" ] "lo_print_bool"
  | Print_string -> print [ "local.get 1" ] "lo_print_string"
  | Println -> print [] "lo_println"

let ordinary_method layout (m : Dast.Method.t) =
  let env =
    {
      layout;
      frame = Frame.of_method m;
      claimed = Frame.none_claimed;
      generator = false;
    }
  in
  let code, env =
    match m.body with
    | Source b -> block env b
    | Intrinsic i -> (intrinsic env i, env)
  in
  Frame.define env.frame env.claimed code

(* The generator factory is the original virtual method: dispatch still picks
   overrides normally, but calling it executes no source body statements. *)
let generator_factory layout (g : Generator.t) =
  let m = g.method_ in
  let frame = Frame.of_method { m with locals = [] } in
  let env =
    { layout; frame; claimed = Frame.none_claimed; generator = false }
  in
  let obj, env = temporary env m.target.ret in
  let read_obj = Frame.read frame obj in
  let put index ty value = field_store read_obj index ty value in
  let target = Generator.resume_target g in
  let initialize =
    put Generator.resume_index Ty.Int
      [ address (Abi_constants.method_symbol ~owner:target.owner target.name) ]
    @ put Generator.receiver_index (Ty.Class m.target.owner) (receiver env)
    @ List.concat_map
        (fun (v : Dast.Var.t) ->
          put (Generator.variable_index v) v.ty (variable env v))
        m.formals
    @ List.concat_map
        (fun (v : Dast.Var.t) ->
          if Ty.equal v.ty String then
            put (Generator.variable_index v) v.ty (default v.ty)
          else [])
        m.locals
  in
  Frame.define frame env.claimed
    (Frame.write frame obj
       [
         address (Abi_constants.class_symbol (Generator.class_name m));
         "call lo_alloc";
       ]
    @ initialize @ return_ env read_obj)

let generator_resume layout (g : Generator.t) =
  let loc = g.method_.loc in
  let sent : Dast.Var.t = { name = "sent"; slot = 0; ty = g.input; loc } in
  let method_ : Dast.Method.t =
    {
      g.method_ with
      target = Generator.resume_target g;
      formals = [ sent ];
      locals = [];
    }
  in
  let frame = Frame.of_method method_ in
  let env = { layout; frame; claimed = Frame.none_claimed; generator = true } in
  let pc, env = temporary env Ty.Int in
  let read_pc = Frame.read frame pc in
  let set_pc n = Frame.write frame pc [ i32 n ] in
  let set_state n =
    field_store
      (Frame.read frame (Frame.self frame))
      Generator.state_index Ty.Int
      [ i32 n ]
  in
  let again next = set_pc next @ [ "br 1" ] in
  (* Inside a case's if: br 1 repeats the dispatch loop; br 2 leaves the
     function body's outer block, running Frame.define's usual epilogue. *)
  let finish value =
    Frame.write frame (Frame.result frame) value @ [ "br 2" ]
  in
  let case env (id, step) =
    let code, env =
      match step with
      | Generator.Eval (s, next) ->
          let code, env = stmt env body s in
          (code @ again next, env)
      | Jump next -> (again next, env)
      | Test (c, yes, no) ->
          let code, env = expr env c in
          (code @ Body.if_ (set_pc yes) (set_pc no) @ [ "br 1" ], env)
      | Accept (target, next) ->
          let code, env =
            assign env target (Frame.read frame (Frame.place frame sent))
          in
          (code @ again next, env)
      | Suspend (value, next) ->
          let code, env = expr env value in
          (* Evaluate the operand before changing state: it may attempt re-entry. *)
          ( Frame.write frame (Frame.result frame) code
            @ set_state next @ [ "br 2" ],
            env )
      | Finish ->
          let clear =
            List.concat_map
              (fun (v : Dast.Var.t) ->
                if Abi_constants.is_pointer v.ty then
                  field_store
                    (Frame.read frame (Frame.self frame))
                    (Generator.variable_index v)
                    v.ty
                    [ i32 0 ]
                else [])
              (g.method_.formals @ g.method_.locals)
          in
          ( set_state (-2) @ clear
            @ field_store
                (Frame.read frame (Frame.self frame))
                Generator.receiver_index (Ty.Class g.method_.target.owner)
                [ i32 0 ]
            @ finish (default g.output),
            env )
    in
    (read_pc @ [ i32 id; "i32.eq" ] @ Body.if_ code [], env)
  in
  let codes, env =
    List.fold_left
      (fun (codes, env) state ->
        let code, env = case env state in
        (code :: codes, env))
      ([], env) g.states
  in
  Frame.define frame env.claimed
    (Frame.write frame pc (generator_read env Generator.state_index)
    @ read_pc @ [ "i32.eqz" ]
    @ Body.if_ (set_pc g.entry) []
    @ set_state (-1)
    @ Body.loop (List.concat (List.rev codes) @ [ "unreachable" ]))

let method_ layout (m : Dast.Method.t) =
  match m.target.ret with
  | Ty.Gen _ ->
      let g = Generator.create m in
      [ generator_factory layout g; generator_resume layout g ]
  | _ -> [ ordinary_method layout m ]

let generator_data (m : Dast.Method.t) =
  let name = Generator.class_name m in
  let variables = m.formals @ m.locals in
  let pointers =
    Abi_constants.field_offset Generator.receiver_index
    :: List.filter_map
         (fun (v : Dast.Var.t) ->
           if Abi_constants.is_pointer v.ty then
             Some (Abi_constants.field_offset (Generator.variable_index v))
           else None)
         variables
  in
  let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
  [
    rodata (Abi_constants.name_symbol name) [ Ascii name; Byte 0 ];
    rodata
      (Abi_constants.pointers_symbol name)
      (List.map (fun p -> Data.Int32 p) pointers);
    rodata
      (Abi_constants.class_symbol name)
      [
        Address (Abi_constants.name_symbol name);
        Int32 (String.length name);
        Int32 0;
        Int32 (Abi_constants.header_size + (4 * (3 + List.length variables)));
        Address (Abi_constants.pointers_symbol name);
        Int32 (List.length pointers);
        Int32 0;
        Int32 0;
      ];
  ]

(* ------------------------------------------------------------------------ *)
(* Constructor                                                               *)

let delegation env (d : Dast.Constructor.delegation) =
  let self, env = temporary env (Ty.Class d.target.owner) in
  let (stores, loads), env = stage ~receiver:self env d.actuals in
  ( Frame.write env.frame self (Frame.read env.frame (Frame.self env.frame))
    @ stores @ loads
    @ [
        "call "
        ^ Abi_constants.constructor_symbol ~owner:d.target.owner
            (List.length d.actuals);
      ],
    env )

(* String fields default to "" (lo_alloc zero-fills), then the delegation,
   then the body. *)
let constructor layout (c : Dast.Constructor.t) =
  let env =
    {
      layout;
      frame = Frame.of_constructor c;
      claimed = Frame.none_claimed;
      generator = false;
    }
  in
  let empty_string (f : Dast.Field.t) =
    Frame.read env.frame (Frame.self env.frame)
    @ [
        address Abi_constants.empty_string;
        store (Abi_constants.field_offset f.index);
      ]
  in
  let delegation, env =
    Option.fold ~none:([], env) ~some:(delegation env) c.delegate
  in
  let body, env = stmts env body c.body in
  Frame.define env.frame env.claimed
    (List.concat_map empty_string
       (Abi_constants.string_fields layout c.target.owner)
    @ delegation @ body)

(* ------------------------------------------------------------------------ *)
(* Class                                                                     *)

let class_ layout (c : Dast.Class.t) =
  let vtable =
    List.map
      (fun (target : Dast.Method_ref.t) ->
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
  ( List.concat_map (method_ layout) c.methods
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

let program (Dast.Program classes, layout) : Assembly.t =
  let functions, data = List.split (List.map (class_ layout) classes) in
  let functions = Skeleton.assembly.functions @ List.concat functions in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  (* one pooled object per string the program names *)
  let literal bytes =
    {
      Data.symbol = Abi_constants.literal_symbol bytes;
      section = Rodata;
      contents = [ Bytes bytes ];
    }
  in
  {
    declarations = Skeleton.assembly.declarations @ List.map declare functions;
    functions;
    data =
      Skeleton.assembly.data @ List.concat data
      @ List.concat_map
          (fun (c : Dast.Class.t) ->
            List.concat_map
              (fun (m : Dast.Method.t) ->
                match m.target.ret with Ty.Gen _ -> generator_data m | _ -> [])
              c.methods)
          classes
      @ List.map literal (Layout.literals layout);
  }
